// Candidate-only chat profile and notes, with exact chat revision, no local data persistence.
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const rev=x=>Number.isSafeInteger(x)&&x>0;
const exact=(x,keys)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
const bytes=(s,max)=>typeof s==="string"&&new TextEncoder().encode(s).length<=max;
export const CHAT_NOTE_KINDS=Object.freeze({fact:"Факт",rule:"Правило",character:"Персонаж",event:"Событие",preference:"Предпочтение",summary:"Резюме"});
const kind=k=>Object.hasOwn(CHAT_NOTE_KINDS,k);
const date=x=>typeof x==="string"&&Number.isFinite(Date.parse(x));
const profileKeys=["chatId","revision","pinned","archived","systemInstructions","instructionsDispatchReady"];
const noteKeys=["id","kind","content","pinned","createdAt","updatedAt"];
const profileOk=x=>exact(x,profileKeys)&&uuid.test(x.chatId)&&rev(x.revision)&&typeof x.pinned==="boolean"&&typeof x.archived==="boolean"&&bytes(x.systemInstructions,6000)&&typeof x.instructionsDispatchReady==="boolean";
const noteOk=x=>exact(x,noteKeys)&&uuid.test(x.id)&&kind(x.kind)&&bytes(x.content,1000)&&x.content.trim().length>0&&typeof x.pinned==="boolean"&&date(x.createdAt)&&date(x.updatedAt);
function fail(){throw Error("chat_settings_unconfirmed");}
export async function readChatProfiles(client,chats){
 const rows=chats.filter(c=>c.state==="active"),ids=rows.map(c=>c.id);if(ids.length>5000||new Set(ids).size!==ids.length||rows.some(c=>!uuid.test(c.id)||!rev(c.revision)))fail();
 // Empty list still checks server flag; no locally inferred enablement.
 const map=new Map();for(let start=0;start<Math.max(1,ids.length);start+=100){const part=rows.slice(start,start+100),r=await client.chatProfileRead(part.map(c=>c.id));
 if(r?.state==="disabled"&&start===0&&exact(r,["state"]))return null;
 if(!exact(r,["state","rows"])||r.state!=="ok"||!Array.isArray(r.rows)||r.rows.length!==part.length)fail();
 for(const x of r.rows){if(!profileOk(x)||map.has(x.chatId)||!part.some(c=>c.id===x.chatId&&c.revision===x.revision))fail();map.set(x.chatId,Object.freeze({...x}));}
 }return map;
}
export async function readChatMemory(client,chat){if(!uuid.test(chat.id)||!rev(chat.revision))fail();const r=await client.chatMemoryRead(chat.id);
 if(r?.state==="disabled"&&exact(r,["state"]))return null;
 if(!exact(r,["state","revision","contextEnabled","contextReady","linearProven","notes"])||r.state!=="ok"||r.revision!==chat.revision||["contextEnabled","contextReady","linearProven"].some(k=>typeof r[k]!=="boolean")||!Array.isArray(r.notes)||r.notes.length>100||!r.notes.every(noteOk)||new Set(r.notes.map(n=>n.id)).size!==r.notes.length)fail();
 return Object.freeze({...r,notes:Object.freeze(r.notes.map(n=>Object.freeze({...n})))});
}
export function historyOrder(chats,profiles,showArchived){
 return chats.filter(c=>showArchived||!profiles?.get(c.id)?.archived).sort((a,b)=>Number(profiles?.get(b.id)?.pinned===true)-Number(profiles?.get(a.id)?.pinned===true)||(Date.parse(b.updated_at)||0)-(Date.parse(a.updated_at)||0));
}
function receipt(r,expected){if(exact(r,["state","revision"])&&["saved","replayed"].includes(r.state)&&r.revision===expected+1)return r.state;
 if(exact(r,["state","revision"])&&["conflict","turn_pending","request_conflict","lineage_unverified","capacity"].includes(r.state)&&rev(r.revision))return r.state;
 if(exact(r,["state"])&&["disabled","invalid","not_found"].includes(r.state))return r.state;fail();}
export async function saveChatProfile(client,chat,action,value,request){if(!uuid.test(chat.id)||!rev(chat.revision)||!uuid.test(request)||!(["pin","archive"].includes(action)&&typeof value==="boolean"||action==="instructions"&&bytes(value,6000)))fail();
 return receipt(await client.chatProfileChange(chat.id,chat.revision,request,action,action==="instructions"?null:value,action==="instructions"?value:null),chat.revision);
}
export async function saveChatMemory(client,chat,action,options,request){if(!uuid.test(chat.id)||!rev(chat.revision)||!uuid.test(request))fail();let note=null,k=null,content=null,pinned=null;
 if(action==="upsert"){if(!exact(options,["id","kind","content","pinned"])||!uuid.test(options.id)||!kind(options.kind)||!bytes(options.content,1000)||!options.content.trim()||typeof options.pinned!=="boolean")fail();({id:note,kind:k,content,pinned}=options);}
 else if(action==="delete"){if(!exact(options,["id"])||!uuid.test(options.id))fail();note=options.id;}
 else if(!["enable","disable"].includes(action)||options!==null)fail();
 return receipt(await client.chatMemoryChange(chat.id,chat.revision,request,action,note,k,content,pinned),chat.revision);
}
