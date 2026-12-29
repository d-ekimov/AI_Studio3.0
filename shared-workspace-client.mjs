// Canonical workspace client. The only persisted browser record is an opaque
// mutation ID and expected revision; project/task text remains server-side.
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const rev=x=>Number.isSafeInteger(x)&&x>=0;
const date=x=>typeof x==="string"&&Number.isFinite(Date.parse(x));
const text=x=>typeof x==="string";
const exact=(x,keys)=>x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
function deadline(x){if(x===null)return true;if(typeof x!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(x))return false;const d=new Date(x+"T00:00:00Z");return Number.isFinite(d.getTime())&&d.toISOString().slice(0,10)===x;}
export function checkWorkspacePayload(raw){
 if(!exact(raw,['projects','tasks'])||!Array.isArray(raw.projects)||!Array.isArray(raw.tasks)||raw.projects.length>500||raw.tasks.length>10000||new TextEncoder().encode(JSON.stringify(raw)).length>900000)throw Error("workspace_response");
 const projects=new Set(),tasks=new Set();
 for(const p of raw.projects){if(!exact(p,['id','name','description','notes','instructions','archived','state','icon','color','createdAt','updatedAt'])||!ID.test(p.id)||projects.has(p.id)||!["name","description","notes","instructions","state","icon","color"].every(k=>text(p[k]))||!p.name.trim()||typeof p.archived!=="boolean"||!date(p.createdAt)||!date(p.updatedAt))throw Error("workspace_response");projects.add(p.id);}
 for(const t of raw.tasks){if(!exact(t,['id','projectId','title','description','tag','done','priority','deadline','createdAt','updatedAt'])||!ID.test(t.id)||tasks.has(t.id)||(t.projectId!==null&&(!ID.test(t.projectId)||!projects.has(t.projectId)))||!["title","description","tag"].every(k=>text(t[k]))||!t.title.trim()||typeof t.done!=="boolean"||!Number.isInteger(t.priority)||t.priority<0||t.priority>3||!deadline(t.deadline)||!date(t.createdAt)||!date(t.updatedAt))throw Error("workspace_response");tasks.add(t.id);}
 return structuredClone(raw);
}
export function createCanonicalWorkspaceClient(transport,{owner,storage=globalThis.localStorage,newId=()=>crypto.randomUUID()}={}){
 if(!ID.test(owner)||!storage)throw Error("workspace_scope");
 const key="ravdic.workspace.receipt.v2."+owner;
 let view=null,cap=null,busy=false;
 const pending=()=>{const raw=storage.getItem(key);if(!raw)return null;let p;try{p=JSON.parse(raw);}catch{throw Error("workspace_receipt");}if(!p||Object.keys(p).length!==2||!ID.test(p.mutation)||!rev(p.revision))throw Error("workspace_receipt");return p;};
 const store=p=>{const encoded=JSON.stringify(p);storage.setItem(key,encoded);if(storage.getItem(key)!==encoded)throw Error("workspace_receipt");};
 const clear=p=>{if(pending()?.mutation===p.mutation)storage.removeItem(key);};
 const accept=(r,states)=>{if(!r||!states.includes(r.state)||!rev(r.revision))throw Error("workspace_response");if(view&&r.revision<view.revision)throw Error("workspace_rollback");view={revision:r.revision,payload:checkWorkspacePayload(r.payload)};return getView();};
 const getView=()=>view?structuredClone(view):null;
 const snapshot=async()=>accept(await transport.workspaceRead(),["ready"]);
 async function verify(p){const r=await transport.workspaceReceipt(p.mutation);if(r?.mutationId!==p.mutation||!rev(r.revision))throw Error("workspace_receipt");if(r.state==="not_found")return false;if(r.state!=="replayed"||r.appliedRevision!==p.revision+1||r.revision<r.appliedRevision)throw Error("workspace_receipt");accept(r,["replayed"]);clear(p);return true;}
 async function load(){
  if(busy)return {state:"busy",view:getView(),pending:pending()!=null};
  busy=true;try{
   cap=await transport.workspaceCapability();if(cap?.version!==2||typeof cap.enabled!=="boolean"||typeof cap.sealed!=="boolean"||cap.enabled&&!cap.sealed)throw Error("workspace_capability");
   if(!cap.enabled){view=null;return {state:"not_enabled",view:null,pending:pending()!=null};}
   const p=pending();if(p){if(await verify(p))return {state:"ready",view:getView(),pending:false};}
   await snapshot();return {state:"ready",view:getView(),pending:pending()!=null};
  }finally{busy=false;}
 }
 async function mutate(expectedRevision,operation){
  if(busy||cap?.enabled!==true||!view||pending()!=null)return {state:"unavailable",view:getView(),pending:pending()!=null};
  if(!rev(expectedRevision)||expectedRevision!==view.revision)return {state:"conflict",view:getView(),pending:false};
  const op=structuredClone(operation);if(!op||!["project_create","project_patch","project_delete","task_create","task_patch","task_delete","task_reorder","project_reorder"].includes(op.action))throw Error("workspace_operation");
  if(op.action.endsWith("_delete")&&op.confirmed!==true)throw Error("consent_required");
  const p={mutation:newId(),revision:expectedRevision};if(!ID.test(p.mutation))throw Error("workspace_receipt");
  busy=true;try{
   if(pending())return {state:"unavailable",view:getView(),pending:true};
   store(p);
   try{
    const r=await transport.workspaceApply(p.revision,p.mutation,op);
    if(["saved","replayed"].includes(r?.state)){
     if(r.mutationId!==p.mutation||r.appliedRevision!==p.revision+1||!rev(r.revision)||r.revision<r.appliedRevision)throw Error("workspace_receipt");
     accept(r,["saved","replayed"]);clear(p);return {state:r.state,view:getView(),pending:false};
    }
    if(!["conflict","request_conflict","reference_conflict","not_found","gone","invalid","capacity","consent_required","project_files_pending"].includes(r?.state))throw Error("workspace_response");
    clear(p);try{await snapshot();}catch{}return {state:r.state,view:getView(),pending:false};
   }catch(error){
    if(error?.code==="account_changed"||error?.code==="denied")throw error;
    try{if(await verify(p))return {state:"replayed",view:getView(),pending:false};}catch(e){if(e?.code==="account_changed"||e?.code==="denied")throw e;}
    return {state:"receipt_unconfirmed",view:getView(),pending:true};
   }
  }finally{busy=false;}
 }
 async function releasePending(confirmed){
  if(!confirmed||busy||cap?.enabled!==true)throw Error("consent_required");
  busy=true;try{const p=pending();if(p){if(await verify(p))return {state:"replayed",view:getView(),pending:false};await snapshot();clear(p);}return {state:"ready",view:getView(),pending:false};}finally{busy=false;}
 }
 return Object.freeze({load,mutate,releasePending,getView,hasPending:()=>pending()!=null});
}
