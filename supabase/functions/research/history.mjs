// Read-only research discovery and receipt recovery. No provider, scheduler or mutation.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const validUuid=value=>typeof value==="string"&&UUID.test(value);
const modelIds={chatgpt:"gpt-6-sol",deepseek:"deepseek-v4-1-flash",gemini:"gemini-3-7-flash"};
const statuses=["queued","running","ready","failed","unknown","cancelled"];
const callStatuses=["reserved","started","succeeded","failed","unknown"];
function requireOwned(job,userID){if(!job||job.user_id!==userID||!validUuid(job.id)||!validUuid(job.chat_id)||!validUuid(job.request_id)||typeof job.query!=="string"||job.query.length>500||!["web","deep"].includes(job.mode)||!statuses.includes(job.status))throw new Error("Исследование недоступно.");return job;}
function parseClaim(row){
 const match=typeof row?.step_key==="string"&&row.step_key.match(/^answer:(chatgpt|deepseek|gemini):([0-9a-f-]{36})$/i);
 if(!match||!validUuid(match[2])||!callStatuses.includes(row.status))return null;
 return {model:modelIds[match[1]],alias:match[1],answerRequestId:match[2],status:row.status};
}
function descriptor(file,userId,chatId){
 if(!file||typeof file.path!=="string"||typeof file.name!=="string"||file.name.length<1||file.name.length>255||/[\\/\x00-\x1f\x7f]/.test(file.name)||!Number.isSafeInteger(file.size)||file.size<1||file.size>10*1024*1024||typeof file.mime!=="string")throw new Error("Вложения исследования не подтверждены.");
 const parts=file.path.split("/"),suffix=parts[3]?.split(".")??[];
 if(parts.length!==4||parts[0]!==userId||parts[1]!=="chat"||parts[2]!==chatId||suffix.length!==2||!validUuid(suffix[0]))throw new Error("Вложения исследования не подтверждены.");
 return {name:file.name,path:file.path,size:file.size,mime:file.mime};
}
export async function researchHistoryAction(store,userId,body){
 if(!validUuid(userId))throw new Error("Исследование недоступно.");
 if(body.action==="history-list"){
  const offset=body.offset??0;if(!Number.isSafeInteger(offset)||offset<0||offset>10000)throw new Error("Некорректная страница истории.");
  const rows=await store.rest("research_jobs?user_id=eq."+userId+"&chat_id=not.is.null&select=id,user_id,chat_id,request_id,query,mode,status,updated_at&order=updated_at.desc,id.desc&limit=21&offset="+offset);
  if(!Array.isArray(rows)||rows.length>21)throw new Error("История недоступна.");
  const items=rows.slice(0,20).map(row=>{const job=requireOwned(row,userId);return {jobId:job.id,query:job.query,mode:job.mode,status:job.status,updatedAt:job.updated_at};});
  return {items,nextOffset:rows.length>20?offset+20:null};
 }
 if(!validUuid(body.id))throw new Error("Исследование недоступно.");
 const job=requireOwned(await store.job(body.id,userId),userId);
 if(body.action==="history-restore"){
  const chats=await store.rest("ai_chats?id=eq."+job.chat_id+"&user_id=eq."+userId+"&select=id,user_id,model,title&limit=1");
  if(chats.length!==1||chats[0].id!==job.chat_id||chats[0].user_id!==userId||!modelIds[chats[0].model])throw new Error("Исследование недоступно.");
  const calls=await store.rest("research_calls?job_id=eq."+job.id+"&user_id=eq."+userId+"&step_key=like.answer:*&select=step_key,status&order=created_at.desc,id.desc&limit=5");
  if(!Array.isArray(calls)||calls.length>5)throw new Error("Квитанции исследования недоступны.");
  const claim=calls.length?parseClaim(calls[0]):null;
  if(calls.length&&!claim)throw new Error("Квитанция ответа не подтверждена.");
  let attachments=[];
  // Mobile-specific private research chats can have one attachment-bearing user message.
  // Never import files from an unrelated ordinary legacy chat.
  if(chats[0].title==="Исследование AI Studio"){
    const rows=await store.rest("ai_messages?chat_id=eq."+job.chat_id+"&role=eq.user&select=attachments&order=created_at.desc,id.desc&limit=5");
    if(!Array.isArray(rows)||rows.length>5)throw new Error("Вложения исследования недоступны.");
    const attached=rows.find(row=>Array.isArray(row.attachments)&&row.attachments.length);
    if(attached){if(attached.attachments.length>4)throw new Error("Слишком много вложений исследования.");attachments=attached.attachments.map(file=>descriptor(file,userId,job.chat_id));if(attachments.reduce((n,f)=>n+f.size,0)>20*1024*1024||new Set(attachments.map(f=>f.path)).size!==attachments.length)throw new Error("Вложения исследования не подтверждены.");}
  }
  return {jobId:job.id,chatId:job.chat_id,requestId:job.request_id,query:job.query,mode:job.mode,model:claim?.model??modelIds[chats[0].model],answerRequestId:claim?.answerRequestId??null,answerStatus:claim?.status??null,attachments};
 }
 if(body.action==="answer-status"){
  const alias=Object.keys(modelIds).find(key=>modelIds[key]===body.model);
  if(!alias||!validUuid(body.answerRequestId))throw new Error("Квитанция ответа не подтверждена.");
  const key="answer:"+alias+":"+body.answerRequestId;
  const rows=await store.rest("research_calls?job_id=eq."+job.id+"&user_id=eq."+userId+"&step_key=eq."+key+"&select=step_key,status,result&limit=1");
  if(!Array.isArray(rows)||rows.length>1)throw new Error("Квитанция ответа не подтверждена.");
  if(!rows.length)return {status:"not_found"};
  const row=rows[0],claim=parseClaim(row);
  if(!claim||claim.model!==body.model||claim.answerRequestId!==body.answerRequestId)throw new Error("Квитанция ответа не подтверждена.");
  if(row.status!=="succeeded")return {status:row.status}; // never expose internal diagnostics
  const report=row.result;
  if(!report||typeof report.content!=="string"||!report.content.trim()||report.content.length>100000||report.research_job_id!==job.id||report.model!==alias||!Array.isArray(report.citations)||report.citations.length<1||report.citations.length>100)throw new Error("Сохранённый отчёт не подтверждён.");
  return {status:"succeeded",report:{content:report.content,model:report.model,research_job_id:report.research_job_id,citations:report.citations}};
 }
 throw new Error("Неизвестное действие.");
}
