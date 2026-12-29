// Candidate server-only adapter to the exact rollback-draft SQL. Not constructed by production index.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SHA=/^[0-9a-f]{64}$/;
function scope(x){
 if(!UUID.test(x.owner)||!UUID.test(x.session)||!["aal1","aal2"].includes(x.aal))throw Error("session");
 return {p_owner:x.owner,p_session:x.session,p_aal:x.aal};
}
function binding(x){if(!UUID.test(x.owner)||!UUID.test(x.requestId)||!UUID.test(x.claimId)||!UUID.test(x.holdId))throw Error("claim");return {p_owner:x.owner,p_request:x.requestId,p_claim:x.claimId,p_hold:x.holdId};}
function canonical(v,depth=0){
 if(Number.isSafeInteger(v)&&v>=0&&v<=100000000||v===null)return JSON.stringify(v);
 if(!v||typeof v!=="object"||Array.isArray(v)||depth>2||Object.keys(v).length>32)throw Error("usage");
 return "{"+Object.keys(v).sort().map(k=>{if(!/^[a-z][a-z0-9_]{0,63}$/.test(k)||["constructor","prototype","__proto__"].includes(k))throw Error("usage field");return JSON.stringify(k)+":"+canonical(v[k],depth+1);}).join(",")+"}";
}
export async function usageFingerprint(usage){
 return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(canonical(usage)))),v=>v.toString(16).padStart(2,"0")).join("");
}
async function boundedJSON(r){
 if(!r.body||Number(r.headers.get("content-length"))>32768)throw Error("receipt");
 const reader=r.body.getReader(),decoder=new TextDecoder("utf-8",{fatal:true});let s="",n=0;
 try{for(;;){const {done,value}=await reader.read();if(done)break;n+=value.length;if(n>32768)throw Error("receipt");s+=decoder.decode(value,{stream:true});}return JSON.parse(s+decoder.decode());}
 catch(e){await reader.cancel().catch(()=>{});throw e;}finally{reader.releaseLock();}
}
export function createQuickWalletAdapter({supabaseUrl,serviceKey,fetcher=fetch}){
 const u=new URL(supabaseUrl);
 if(u.protocol!=="https:"||u.username||u.password||u.pathname!=="/"||u.search||u.hash||!serviceKey)throw Error("wallet configuration");
 const headers={apikey:serviceKey,authorization:"Bearer "+serviceKey,"content-type":"application/json"};
 async function rpc(name,args){const r=await fetcher(u.origin+"/rest/v1/rpc/ai_quick_chat_"+name+"_v1",{method:"POST",headers,body:JSON.stringify(args),redirect:"error",cache:"no-store",signal:AbortSignal.timeout(15000)});if(!r.ok)throw Error("wallet unavailable");return boundedJSON(r);}
 return Object.freeze({
  capability:x=>rpc("capability",scope(x)),
  current:async x=>await rpc("current",scope(x))===true,
  reserve:x=>{if(!UUID.test(x.requestId)||!SHA.test(x.fingerprint)||typeof x.modelId!=="string"||typeof x.route!=="string"||!Number.isSafeInteger(x.inputBytes)||x.inputBytes<1||x.inputBytes>24000)throw Error("quote binding");return rpc("reserve",{...scope(x),p_request:x.requestId,p_model:x.modelId,p_route:x.route,p_fingerprint:x.fingerprint,p_input_bytes:x.inputBytes});},
  markDispatch:x=>rpc("mark_dispatch",{...scope(x),...binding(x)}),
  unknown:x=>rpc("unknown",binding(x)),
  settle:async x=>{if(typeof x.providerId!=="string"||!x.providerId||x.providerId.length>160)throw Error("provider identity");return rpc("settle",{...binding(x),p_provider_id:x.providerId,p_stream_usage_hash:await usageFingerprint(x.usage)});}
 });
}
