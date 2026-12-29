import {CHAT_NOTE_KINDS} from "./chat-settings-client.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
const int=(x,min,max)=>Number.isSafeInteger(x)&&x>=min&&x<=max;
const fail=()=>{throw Error("branch_unconfirmed");};
export async function listBranches(client,chat){const x=await client.chatBranchList(chat.id);
 if(exact(x,["state"])&&x.state==="disabled")return null;
 if(!exact(x,["state","revision","dispatchReady","branches"])||x.state!=="ok"||x.revision!==chat.revision||x.dispatchReady!==false||!Array.isArray(x.branches)||x.branches.length>100)fail();
 const map=new Map();for(const b of x.branches){if(!exact(b,["id","parentId","forkMessageId","prefixLength","messageCount","label","depth"])||!uuid.test(b.id)||map.has(b.id)||!int(b.prefixLength,0,10000)||!int(b.messageCount,b.prefixLength,10000)||!int(b.depth,0,16)||typeof b.label!=="string"||!b.label.trim()||new TextEncoder().encode(b.label).length>480)fail();map.set(b.id,Object.freeze({...b}));}
 if(map.size&&[...map.values()].filter(b=>b.parentId===null).length!==1)fail();
 for(const b of map.values()){if(b.parentId===null){if(b.depth!==0||b.prefixLength!==0||b.forkMessageId!==null)fail();}else{const p=map.get(b.parentId);if(!p||b.depth!==p.depth+1||b.prefixLength>p.messageCount||b.prefixLength===0&&b.forkMessageId!==null||b.prefixLength>0&&!uuid.test(b.forkMessageId))fail();}}
 return Object.freeze([...map.values()]);
}
export async function readBranchPage(client,chat,branch,after,limit=20){
 if(!int(after,0,branch.messageCount)||!int(limit,1,30))fail();const x=await client.chatBranchRead(chat.id,branch.id,chat.revision,after,limit);
 if(!exact(x,["state","revision","branchId","messages","next"])||x.state!=="ok"||x.revision!==chat.revision||x.branchId!==branch.id||!Array.isArray(x.messages)||x.messages.length!==Math.min(limit,branch.messageCount-after))fail();
 const seen=new Set();for(let i=0;i<x.messages.length;i++){const m=x.messages[i];if(!exact(m,["position","id","role","content","createdAt","attachments","researchJobId","citations"])||m.position!==after+i+1||!uuid.test(m.id)||seen.has(m.id)||!["user","assistant"].includes(m.role)||typeof m.content!=="string"||new TextEncoder().encode(m.content).length>400000||!Number.isFinite(Date.parse(m.createdAt))||!Array.isArray(m.attachments)||m.attachments.length>8||!Array.isArray(m.citations)||m.citations.length>100||(m.researchJobId!==null&&!uuid.test(m.researchJobId)))fail();seen.add(m.id);}
 const next=after+x.messages.length<branch.messageCount?after+x.messages.length:null;if(x.next!==next)fail();
 // No automatic URL fetch; return literal message text and reference counts only.
 return Object.freeze({messages:x.messages.map(m=>Object.freeze({id:m.id,position:m.position,role:m.role,content:m.content,attachmentCount:m.attachments.length,citationCount:m.citations.length})),next});
}

const kind=k=>Object.hasOwn(CHAT_NOTE_KINDS,k);
const bytes=(s,max)=>typeof s==="string"&&new TextEncoder().encode(s).length<=max;
export async function readBranchMemory(client,chat,branch){const x=await client.chatBranchMemoryRead(chat.id,branch.id);if(exact(x,["state"])&&x.state==="disabled")return null;
 if(!exact(x,["state","revision","branchId","configured","enabled","previousChatMemoryEnabled","contextReady","notes"])||x.state!=="ok"||x.revision!==chat.revision||x.branchId!==branch.id||["configured","enabled","previousChatMemoryEnabled","contextReady"].some(k=>typeof x[k]!=="boolean")||x.enabled&&!x.configured||!Array.isArray(x.notes)||x.notes.length>100)fail();
 const seen=new Set();for(const n of x.notes){if(!exact(n,["id","kind","content","pinned","createdAt","updatedAt"])||!uuid.test(n.id)||seen.has(n.id)||!kind(n.kind)||!bytes(n.content,1000)||!n.content.trim()||typeof n.pinned!=="boolean"||!Number.isFinite(Date.parse(n.createdAt))||!Number.isFinite(Date.parse(n.updatedAt)))fail();seen.add(n.id);}
 return Object.freeze({...x,notes:Object.freeze(x.notes.map(n=>Object.freeze({...n})))});
}
export async function saveBranchMemory(client,chat,branch,action,options,request){if(!uuid.test(chat.id)||!uuid.test(branch.id)||!int(chat.revision,1,Number.MAX_SAFE_INTEGER)||!uuid.test(request))fail();let note=null,k=null,content=null,pinned=null;
 if(action==="upsert"){if(!exact(options,["id","kind","content","pinned"])||!uuid.test(options.id)||!kind(options.kind)||!bytes(options.content,1000)||!options.content.trim()||typeof options.pinned!=="boolean")fail();({id:note,kind:k,content,pinned}=options);}
 else if(action==="delete"){if(!exact(options,["id"])||!uuid.test(options.id))fail();note=options.id;}
 else if(!["enable","disable"].includes(action)||options!==null)fail();
 const r=await client.chatBranchMemoryChange(chat.id,branch.id,chat.revision,request,action,note,k,content,pinned);
 if(exact(r,["state","revision"])&&["saved","replayed"].includes(r.state)&&r.revision===chat.revision+1)return r.state;
 if(exact(r,["state","revision"])&&["conflict","turn_pending","request_conflict","lineage_unverified","capacity"].includes(r.state)&&int(r.revision,1,Number.MAX_SAFE_INTEGER))return r.state;
 if(exact(r,["state"])&&["disabled","invalid","not_found"].includes(r.state))return r.state;fail();
}

