// Candidate for the actual deployed gateway, not imported by the working server.
export class LegacyDispatchUnavailable extends Error {
  constructor(status, message) { super(message); this.status=status; }
}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function legacyDispatchStore({supabaseUrl, serviceKey, fetcher=fetch}) {
  let base; try { const u=new URL(supabaseUrl); if(u.protocol!=="https:"||u.username||u.password||u.search||u.hash||u.pathname!=="/")throw Error();base=u.origin; } catch { throw new LegacyDispatchUnavailable(503,"Сервер истории недоступен."); }
  if(typeof serviceKey!=="string"||!serviceKey)throw new LegacyDispatchUnavailable(503,"Сервер истории недоступен.");
  async function rpc(name,params) {
    const response=await fetcher(base+"/rest/v1/rpc/"+name,{method:"POST",headers:{authorization:"Bearer "+serviceKey,apikey:serviceKey,"content-type":"application/json"},body:JSON.stringify(params),redirect:"error",signal:AbortSignal.timeout(10000)});
    if(!response.ok)throw Error("dispatch_store_unavailable");
    const result=await response.json();if(!result||typeof result!=="object"||Array.isArray(result))throw Error("dispatch_store_invalid");return result;
  }
  return {begin:(owner,attempt)=>rpc("ai_shared_legacy_dispatch_begin_v2",{p_owner:owner,p_attempt:attempt}),finish:(owner,attempt,outcome)=>rpc("ai_shared_legacy_dispatch_finish_v2",{p_owner:owner,p_attempt:attempt,p_outcome:outcome})};
}
export async function withLegacyDispatch({owner,store,dispatch,newAttempt=()=>crypto.randomUUID(),onUnconfirmed=()=>{}}) {
  // owner is sourced only from authenticatedUser, never a body field. No client-supplied attempt.
  const attempt=newAttempt();
  if(!uuid.test(owner)||!uuid.test(attempt))throw new LegacyDispatchUnavailable(503,"Сервер истории недоступен.");
  let begin;try{begin=await store.begin(owner,attempt);}catch{throw new LegacyDispatchUnavailable(503,"Не удалось проверить доступ к истории. ИИ-запрос не запускался.");}
  if(begin?.state==="sealed")throw new LegacyDispatchUnavailable(409,"Синхронизация обновляется. Повторите вход после обновления приложения.");
  if(begin?.state!=="admitted"||begin.attempt!==attempt)throw new LegacyDispatchUnavailable(503,"Не удалось подтвердить запуск. ИИ-запрос не запускался.");
  let value;
  try { value=await dispatch(); }
  catch(error) {
    try{const r=await store.finish(owner,attempt,"unknown");if(r?.state!=="recorded")throw Error();}catch{try{onUnconfirmed("unknown");}catch{}}
    throw error; // no retry, no second provider call
  }
  // An Edge response is not proof of client receipt or persisted history. Never retry a paid call if this acknowledgement is lost.
  try {const r=await store.finish(owner,attempt,"response_ready");if(r?.state!=="recorded")throw Error();} catch {try{onUnconfirmed("response_ready");}catch{}}
  return value;
}
