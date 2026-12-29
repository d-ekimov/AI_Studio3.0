import {CHAT_NOTE_KINDS} from "./chat-settings-client.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
const bounded=(s,n)=>typeof s==="string"&&new TextEncoder().encode(s).length<=n;
const modelId=s=>typeof s==="string"&&s.trim()&&s.length<=120;
const revision=x=>Number.isSafeInteger(x)&&x>=0;
const scopeOk=s=>uuid.test(s.chatId)&&uuid.test(s.branchId)&&uuid.test(s.roundId);
function fail(){throw Error("multi_memory_unconfirmed");}
export async function readMultiMemory(client,scope){if(!scopeOk(scope))fail();const r=await client.multiMemoryRead(scope.chatId,scope.branchId);
 if(exact(r,["state"])&&r.state==="disabled")return null;
 if(!exact(r,["state","chatId","branchId","roundId","revision","contextReady","roundPending","participants","notes"])||r.state!=="ok"||r.chatId!==scope.chatId||r.branchId!==scope.branchId||r.roundId!==scope.roundId||!revision(r.revision)||typeof r.contextReady!=="boolean"||typeof r.roundPending!=="boolean"||!Array.isArray(r.participants)||r.participants.length<2||r.participants.length>15||!Array.isArray(r.notes)||r.notes.length>100)fail();
 const roster=new Set();for(const p of r.participants){if(!exact(p,["id","name"])||!modelId(p.id)||typeof p.name!=="string"||[...p.name].length>80||roster.has(p.id))fail();roster.add(p.id);}
 const notes=new Set();for(const n of r.notes){if(!exact(n,["id","participantId","visibility","kind","content","pinned","enabled","updatedAt"])||!uuid.test(n.id)||notes.has(n.id)||!(n.visibility==="shared"&&n.participantId===null||n.visibility==="private"&&modelId(n.participantId))||!Object.hasOwn(CHAT_NOTE_KINDS,n.kind)||!bounded(n.content,1000)||!n.content.trim()||typeof n.pinned!=="boolean"||typeof n.enabled!=="boolean"||!Number.isFinite(Date.parse(n.updatedAt)))fail();notes.add(n.id);}
 return Object.freeze({...r,participants:Object.freeze(r.participants.map(p=>Object.freeze({...p}))),notes:Object.freeze(r.notes.map(n=>Object.freeze({...n})))});
}
export async function saveMultiMemory(client,scope,view,action,options,request){
 if(!scopeOk(scope)||view.chatId!==scope.chatId||view.branchId!==scope.branchId||view.roundId!==scope.roundId||!revision(view.revision)||view.roundPending||!uuid.test(request))fail();
 let id,visibility=null,participant=null,kind=null,content=null,pinned=null,enabled=null;
 if(action==="upsert"){
  if(!exact(options,["id","visibility","participantId","kind","content","pinned","enabled"])||!uuid.test(options.id)||!(options.visibility==="shared"&&options.participantId===null||options.visibility==="private"&&view.participants.some(p=>p.id===options.participantId))||!Object.hasOwn(CHAT_NOTE_KINDS,options.kind)||!bounded(options.content,1000)||!options.content.trim()||typeof options.pinned!=="boolean"||typeof options.enabled!=="boolean"||options.enabled&&!view.contextReady)fail();
  const previous=view.notes.find(n=>n.id===options.id);if(previous&&(previous.visibility!==options.visibility||previous.participantId!==options.participantId))fail();
  ({id,visibility,participantId:participant,kind,content,pinned,enabled}=options);
 }else if(action==="delete"){if(!exact(options,["id"])||!uuid.test(options.id)||!view.notes.some(n=>n.id===options.id))fail();id=options.id;}else fail();
 const r=await client.multiMemoryChange(scope.chatId,scope.branchId,scope.roundId,view.revision,request,action,id,visibility,participant,kind,content,pinned,enabled);
 if(exact(r,["state","revision"])&&["saved","replayed"].includes(r.state)&&r.revision===view.revision+1)return r.state;
 if(exact(r,["state","revision"])&&["conflict","round_pending","participant_unavailable","scope_conflict","capacity"].includes(r.state)&&revision(r.revision))return r.state;
 if(exact(r,["state"])&&["disabled","context_unavailable","request_conflict","invalid","not_found"].includes(r.state))return r.state;fail();
}
