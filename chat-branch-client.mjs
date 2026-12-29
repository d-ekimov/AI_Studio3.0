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
