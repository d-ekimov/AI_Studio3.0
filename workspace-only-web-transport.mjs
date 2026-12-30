// Only workspace RPCs. No enrolment/import, chat, upload, provider or edge transport.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const validId=x=>typeof x==="string"&&UUID.test(x);
class TransportError extends Error{constructor(code){super(code);this.code=code;}}
function identity(s){try{if(!validId(s?.user?.id)||typeof s.access_token!=="string")return null;const p=s.access_token.split(".")[1];const j=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(p.replace(/-/g,"+").replace(/_/g,"/")),c=>c.charCodeAt(0))));if(j.sub!==s.user.id||!validId(j.session_id)||j.role!=="authenticated"||j.client_id!=null||!["aal1","aal2"].includes(j.aal))return null;return{id:s.user.id,sid:j.session_id,token:s.access_token,aal:j.aal};}catch{return null;}}
const NAMES=Object.freeze({capability:"ai_shared_workspace_capability_v2",read:"ai_shared_workspace_read_v2",apply:"ai_shared_workspace_apply_v2",receipt:"ai_shared_workspace_receipt_v2"});
async function bounded(r){const reader=r.body?.getReader();if(!reader)throw new TransportError("invalid_response");let size=0;const chunks=[];try{for(;;){const x=await reader.read();if(x.done)break;if((size+=x.value.byteLength)>1000000)throw new TransportError("invalid_response");chunks.push(x.value);}const all=new Uint8Array(size);let off=0;for(const c of chunks){all.set(c,off);off+=c.byteLength;}return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(all));}finally{await reader.cancel().catch(()=>{});}}
export async function createWorkspaceOnlyTransport(client,{enabled=false,owner,baseUrl,publishableKey,fetcher=globalThis.fetch,onInvalidate=()=>{}}={}){
 if(enabled!==true||!validId(owner))throw new TransportError("not_enabled");
 const u=new URL(baseUrl);if(u.protocol!=="https:"||!/^([a-z0-9]{1,64})\.supabase\.co$/.test(u.hostname)||u.port||u.username||u.password||u.pathname!=="/"||u.search||u.hash||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey))throw new TransportError("origin");
 async function session(){const r=await client.auth.getSession();if(r?.error)throw new TransportError("account_changed");return identity(r?.data?.session);}
 async function assured(s){const r=await client.auth.mfa.getAuthenticatorAssuranceLevel();return !r?.error&&r?.data?.currentLevel===s.aal&&!(r?.data?.nextLevel==="aal2"&&s.aal!=="aal2");}
 const original=await session();if(original?.id!==owner||!await assured(original))throw new TransportError("denied");
 let closed=false,eligible=false;const pending=new Set();let sub;
 const same=s=>s?.id===owner&&s.sid===original.sid&&s.aal===original.aal;
 function invalidate(){if(closed)return;closed=true;eligible=false;for(const c of pending)c.abort();pending.clear();sub?.unsubscribe();onInvalidate();}
 sub=client.auth.onAuthStateChange?.((_event,s)=>{if(!same(identity(s)))invalidate();})?.data?.subscription;
 async function check(){if(closed)throw new TransportError("account_changed");let s;try{s=await session();if(!same(s)||!await assured(s)||closed)throw new TransportError("account_changed");}catch{invalidate();throw new TransportError("account_changed");}return s;}
 async function call(kind,args){
  if(kind!=="capability"&&!eligible)throw new TransportError("denied");const s=await check();const ctl=new AbortController();pending.add(ctl);const timer=setTimeout(()=>ctl.abort(),60000);
  try{const response=await fetcher(u.origin+"/rest/v1/rpc/"+NAMES[kind],{method:"POST",headers:{apikey:publishableKey,Authorization:"Bearer "+s.token,"Content-Type":"application/json",Accept:"application/json"},body:JSON.stringify({p_expected:owner,...args}),credentials:"omit",cache:"no-store",redirect:"error",signal:ctl.signal});if(response.status===401||response.status===403){invalidate();throw new TransportError("denied");}if(!response.ok)throw new TransportError("unavailable");const data=await bounded(response);await check();return data;}
  catch(e){if(e instanceof TransportError)throw e;throw new TransportError(closed?"account_changed":"unavailable");}finally{clearTimeout(timer);ctl.abort();pending.delete(ctl);}
 }
 return Object.freeze({
  async workspaceCapability(){eligible=false;const r=await call("capability",{});if(r?.version!==2||typeof r.enabled!=="boolean"||typeof r.sealed!=="boolean"||r.enabled&&!r.sealed)throw new TransportError("invalid_response");eligible=r.enabled&&r.sealed;return r;},
  workspaceRead:()=>call("read",{}),
  workspaceApply(revision,mutation,operation){if(!Number.isSafeInteger(revision)||revision<0||!validId(mutation)||!operation||typeof operation!=="object"||Array.isArray(operation))throw new TransportError("invalid");return call("apply",{p_revision:revision,p_mutation:mutation,p_op:operation});},
  workspaceReceipt(mutation){if(!validId(mutation))throw new TransportError("invalid");return call("receipt",{p_mutation:mutation});},
  close:invalidate
 });
}
