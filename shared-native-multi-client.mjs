// Existing server-owned Multi controls. Closed candidate, no generic provider endpoint.
import {canonicalNativeProjectContext,canonicalProjectSelection,sameProjectSelection} from "./shared-native-project-context.mjs";
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const legacyMultiIds=Object.freeze({chatgpt:"gpt-6-sol",deepseek:"deepseek-v4-1-flash",gemini:"gemini-3-7-flash"});
export const legacyMultiNames=Object.freeze({chatgpt:"ChatGPT",deepseek:"DeepSeek",gemini:"Gemini"});
const statuses=new Set(["ready","claimed","completed","stopped","settlement_unknown"]);
const id=x=>{if(!UUID.test(x))throw Error("Некорректный идентификатор Мульти-ИИ.");return x;};
const check=(x,rq)=>{if(!x||x.id!==rq||!statuses.has(x.status)||!Array.isArray(x.replies)||!Array.isArray(x.participants)||!Number.isSafeInteger(x.currentIndex)||x.currentIndex<0||x.currentIndex>x.participants.length)throw Error("Состояние раунда не подтверждено.");return x;};
const richModels=new Set(Object.values(legacyMultiIds));
const researchStatuses=new Set(["queued","running","ready","failed","unknown","cancelled","disabled"]);
function verifyResearch(job,citations,role="assistant"){
 if(job==null){if(citations!==undefined&&(!Array.isArray(citations)||citations.length))throw Error("Источники исследования не подтверждены.");return;}
 id(job);if(!Array.isArray(citations)||citations.length>60||role==="user"&&citations.length)throw Error("Источники исследования не подтверждены.");
 if(role==="assistant"&&!citations.length)throw Error("Источники ответа не подтверждены.");
 for(const c of citations){let u;try{u=new URL(c?.url);}catch{throw Error("Источник не подтверждён.");}
  if(!UUID.test(c?.source_id)||typeof c.label!=="string"||!/^S[0-9]{1,3}$/.test(c.label)||!["https:","http:"].includes(u.protocol)||u.username||u.password||typeof c.quote!=="string"||c.quote.length<15||c.quote.length>500||c.title!=null&&(typeof c.title!=="string"||c.title.length>500))throw Error("Источник не подтверждён.");
 }
}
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

