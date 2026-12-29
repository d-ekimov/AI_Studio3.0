// Structured project snapshot is accepted only from verified server round/history.
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(v,keys)=>v&&typeof v==="object"&&!Array.isArray(v)&&Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
export function canonicalNativeProjectContext(s){
 const p=s?.project;
 if(!exact(s,["version","workspaceRevision","project","tasks"])||s.version!==3||!Number.isSafeInteger(s.workspaceRevision)||s.workspaceRevision<0||!exact(p,["id","name","description","notes","instructions","archived","state"])||!ID.test(p.id)||!["name","description","notes","instructions","state"].every(k=>typeof p[k]==="string")||typeof p.archived!=="boolean"||!Array.isArray(s.tasks)||s.tasks.length>100||new TextEncoder().encode(JSON.stringify(s)).length>10500)throw Error("invalid_project_context");
 const seen=new Set();
 for(const t of s.tasks){if(!exact(t,["id","title","description","tag","done","priority","deadline"])||!ID.test(t.id)||seen.has(t.id)||!["title","description","tag"].every(k=>typeof t[k]==="string")||typeof t.done!=="boolean"||!Number.isInteger(t.priority)||t.priority<0||t.priority>3||t.deadline!==null&&!(typeof t.deadline==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(t.deadline)))throw Error("invalid_project_context");seen.add(t.id);}
 return s;
}
