// Server-derived canonical project snapshots (full v3 or explicit selected v4).
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(v,keys)=>v&&typeof v==="object"&&!Array.isArray(v)&&Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
const fields=["description","notes","instructions"];
export function canonicalProjectSelection(s){
 if(!exact(s,["fields","taskIds","memoryIds"])||!Array.isArray(s.fields)||!Array.isArray(s.taskIds)||!Array.isArray(s.memoryIds)||s.fields.length>3||s.taskIds.length>100||s.memoryIds.length>50||s.fields.length+s.taskIds.length+s.memoryIds.length===0||new Set(s.fields).size!==s.fields.length||new Set(s.taskIds).size!==s.taskIds.length||new Set(s.memoryIds).size!==s.memoryIds.length||s.fields.some(k=>!fields.includes(k))||s.taskIds.some(id=>!ID.test(id))||s.memoryIds.some(id=>!ID.test(id)))throw Error("invalid_project_selection");
 return s;
}
export function sameProjectSelection(a,b){
 try{canonicalProjectSelection(a);canonicalProjectSelection(b);return ["fields","taskIds","memoryIds"].every(k=>JSON.stringify(a[k])===JSON.stringify(b[k]));}catch{return false;}
}
export function canonicalNativeProjectContext(s){
 const p=s?.project,selected=s?.version===4;if(![3,4].includes(s?.version)||!exact(s,selected?["version","workspaceRevision","project","selection","tasks","memories"]:["version","workspaceRevision","project","tasks"])||!Number.isSafeInteger(s.workspaceRevision)||s.workspaceRevision<0)throw Error("invalid_project_context");
 const selection=selected?canonicalProjectSelection(s.selection):null,chosen=selected?selection.fields:fields;
 if(!exact(p,["id","name","archived","state",...chosen])||!ID.test(p.id)||!["name","state",...chosen].every(k=>typeof p[k]==="string")||typeof p.archived!=="boolean"||!Array.isArray(s.tasks)||s.tasks.length>100||new TextEncoder().encode(JSON.stringify(s)).length>10500)throw Error("invalid_project_context");
 const seen=new Set();for(const t of s.tasks){if(!exact(t,["id","title","description","tag","done","priority","deadline"])||!ID.test(t.id)||seen.has(t.id)||!["title","description","tag"].every(k=>typeof t[k]==="string")||typeof t.done!=="boolean"||!Number.isInteger(t.priority)||t.priority<0||t.priority>3||t.deadline!==null&&!(typeof t.deadline==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(t.deadline)))throw Error("invalid_project_context");seen.add(t.id);}
 if(selected){if(JSON.stringify(s.tasks.map(t=>t.id))!==JSON.stringify(selection.taskIds)||!Array.isArray(s.memories)||s.memories.length>50||JSON.stringify(s.memories.map(m=>m.id))!==JSON.stringify(selection.memoryIds)||s.memories.some(m=>!exact(m,["id","title","content","pinned"])||!ID.test(m.id)||typeof m.title!=="string"||typeof m.content!=="string"||typeof m.pinned!=="boolean"))throw Error("invalid_project_context");}
 return s;
}
