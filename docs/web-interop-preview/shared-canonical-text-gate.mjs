// Candidate exact canonical turn gateway; no production import/deployment.
export class SharedTurnError extends Error {constructor(status,message){super(message);this.status=status;}}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const lengthNames=new Set(["short","medium","long"]);
const states=new Set(["prepared","claimed","unknown","reconcile","settled","cancelled","not_found","context_conflict","research_pending","research_answer_pending","upload_pending"]);
function checkedState(value){if(!value||typeof value!=="object"||!states.has(value.state))throw new SharedTurnError(503,"Не удалось проверить состояние запроса.");const revision=value.revision;if(revision!==undefined&&revision!==null&&(!Number.isSafeInteger(revision)||revision<1))throw new SharedTurnError(503,"Состояние запроса не подтверждено.");return {state:value.state,...(revision?{revision}:{})};}
export function verifiedSessionContext(authorization,owner) {
 // This parses claims only after the actual gateway has authenticated this same bearer via Auth /user.
 try{if(!uuid.test(owner)||typeof authorization!=="string"||!authorization.startsWith("Bearer "))throw Error();
 const part=authorization.slice(7).split(".")[1];const decoded=Uint8Array.from(atob(part.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0));
 const j=JSON.parse(new TextDecoder().decode(decoded));
 if(j.sub!==owner||j.role!=="authenticated"||j.client_id!=null||!uuid.test(j.session_id)||!["aal1","aal2"].includes(j.aal)||!Number.isFinite(j.exp)||j.exp<=Date.now()/1000)throw Error();
 return {session:j.session_id,aal:j.aal};}catch{throw new SharedTurnError(403,"Войдите повторно для синхронизации.");}
}
export function createSharedTurnStore({supabaseUrl,anonKey,authorization,serviceKey,fetcher=fetch}) {
 let base;try{const u=new URL(supabaseUrl);if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/")throw Error();base=u.origin;}catch{throw new SharedTurnError(503,"Сервер истории недоступен.");}
 if(!anonKey||!serviceKey||!authorization)throw new SharedTurnError(503,"Сервер истории недоступен.");
 async function call(name,body,service=false){
  const res=await fetcher(base+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:service?serviceKey:anonKey,authorization:service?"Bearer "+serviceKey:authorization,"content-type":"application/json"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(10000)});
  if(!res.ok)throw new SharedTurnError(res.status===401||res.status===403?403:503,"Сервер истории не подтвердил операцию.");
  const data=await res.json();if(!data||typeof data!=="object"||Array.isArray(data))throw new SharedTurnError(503,"Сервер истории вернул неподтверждённое состояние.");return data;
 }
 return {
  status:(owner,chat,request)=>call("ai_shared_turn_status_v2",{p_expected:owner,p_chat:chat,p_request:request}),
  claim:(owner,session,aal,chat,request)=>call("ai_shared_turn_claim_v2",{p_owner:owner,p_session:session,p_aal:aal,p_chat:chat,p_request:request},true),
  settle:(owner,chat,request,claim,outcome,response=null)=>call("ai_shared_turn_settle_v2",{p_owner:owner,p_chat:chat,p_request:request,p_claim:claim,p_outcome:outcome,p_response:response},true),
  settleGrounded:(owner,chat,request,claim)=>call("ai_shared_research_answer_settle_v2",{p_owner:owner,p_chat:chat,p_request:request,p_claim:claim},true),
  reconcileGrounded:(owner,session,aal,chat,request)=>call("ai_shared_research_answer_reconcile_v2",{p_owner:owner,p_session:session,p_aal:aal,p_chat:chat,p_request:request},true)
 };
}
export async function canonicalTextTurn({body,user,authorization,store,selectModel,makePayload,runProvider,runGrounded,beforeClaim=()=>{}}) {
 if(!body||typeof body!=="object"||Array.isArray(body)||body.action!=="shared-chat-turn"||Object.keys(body).some(k=>!["action","chatId","requestId"].includes(k))||!uuid.test(body.chatId)||!uuid.test(body.requestId))throw new SharedTurnError(400,"Некорректный запрос синхронизации.");
 const owner=user.id,chat=body.chatId,request=body.requestId;const session=verifiedSessionContext(authorization,owner);
 const status=await store.status(owner,chat,request);const checked=checkedState(status);
 const researchId=status.researchId??null,grounded=researchId!==null;
 if(grounded&&!uuid.test(researchId))throw new SharedTurnError(503,"Исследование не подтверждено.");
 if(checked.state!=="prepared"){
  if(grounded&&["claimed","unknown","reconcile"].includes(checked.state)&&typeof store.reconcileGrounded==="function"){try{return checkedState(await store.reconcileGrounded(owner,session.session,session.aal,chat,request));}catch{return checked;}}
  return checked;
 }
 if(status.researchMode&&!grounded)return {state:"research_answer_pending",revision:checked.revision};
 if(typeof status.model!=="string"||!lengthNames.has(status.responseLength))throw new SharedTurnError(503,"Параметры запроса не подтверждены.");
 const model=selectModel(status.model,status.responseLength);if(!model||grounded&&(!model.alias||typeof runGrounded!=="function"||typeof store.settleGrounded!=="function"))return {state:"model_unavailable",revision:checked.revision};
 beforeClaim();
 const claim=await store.claim(owner,session.session,session.aal,chat,request);
 if(claim?.state!=="admitted")return checkedState(claim);
 if(!uuid.test(claim.claim))throw new SharedTurnError(503,"Запуск не подтверждён. Повторно запрос не отправляйте.");
 const settle=async(outcome,response=null)=>{
  // Reconcile only the same receipt, never retry provider.
  for(let n=0;n<2;n++){try{return await store.settle(owner,chat,request,claim.claim,outcome,response);}catch{}}
  return {state:"receipt_unconfirmed"};
 };
 let payload;
 try{
  if(claim.model!==status.model||claim.responseLength!==status.responseLength||(claim.researchId??null)!==researchId||!Array.isArray(claim.messages))throw Error("claim mismatch");
  payload=await makePayload(claim.messages,model);
 }catch{
  const result=await settle("not_dispatched");return {state:result.state==="cancelled"?"cancelled":"receipt_unconfirmed",...(result.revision?{revision:result.revision}:{})};
 }
 if(grounded){
  let raw=null;
  try{raw=await runGrounded(payload,model,{researchId,request});}catch{} // receipt may already exist; do not retry either provider operation.
  let settled;
  for(let n=0;n<2;n++){try{settled=await store.settleGrounded(owner,chat,request,claim.claim);break;}catch{}}
  if(settled?.state==="settled"&&Number.isSafeInteger(settled.revision)&&settled.revision>0)return {state:"settled",revision:settled.revision,modelId:model.id};
  if(typeof raw?.content==="string"&&raw.content.trim()&&raw.content.length<=100000)return {state:"receipt_unconfirmed",content:raw.content,modelId:model.id};
  if(settled?.state==="unknown"||settled?.state==="reconcile")return {state:settled.state};
  return {state:"receipt_unconfirmed"};
 }
 let answer;
 try{answer=await runProvider(payload,model);if(typeof answer!=="string"||!answer.trim()||answer.length>100000)throw Error("invalid answer");}
 catch{await settle("unknown");return {state:"unknown"};}
 const result=await settle("answered",answer);
 if(result.state==="settled"&&Number.isSafeInteger(result.revision)&&result.revision>0)return {state:"settled",revision:result.revision,modelId:model.id};
 // Keep answer visible for recovery if persistence is uncertain; never re-run to recover it.
 return {state:"receipt_unconfirmed",content:answer,modelId:model.id};
}
