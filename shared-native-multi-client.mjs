// Existing server-owned Multi controls. Closed candidate, no generic provider endpoint.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const legacyMultiIds=Object.freeze({chatgpt:"gpt-6-sol",deepseek:"deepseek-v4-1-flash",gemini:"gemini-3-7-flash"});
export const legacyMultiNames=Object.freeze({chatgpt:"ChatGPT",deepseek:"DeepSeek",gemini:"Gemini"});
const statuses=new Set(["ready","claimed","completed","stopped","settlement_unknown"]);
const id=x=>{if(!UUID.test(x))throw Error("Некорректный идентификатор Мульти-ИИ.");return x;};
const check=(x,rq)=>{if(!x||x.id!==rq||!statuses.has(x.status)||!Array.isArray(x.replies)||!Array.isArray(x.participants)||!Number.isSafeInteger(x.currentIndex)||x.currentIndex<0||x.currentIndex>x.participants.length)throw Error("Состояние раунда не подтверждено.");return x;};
const richModels=new Set(Object.values(legacyMultiIds));
export const stableMultiId=key=>legacyMultiIds[key]||key;
export function multiParticipants(keys,catalog=null){
 if(!Array.isArray(keys)||keys.length<2||keys.length>15)throw Error("Выберите минимум две разные доступные модели.");
 const known=new Map((catalog??Object.entries(legacyMultiIds).map(([k,v])=>({id:v,name:legacyMultiNames[k],available:true}))).filter(x=>x.available===true).map(x=>[x.id,x]));
 const ids=keys.map(stableMultiId);
 if(new Set(ids).size!==ids.length||ids.some(x=>!known.has(x)))throw Error("Выберите разные доступные модели.");
 return ids.map(modelId=>({modelId,name:known.get(modelId).name,role:"",tone:"",instructions:"",privateMemory:"",avatar:"model",length:"long"}));
}
const richMime={png:"image/png",jpg:"image/jpeg",jpeg:"image/jpeg",webp:"image/webp",pdf:"application/pdf",txt:"text/plain",csv:"text/csv",docx:"application/vnd.openxmlformats-officedocument.wordprocessingml.document",xlsx:"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",pptx:"application/vnd.openxmlformats-officedocument.presentationml.presentation"};
function verifyFiles(files,chat,owner,role="user"){
 if(!Array.isArray(files)||files.length>4||role!=="user"&&files.length)throw Error("Вложения не подтверждены.");
 if(files.length&&!UUID.test(owner))throw Error("Владелец вложения не подтверждён.");
 const paths=new Set();for(const f of files){const segments=typeof f?.path==="string"?f.path.split("/"):[],last=segments[3]??"",dot=last.lastIndexOf("."),ext=last.slice(dot+1);
 if(segments.length!==4||segments[0]!==owner||segments[1]!=="multi"||segments[2]!==chat||!UUID.test(last.slice(0,dot))||f.mime!==richMime[ext]||typeof f.name!=="string"||!f.name.trim()||f.name.length>255||!Number.isSafeInteger(f.size)||f.size<1||f.size>10485760||paths.has(f.path))throw Error("Вложения не подтверждены.");paths.add(f.path);}
 return files;
}