export async function branchCapability(client,chat){const x=await client.chatBranchCapability(chat.id);if(exact(x,["state"])&&x.state==="disabled")return null;
 if(!exact(x,["state","revision","registered","createReady","dispatchReady","memoryReady"])||x.state!=="ok"||x.revision!==chat.revision||["registered","createReady","dispatchReady","memoryReady"].some(k=>typeof x[k]!=="boolean")||x.createReady!==x.dispatchReady)fail();return Object.freeze({...x});
}
const readyState=new Set(["prepared","claimed","unknown","reconcile","settled","cancelled"]);
export async function branchPending(client,chat,branch){const x=await client.chatBranchPending(chat.id,branch.id);if(exact(x,["state"])&&["disabled","not_found","integrity_conflict"].includes(x.state))return x;
 if(exact(x,["state","revision"])&&x.state==="other_branch_pending"&&x.revision===chat.revision)return x;
 if(!exact(x,["state","branchId","requestId","revision","model","responseLength"])||!readyState.has(x.state)||x.branchId!==branch.id||!uuid.test(x.requestId)||x.revision!==chat.revision||typeof x.model!=="string"||!["short","medium","long"].includes(x.responseLength))fail();return Object.freeze({...x});
}
const labelOk=s=>bytes(s,480)&&s.trim()&&[...s.trim()].length<=120;
const modelOk=s=>typeof s==="string"&&s.trim()&&s.length<=120;
const newIds=values=>values.every(v=>uuid.test(v))&&new Set(values).size===values.length;
export async function createBranch(client,chat,{parent=null,anchor=null,label,branch,request}){if(!newIds([branch,request])||parent!==null&&!uuid.test(parent)||anchor!==null&&!uuid.test(anchor)||parent===null&&anchor!==null||!labelOk(label))fail();
 const x=await client.chatBranchCreate(chat.id,chat.revision,branch,request,parent,anchor,label);
 if(exact(x,["state","revision"])&&["saved","replayed"].includes(x.state)&&x.revision===chat.revision+1)return x.state;
 if(x?.state==="conflict"||x?.state==="lineage_unverified"||x?.state==="turn_pending"||x?.state==="disabled")return x.state;fail();
}
export async function prepareBranchText(client,chat,branch,{request,message,model,text,length="long"}){if(!newIds([request,message])||!modelOk(model)||!bytes(text,12000)||!text.trim()||!["short","medium","long"].includes(length))fail();
 const r=await client.chatBranchPrepare(chat.id,branch.id,request,message,chat.revision,model,text,length);
 if(r?.state==="prepared"&&r.request===request&&r.revision===chat.revision+1)return {state:"prepared",requestId:request,branchId:branch.id};
 if(["disabled","conflict","turn_pending","unsupported_context","invalid","lineage_unverified","request_conflict"].includes(r?.state))return {state:r.state};fail();
}
export async function prepareBranchVariant(client,chat,sourceBranch,sourceMessage,{branch,createRequest,request,message,label,model,length="long",memory="off"}){if(!newIds([branch,createRequest,request,message])||!uuid.test(sourceMessage)||!uuid.test(sourceBranch.id)||!labelOk(label)||!modelOk(model)||!["short","medium","long"].includes(length)||!["off","branch_only"].includes(memory))fail();
 const r=await client.chatBranchVariant(chat.id,chat.revision,sourceBranch.id,sourceMessage,branch,createRequest,request,message,label,model,length,memory);
 if(r?.state==="prepared"&&r.branchId===branch&&r.requestId===request&&r.revision===chat.revision+2)return {state:"prepared",requestId:request,branchId:branch};
 if(["disabled","conflict","variant_not_prepared","unsupported_context","invalid","lineage_unverified","request_conflict"].includes(r?.state))return {state:r.state};fail();
}
export async function dispatchBranch(client,chat,branchId,requestId){if(!uuid.test(branchId)||!uuid.test(requestId))fail();const r=await client.chatBranchDispatch(chat.id,branchId,requestId);
 if(exact(r,["state","branchId","requestId","revision"])&&readyState.has(r.state)&&r.branchId===branchId&&r.requestId===requestId&&int(r.revision,1,Number.MAX_SAFE_INTEGER))return r.state;
 if(exact(r,["state","revision"])&&["settled","cancelled"].includes(r.state)&&int(r.revision,1,Number.MAX_SAFE_INTEGER))return r.state;
 if(exact(r,["state"])&&["disabled","not_found","context_conflict","insufficient_balance","reserve_unconfirmed","reserve_unverified","receipt_unconfirmed","model_unavailable","cancelled"].includes(r.state))return r.state;fail();
}
export async function cancelBranch(client,chat,branch,pending){if(pending.state!=="prepared"||pending.branchId!==branch.id||!uuid.test(pending.requestId)||pending.revision!==chat.revision)fail();const r=await client.chatBranchCancel(chat.id,branch.id,pending.requestId,pending.revision);
 if(r?.state==="cancelled"&&r.revision===chat.revision+1)return "cancelled";if(["conflict","not_found","prepared","claimed","unknown"].includes(r?.state))return r.state;fail();
}