export function createNativeMultiClient(post,{newId=()=>crypto.randomUUID(),transport=null,owner=null,delay=ms=>new Promise(r=>setTimeout(r,ms))}={}){
 let caps=null,catalog=[];
 async function capabilities(){const r=await post({action:"multi-capabilities",richHistoryVersion:1,researchHistoryVersion:1,projectHistoryVersion:1});if(r?.enabled!==true||r.controlsVersion!==1||r.mode!=="owner_direct")throw Error("Новый серверный Мульти-ИИ недоступен.");if(r.researchHistoryVersion===1&&(typeof r.nativeResearch!=="boolean"||!Array.isArray(r.researchModels)||r.researchModels.some(x=>!richModels.has(x))||new Set(r.researchModels).size!==r.researchModels.length))throw Error("Возможности исследования не подтверждены.");if(r.projectHistoryVersion===1&&typeof r.nativeProject!=="boolean")throw Error("Возможности проектов не подтверждены.");caps=r;return r;}
 const researchVersion=()=>({...caps?.researchHistoryVersion===1?{researchHistoryVersion:1}:{},...caps?.projectHistoryVersion===1?{projectHistoryVersion:1}:{}});
 async function models(){const r=await post({action:"catalog"});if(r?.catalogVersion!==1||!Array.isArray(r.models)||r.models.length<1||r.models.length>50)throw Error("Каталог моделей не подтверждён.");const seen=new Set();for(const x of r.models){if(typeof x.id!=="string"||!/^[-a-z0-9.]{1,120}$/.test(x.id)||seen.has(x.id)||typeof x.name!=="string"||!x.name.trim()||x.name.length>80||typeof x.available!=="boolean")throw Error("Каталог моделей не подтверждён.");seen.add(x.id);}catalog=r.models.map(({id,name,available})=>({id,name,available}));return catalog;}
 const participants=keys=>multiParticipants(keys,catalog.length?catalog:null);
 const verifyMode=(r,sequential)=>{if((!sequential&&r.discussionMode!=="independent")||(sequential&&r.discussionMode!=null&&r.discussionMode!=="sequential"))throw Error("Режим обсуждения не подтверждён.");return r;};
 function scopedRound(x,rq,chat=null,branch=null){
  const r=check(x,rq);id(r.chatId);id(r.branchId);
  if(chat!==null&&r.chatId!==chat||branch!==null&&r.branchId!==branch)throw Error("Раунд принадлежит другому диалогу.");
  if(r.attachments!==undefined)verifyFiles(r.attachments,r.chatId,owner);
  if(r.projectContext!==undefined){if(caps?.projectHistoryVersion!==1)throw Error("Нужна новая версия для истории проектов.");canonicalNativeProjectContext(r.projectContext);}
  if(r.researchMode){if(caps?.researchHistoryVersion!==1||!['web','deep'].includes(r.researchMode)||!UUID.test(r.researchId)||!researchStatuses.has(r.researchStatus))throw Error('Исследование не подтверждено.');for(const reply of r.replies){if(reply.researchId!==r.researchId)throw Error('Ответ относится к другому исследованию.');verifyResearch(reply.researchId,reply.citations);}}
  else if(r.researchId!=null||r.replies.some(x=>x.researchId!=null||Array.isArray(x.citations)&&x.citations.length))throw Error('Исследование не подтверждено.');
  return r;
 }
 async function listAll(){let cursor=null;const out=[],seen=new Set();for(let i=0;i<251;i++){const r=await post({action:"multi-list",...(cursor?{cursor}:{})});if(!Array.isArray(r?.chats)||r.chats.length>20)throw Error("Список Мульти-ИИ не подтверждён.");for(const c of r.chats){id(c.chat_id);id(c.branch_id);const key=c.chat_id+":"+c.branch_id;if(seen.has(key)||!Array.isArray(c.participants)||c.participants.length<2||c.participants.length>15||c.round_id!=null&&!UUID.test(c.round_id))throw Error("Некорректная история Мульти-ИИ.");seen.add(key);out.push(c);}if(r.nextCursor==null)return out;const next=r.nextCursor;if(!UUID.test(next.chatId)||!UUID.test(next.branchId)||typeof next.pinned!=="boolean"||!Number.isFinite(Date.parse(next.updatedAt))||JSON.stringify(next)===JSON.stringify(cursor))throw Error("Некорректная страница истории.");cursor=next;}throw Error("Список слишком велик.");}
 async function restoreAll(chat,branch){id(chat);id(branch);let before=null;const out=[],seen=new Set();for(let i=0;i<251;i++){const project=caps?.projectHistoryVersion===1,research=caps?.researchHistoryVersion===1,rich=caps?.richHistoryVersion===1;const r=await post(project?{action:"multi-restore-project",clientControlsVersion:1,projectHistoryVersion:1,researchHistoryVersion:1,chatId:chat,branchId:branch,before}:research?{action:"multi-restore-research",clientControlsVersion:1,researchHistoryVersion:1,chatId:chat,branchId:branch,before}:rich?{action:"multi-restore-rich",clientControlsVersion:1,richHistoryVersion:1,chatId:chat,branchId:branch,before}:{action:"multi-restore",chatId:chat,branchId:branch,before});if(!Array.isArray(r?.messages)||r.messages.length>20)throw Error("Сообщения не подтверждены.");let last=before;for(const m of r.messages){if(!UUID.test(m.id)||seen.has(m.id)||!Number.isSafeInteger(m.sequence_no)||m.sequence_no<0||last!=null&&m.sequence_no>=last||!["user","assistant"].includes(m.role)||typeof m.content!=="string")throw Error("Нарушена история сообщений.");if(project){if(!Object.hasOwn(m,"project_context")||m.project_context!=null&&m.role!=="user")throw Error("История проекта не подтверждена.");if(m.project_context!=null)canonicalNativeProjectContext(m.project_context);}else if(m.project_context!=null)throw Error("Нужна новая версия для истории проектов.");if(research||project){if(!Object.hasOwn(m,'research_job_id')||!Array.isArray(m.citations))throw Error('История исследования не подтверждена.');verifyFiles(m.attachments,chat,owner,m.role);verifyResearch(m.research_job_id,m.citations,m.role);}else if(m.research_job_id!=null||Array.isArray(m.citations)&&m.citations.length)throw Error('Нужна новая версия для истории исследования.');else if(rich)verifyFiles(m.attachments,chat,owner,m.role);else if(m.attachments!==undefined&&(!Array.isArray(m.attachments)||m.attachments.length))throw Error("Нужна новая версия для истории вложений.");seen.add(m.id);last=m.sequence_no;out.push(m);}if(r.nextBefore==null)return out.reverse();if(!Number.isSafeInteger(r.nextBefore)||r.nextBefore<0||r.nextBefore!==last)throw Error("Некорректный курсор.");before=r.nextBefore;}throw Error("История слишком велика.");}
 async function action(name,round,extra={}){return scopedRound(await post({action:name,clientControlsVersion:1,...researchVersion(),roundId:id(round),...extra}),round);}

 function projectInput(project,confirmed){
  if(caps?.projectHistoryVersion!==1||caps.nativeProject!==true||caps.researchHistoryVersion!==1)throw Error("Проекты Мульти-ИИ пока недоступны.");
  if(confirmed!==true||!project||!UUID.test(project.id)||!Number.isSafeInteger(project.revision)||project.revision<0)throw Error("Подтвердите выбранную версию проекта.");
  return {projectId:project.id,workspaceRevision:project.revision,confirmed:true,...(project.selection==null?{}:{selection:canonicalProjectSelection(project.selection)})};
 }
 function exactProject(r,project){if(!r.projectContext||r.projectContext.project.id!==project.id||r.projectContext.workspaceRevision!==project.revision||(project.selection==null?r.projectContext.version!==3:r.projectContext.version!==4||!sameProjectSelection(r.projectContext.selection,project.selection)))throw Error("Контекст проекта не подтверждён.");return r;}
 async function startProject(args){
  const {chatId=newId(),branchId=newId(),roundId=newId(),prompt,participants,sequential=true,sharePreviousRounds=true,project,projectConfirmed=false,mode=null,files=[],useExisting=false,withFiles=false}=args;
  const binding=projectInput(project,projectConfirmed);[chatId,branchId,roundId].forEach(id);
  const query=mode===null?prompt:researchInput(prompt,participants,mode,projectConfirmed);
  if(withFiles||files.length||useExisting)return startWithFiles({...args,chatId,branchId,roundId,prompt:query,researchMode:mode,researchConfirmed:projectConfirmed});
  const body={action:"multi-create-project",clientControlsVersion:1,...researchVersion(),chatId,branchId,roundId,prompt:query,participants,historyMode:"standard",sharePreviousRounds,discussionMode:sequential?"sequential":"independent",...binding,mode};
  const exact=r=>{if(mode!==null&&r.researchMode!==mode||mode===null&&r.researchMode!==undefined)throw Error("Режим исследования не подтверждён.");return exactProject(verifyMode(r,sequential),project);};
  try{return {...exact(scopedRound(await post(body),roundId,chatId,branchId)),preparedConfirmed:true};}
  catch(error){if(error?.code==="workspace_conflict")throw Error("Проект изменился на другом устройстве. Выберите его заново.");try{const r=exact(await action("multi-status",roundId));if(r.chatId!==chatId||r.branchId!==branchId)throw Error("Раунд не подтверждён.");return {...r,interrupted:true,preparedConfirmed:true};}catch{return {id:roundId,chatId,branchId,status:"receipt_unconfirmed",interrupted:true};}}
 }
 async function start({chatId=newId(),branchId=newId(),roundId=newId(),prompt,participants,sequential=true,sharePreviousRounds=true}){id(chatId);id(branchId);id(roundId);const body={action:"multi-create",clientControlsVersion:1,...researchVersion(),chatId,branchId,roundId,prompt,participants,historyMode:"standard",sharePreviousRounds,discussionMode:sequential?"sequential":"independent"};try{return verifyMode(scopedRound(await post(body),roundId,chatId,branchId),sequential);}catch{try{const r=verifyMode(await action("multi-status",roundId),sequential);if(r.chatId!==chatId||r.branchId!==branchId)throw Error("Раунд не подтверждён.");return {...r,interrupted:true};}catch{return {id:roundId,chatId,branchId,status:"receipt_unconfirmed",interrupted:true};}}}
 function researchInput(prompt,participants,mode,confirmed){
  if(caps?.researchHistoryVersion!==1||caps.nativeResearch!==true||typeof transport?.nativeResearchStep!=="function")throw Error("Совместное исследование пока недоступно.");
  if(confirmed!==true||!["web","deep"].includes(mode)||typeof prompt!=="string"||prompt.trim().length<1||prompt.trim().length>500)throw Error("Требуется подтверждение поискового запроса до 500 символов.");
  const ids=participants.map(x=>x.modelId);if(ids.length<2||new Set(ids).size!==ids.length||ids.some(x=>!caps.researchModels.includes(x)))throw Error("Выберите поддерживаемые модели исследования.");
  return prompt.trim();
 }
 async function startResearch(args){
  const {chatId=newId(),branchId=newId(),roundId=newId(),prompt,participants,sequential=true,sharePreviousRounds=true,mode,confirmed=false,files=[],useExisting=false,withFiles=false}=args;
  const query=researchInput(prompt,participants,mode,confirmed);[chatId,branchId,roundId].forEach(id);
  if(withFiles||files.length||useExisting)return startWithFiles({...args,chatId,branchId,roundId,prompt:query,researchMode:mode,researchConfirmed:true});
  const body={action:"multi-create-research",clientControlsVersion:1,researchHistoryVersion:1,chatId,branchId,roundId,prompt:query,query,mode,confirmed:true,participants,historyMode:"standard",sharePreviousRounds,discussionMode:sequential?"sequential":"independent"};
  const exact=r=>{if(r.researchMode!==mode||!UUID.test(r.researchId))throw Error('Исследование не подтверждено.');return verifyMode(r,sequential);};
  try{return exact(scopedRound(await post(body),roundId,chatId,branchId));}catch{try{const r=exact(await action("multi-status",roundId));if(r.chatId!==chatId||r.branchId!==branchId)throw Error();return {...r,interrupted:true};}catch{return {id:roundId,chatId,branchId,status:"receipt_unconfirmed",interrupted:true};}}
 }
 async function pendingUploads(){return transport&&caps?.nativeCleanupVersion===1?transport.nativePendingUploads():[];}
 async function uploadForBranch(chat,branch){id(chat);id(branch);return transport&&caps?.nativeCleanupVersion===1?transport.nativeUploadForBranch(chat,branch):{state:"not_found"};}
 async function startWithFiles({chatId=newId(),branchId=newId(),roundId=newId(),requestId=newId(),prompt,participants,sequential=true,sharePreviousRounds=true,files=[],useExisting=false,researchMode=null,researchConfirmed=false,project=null,projectConfirmed=false}){
  const binding=project===null?null:projectInput(project,projectConfirmed);
  if(researchMode!==null)prompt=researchInput(prompt,participants,researchMode,researchConfirmed);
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
  if(batch.state==="prepared"||batch.state==="ready"&&files.some(f=>f.source))batch=await transport.nativeUploadReady(id(batch.batch),files);
  if(batch.state!=="ready")return {uploadPending:true,batch,chatId,branchId,roundId,status:"upload_pending"};
  if(batch.chatId!==chatId||batch.branchId!==branchId||batch.roundId!==roundId||JSON.stringify(batch.modelIds)!==JSON.stringify(models))throw Error("Загрузка не соответствует раунду.");
  const body={action:binding?"multi-create-project":researchMode?"multi-create-research":"multi-create-with-attachments",clientControlsVersion:1,...researchVersion(),...(binding?{...binding,mode:researchMode}:researchMode?{query:prompt,mode:researchMode,confirmed:true}:{}),chatId,branchId,roundId,attachmentBatch:id(batch.batch),prompt,participants,historyMode:"standard",sharePreviousRounds,discussionMode:sequential?"sequential":"independent"};
  try{const r=verifyMode(scopedRound(await post(body),roundId,chatId,branchId),sequential);if(!r.attachments?.length||researchMode&&r.researchMode!==researchMode)throw Error("Вложения или исследование не подтверждены.");if(project)exactProject(r,project);return {...r,preparedConfirmed:true};}
  catch(error){if(error?.code==="workspace_conflict")throw Error("Проект изменился на другом устройстве. Выберите его заново.");try{const r=verifyMode(await action("multi-status",roundId),sequential);if(r.chatId!==chatId||r.branchId!==branchId||!r.attachments?.length||researchMode&&r.researchMode!==researchMode)throw Error("Раунд не подтверждён.");if(project)exactProject(r,project);return {...r,preparedConfirmed:true,interrupted:true};}
   catch{return {id:roundId,chatId,branchId,status:"receipt_unconfirmed",interrupted:true};}}
 }
 async function run(round,onState=()=>{}){
  if(round.interrupted||round.status!=="ready")return round;
  const independent=round.discussionMode==="independent",project=round.projectContext===undefined?null:{id:round.projectContext.project.id,revision:round.projectContext.workspaceRevision,selection:round.projectContext.selection??null};
  const frozen=round.projectContext===undefined?null:JSON.stringify(round.projectContext);const ensureProject=r=>{if(project){exactProject(r,project);if(JSON.stringify(r.projectContext)!==frozen)throw Error("Контекст проекта изменился.");}return r;};
  if(round.researchMode){
   try{
    if(!UUID.test(round.researchId)||caps?.researchHistoryVersion!==1||typeof transport?.nativeResearchStep!=="function")throw Error();
    let polls=0;while(round.status==="ready"&&["queued","running"].includes(round.researchStatus)&&polls++<20&&!round.researchCancelRequested){
     if(round.researchStatus==="queued")await transport.nativeResearchStep(round.id,round.researchId);
     await delay(2000);const observed=ensureProject(await action("multi-status",round.id));if(independent)verifyMode(observed,false);round=observed;await onState(round);
    }
    if(round.status!=="ready"||round.researchStatus!=="ready"||round.researchCancelRequested)return round;
   }catch{return {...round,interrupted:true};}
  }for(let i=0;i<15&&round.status==="ready";i++){const before=round.currentIndex;try{const advanced=ensureProject(await action("multi-advance",round.id,{expectedIndex:before}));if(independent)verifyMode(advanced,false);round=advanced;}catch{try{round=ensureProject(await action("multi-status",round.id));}catch{}return {...round,interrupted:true};}await onState(round);if(round.currentIndex<=before)return {...round,interrupted:true};}return round;}
 async function control(round,name,confirmed=false){const allow={stop:"multi-stop",resume:"multi-resume",skip:"multi-skip",retry:"multi-retry",reconcile:"multi-reconcile"};if(!allow[name])throw Error("Неизвестная операция.");if(["retry","reconcile"].includes(name)&&confirmed!==true)throw Error("Требуется подтверждение.");return action(allow[name],round.id,{...(name==="stop"?{}:{expectedIndex:round.currentIndex}),...(name==="retry"?{confirmed:true}:name==="reconcile"?{decision:"skip_unknown",confirmed:true}:{})});}
 async function cancelResearch(round,confirmed){if(confirmed!==true||caps?.researchHistoryVersion!==1||!UUID.test(round?.researchId))throw Error('Требуется подтверждение отмены.');return action('multi-research-cancel',round.id,{confirmed:true});}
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
  if(r.state!=="deleted")throw Error(r.state==="cleanup_pending"?"Идёт сверка загрузки; повторите позже.":r.state==="research_pending"?"Остановите исследование и дождитесь подтверждения начатых шагов.":r.state==="round_pending"?"Сначала остановите активный или проверьте незавершённый раунд.":"Удаление ещё не подтверждено. Повторите проверку позже.");
  return r;
 }
 async function remove(chatIds,confirmed){if(!confirmed||!Array.isArray(chatIds)||!chatIds.length||chatIds.length>100||new Set(chatIds).size!==chatIds.length)throw Error("Требуется подтверждение.");chatIds.forEach(id);
  if(caps?.nativeCleanupVersion===1&&transport){for(const c of chatIds)await cleanup(c,null,true);return;}
  if(caps?.richHistoryVersion===1)throw Error("Серверное удаление вложений пока недоступно.");
  const r=await post({action:"multi-delete",chatIds,confirmed:true});if(r?.ok!==true)throw Error("Удаление не подтверждено.");
 }
 return Object.freeze({capabilities,models,participants,listAll,restoreAll,start,startProject,startResearch,startWithFiles,cancelResearch,uploadForBranch,pendingUploads,cancelUpload:(chat,batch,confirmed)=>cleanup(chat,batch,confirmed),run,status:round=>action("multi-status",round),control,rename:(chat,title)=>metadata(chat,"rename",title),pin:(chat,pinned)=>metadata(chat,"pin",pinned),remove});
}