export function createNativeMultiClient(post,{newId=()=>crypto.randomUUID(),transport=null,owner=null}={}){
 let caps=null,catalog=[];
 async function capabilities(){const r=await post({action:"multi-capabilities",richHistoryVersion:1});if(r?.enabled!==true||r.controlsVersion!==1||r.mode!=="owner_direct")throw Error("Новый серверный Мульти-ИИ недоступен.");caps=r;return r;}
 async function models(){const r=await post({action:"catalog"});if(r?.catalogVersion!==1||!Array.isArray(r.models)||r.models.length<1||r.models.length>50)throw Error("Каталог моделей не подтверждён.");const seen=new Set();for(const x of r.models){if(typeof x.id!=="string"||!/^[-a-z0-9.]{1,120}$/.test(x.id)||seen.has(x.id)||typeof x.name!=="string"||!x.name.trim()||x.name.length>80||typeof x.available!=="boolean")throw Error("Каталог моделей не подтверждён.");seen.add(x.id);}catalog=r.models.map(({id,name,available})=>({id,name,available}));return catalog;}
 const participants=keys=>multiParticipants(keys,catalog.length?catalog:null);
 function scopedRound(x,rq,chat=null,branch=null){
  const r=check(x,rq);id(r.chatId);id(r.branchId);
  if(chat!==null&&r.chatId!==chat||branch!==null&&r.branchId!==branch)throw Error("Раунд принадлежит другому диалогу.");
  if(r.attachments!==undefined)verifyFiles(r.attachments,r.chatId,owner);return r;
 }
 async function listAll(){let cursor=null;const out=[],seen=new Set();for(let i=0;i<251;i++){const r=await post({action:"multi-list",...(cursor?{cursor}:{})});if(!Array.isArray(r?.chats)||r.chats.length>20)throw Error("Список Мульти-ИИ не подтверждён.");for(const c of r.chats){id(c.chat_id);id(c.branch_id);const key=c.chat_id+":"+c.branch_id;if(seen.has(key)||!Array.isArray(c.participants)||c.participants.length<2||c.participants.length>15||c.round_id!=null&&!UUID.test(c.round_id))throw Error("Некорректная история Мульти-ИИ.");seen.add(key);out.push(c);}if(r.nextCursor==null)return out;const next=r.nextCursor;if(!UUID.test(next.chatId)||!UUID.test(next.branchId)||typeof next.pinned!=="boolean"||!Number.isFinite(Date.parse(next.updatedAt))||JSON.stringify(next)===JSON.stringify(cursor))throw Error("Некорректная страница истории.");cursor=next;}throw Error("Список слишком велик.");}
 async function restoreAll(chat,branch){id(chat);id(branch);let before=null;const out=[],seen=new Set();for(let i=0;i<251;i++){const rich=caps?.richHistoryVersion===1;const r=await post(rich?{action:"multi-restore-rich",clientControlsVersion:1,richHistoryVersion:1,chatId:chat,branchId:branch,before}:{action:"multi-restore",chatId:chat,branchId:branch,before});if(!Array.isArray(r?.messages)||r.messages.length>20)throw Error("Сообщения не подтверждены.");let last=before;for(const m of r.messages){if(!UUID.test(m.id)||seen.has(m.id)||!Number.isSafeInteger(m.sequence_no)||m.sequence_no<0||last!=null&&m.sequence_no>=last||!["user","assistant"].includes(m.role)||typeof m.content!=="string")throw Error("Нарушена история сообщений.");if(rich)verifyFiles(m.attachments,chat,owner,m.role);else if(m.attachments!==undefined&&(!Array.isArray(m.attachments)||m.attachments.length))throw Error("Нужна новая версия для истории вложений.");seen.add(m.id);last=m.sequence_no;out.push(m);}if(r.nextBefore==null)return out.reverse();if(!Number.isSafeInteger(r.nextBefore)||r.nextBefore<0||r.nextBefore!==last)throw Error("Некорректный курсор.");before=r.nextBefore;}throw Error("История слишком велика.");}
 async function action(name,round,extra={}){return scopedRound(await post({action:name,clientControlsVersion:1,roundId:id(round),...extra}),round);}
 async function start({chatId=newId(),branchId=newId(),roundId=newId(),prompt,participants,sequential=true,sharePreviousRounds=true}){id(chatId);id(branchId);id(roundId);const body={action:"multi-create",clientControlsVersion:1,chatId,branchId,roundId,prompt,participants,historyMode:"standard",sharePreviousRounds,discussionMode:sequential?"sequential":"independent"};try{return scopedRound(await post(body),roundId,chatId,branchId);}catch{try{const r=await action("multi-status",roundId);if(r.chatId!==chatId||r.branchId!==branchId)throw Error("Раунд не подтверждён.");return {...r,interrupted:true};}catch{return {id:roundId,chatId,branchId,status:"receipt_unconfirmed",interrupted:true};}}}
 async function pendingUploads(){return transport&&caps?.nativeCleanupVersion===1?transport.nativePendingUploads():[];}
 async function uploadForBranch(chat,branch){id(chat);id(branch);return transport&&caps?.nativeCleanupVersion===1?transport.nativeUploadForBranch(chat,branch):{state:"not_found"};}
 async function startWithFiles({chatId=newId(),branchId=newId(),roundId=newId(),requestId=newId(),prompt,participants,sequential=true,sharePreviousRounds=true,files=[],useExisting=false}){
  if(!transport||caps?.richAttachments!==true)throw Error("Вложения Мульти-ИИ пока недоступны.");
  [chatId,branchId,roundId,requestId].forEach(id);const models=participants.map(x=>x.modelId);
  if(models.length<2||models.length>3||new Set(models).size!==models.length||models.some(x=>!richModels.has(x)))throw Error("Для вложений выберите поддерживаемые GPT, DeepSeek или Gemini (минимум две модели).");
  let batch=await transport.nativeUploadForBranch(chatId,branchId);
  if(batch.state==="not_found"){
   if(!files.length)throw Error("Выберите вложения.");
   batch=await transport.nativeUploadPrepare(chatId,branchId,roundId,requestId,files,models);
  }else if(batch.batch){
   roundId=id(batch.roundId);
   if(JSON.stringify(batch.modelIds)!==JSON.stringify(models))throw Error("Выберите первоначальные модели загрузки или отмените её.");
   if(batch.state==="ready"&&!useExisting)return {uploadPending:true,batch,chatId,branchId,roundId,status:"upload_pending"};
  }
  if(batch.state==="prepared")batch=await transport.nativeUploadReady(id(batch.batch),files);
  if(batch.state!=="ready")return {uploadPending:true,batch,chatId,branchId,roundId,status:"upload_pending"};
  if(batch.chatId!==chatId||batch.branchId!==branchId||batch.roundId!==roundId||JSON.stringify(batch.modelIds)!==JSON.stringify(models))throw Error("Загрузка не соответствует раунду.");
  const body={action:"multi-create-with-attachments",clientControlsVersion:1,chatId,branchId,roundId,attachmentBatch:id(batch.batch),prompt,participants,historyMode:"standard",sharePreviousRounds,discussionMode:sequential?"sequential":"independent"};
  try{const r=scopedRound(await post(body),roundId,chatId,branchId);if(!r.attachments?.length)throw Error("Вложения не подтверждены.");return {...r,preparedConfirmed:true};}
  catch{try{const r=await action("multi-status",roundId);if(r.chatId!==chatId||r.branchId!==branchId||!r.attachments?.length)throw Error("Раунд не подтверждён.");return {...r,preparedConfirmed:true,interrupted:true};}
   catch{return {id:roundId,chatId,branchId,status:"receipt_unconfirmed",interrupted:true};}}
 }
 async function run(round,onState=()=>{}){if(round.interrupted||round.status!=="ready")return round;for(let i=0;i<15&&round.status==="ready";i++){const before=round.currentIndex;try{round=await action("multi-advance",round.id,{expectedIndex:before});}catch{try{round=await action("multi-status",round.id);}catch{}return {...round,interrupted:true};}await onState(round);if(round.currentIndex<=before)return {...round,interrupted:true};}return round;}
 async function control(round,name,confirmed=false){const allow={stop:"multi-stop",resume:"multi-resume",skip:"multi-skip",retry:"multi-retry",reconcile:"multi-reconcile"};if(!allow[name])throw Error("Неизвестная операция.");if(["retry","reconcile"].includes(name)&&confirmed!==true)throw Error("Требуется подтверждение.");return action(allow[name],round.id,{...(name==="stop"?{}:{expectedIndex:round.currentIndex}),...(name==="retry"?{confirmed:true}:name==="reconcile"?{decision:"skip_unknown",confirmed:true}:{})});}
 async function metadata(chat,actionName,value){const r=await post({action:"multi-"+actionName,chatId:id(chat),...(actionName==="rename"?{title:value}:{pinned:value})});if(r?.ok!==true)throw Error("Изменение не подтверждено.");}
 async function cleanup(chat,batch,confirmed){
  if(confirmed!==true)throw Error("Требуется подтверждение.");id(chat);if(batch!==null)id(batch);
  if(!transport||caps?.nativeCleanupVersion!==1)throw Error("Серверное удаление вложений пока недоступно.");
  let r=await transport.nativeCleanupForChat(chat);
  if(r.state==="deleting"){
   if(r.kind!==(batch===null?"chat":"batch")||r.batch!==batch)throw Error("Сначала завершите другую операцию удаления.");
  }else if(r.state==="deleted"&&r.kind==="chat")return r;
  else r=await transport.nativeCleanupPrepare(chat,batch,newId(),true);
  for(let n=0;n<5&&r.state==="deleting";n++){if(!r.ticket&&n===0)throw Error("Удаление не подтверждено.");const tk=r.ticket;r=await transport.nativeCleanupRun(id(tk));if(r.state==="deleting")r={...r,ticket:tk};}
  if(r.state!=="deleted")throw Error(r.state==="cleanup_pending"?"Идёт сверка загрузки; повторите позже.":r.state==="round_pending"?"Сначала остановите активный или проверьте незавершённый раунд.":"Удаление ещё не подтверждено. Повторите проверку позже.");
  return r;
 }
 async function remove(chatIds,confirmed){if(!confirmed||!Array.isArray(chatIds)||!chatIds.length||chatIds.length>100||new Set(chatIds).size!==chatIds.length)throw Error("Требуется подтверждение.");chatIds.forEach(id);
  if(caps?.nativeCleanupVersion===1&&transport){for(const c of chatIds)await cleanup(c,null,true);return;}
  if(caps?.richHistoryVersion===1)throw Error("Серверное удаление вложений пока недоступно.");
  const r=await post({action:"multi-delete",chatIds,confirmed:true});if(r?.ok!==true)throw Error("Удаление не подтверждено.");
 }
 return Object.freeze({capabilities,models,participants,listAll,restoreAll,start,startWithFiles,uploadForBranch,pendingUploads,cancelUpload:(chat,batch,confirmed)=>cleanup(chat,batch,confirmed),run,status:round=>action("multi-status",round),control,rename:(chat,title)=>metadata(chat,"rename",title),pin:(chat,pinned)=>metadata(chat,"pin",pinned),remove});
}
