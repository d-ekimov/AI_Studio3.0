// Project file metadata and bytes stay server-owned. No local persistence or automatic re-dispatch.
const ID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const mimeMap={png:"image/png",jpg:"image/jpeg",jpeg:"image/jpeg",webp:"image/webp",gif:"image/gif",txt:"text/plain",csv:"text/csv",pdf:"application/pdf",docx:"application/vnd.openxmlformats-officedocument.wordprocessingml.document",xlsx:"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",pptx:"application/vnd.openxmlformats-officedocument.presentationml.presentation"};
const validRev=r=>Number.isSafeInteger(r)&&r>=0;
const exact=(x,fields)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===fields.length&&fields.every(k=>Object.hasOwn(x,k));
const descriptor=(name,mime,bytes)=>typeof name==="string"&&name.trim()&&name.length<=255&&!/[\x00-\x1f\x7f/\\]/.test(name)&&mimeMap[name.split(".").pop().toLowerCase()]===mime&&Number.isSafeInteger(bytes)&&bytes>=1&&bytes<=10485760;
export function projectFileDescriptor(file){const name=file?.name,mime=file?.type||mimeMap[name?.split(".").pop()?.toLowerCase()],bytes=file?.size;if(!descriptor(name,mime,bytes)||!(file instanceof Blob))throw Error("unsupported_file");return {name,mime,bytes};}
export function checkProjectFileView(raw,project){
 if(!exact(raw,["state","projectId","revision","files","pending"])||raw.state!=="ready"||raw.projectId!==project||!validRev(raw.revision)||!Array.isArray(raw.files)||!Array.isArray(raw.pending)||raw.files.length+raw.pending.length>100)throw Error("file_response");
 const seen=new Set();for(const f of [...raw.files,...raw.pending]){if(!ID.test(f.id)||seen.has(f.id)||!descriptor(f.name,f.mime,f.bytes))throw Error("file_response");seen.add(f.id);}
 for(const f of raw.files)if(!exact(f,["id","name","mime","bytes","createdAt"])||typeof f.createdAt!=="string"||!Number.isFinite(Date.parse(f.createdAt)))throw Error("file_response");
 for(const f of raw.pending)if(!exact(f,["id","name","mime","bytes","state","canCommit"])||!["prepared","claimed","verified","deleting"].includes(f.state)||typeof f.canCommit!=="boolean"||f.canCommit&&f.state!=="verified")throw Error("file_response");
 return structuredClone(raw);
}
export function createCanonicalProjectFilesClient(transport,{owner,project,newId=()=>crypto.randomUUID()}={}){
 if(!ID.test(owner)||!ID.test(project))throw Error("file_scope");let view=null,busy=false,enabled=false;
 const current=()=>view&&structuredClone(view);
 const make=()=>{const id=newId();if(!ID.test(id))throw Error("id");return id;};
 const refresh=async()=>{const c=await transport.fileCapability();if(!exact(c,["version","enabled","maxFileBytes"])||c.version!==1||typeof c.enabled!=="boolean"||c.maxFileBytes!==10485760)throw Error("file_capability");enabled=c.enabled;if(!enabled){view=null;return {state:"not_enabled"};}const n=checkProjectFileView(await transport.fileRead(project),project);if(view&&n.revision<view.revision)throw Error("workspace_rollback");view=n;return {state:"ready",view:current()};};
 const run=async fn=>{if(busy||!enabled||!view)return {state:"unavailable",view:current()};busy=true;try{return await fn();}catch(e){if(e?.code==="account_changed"||e?.code==="denied"){view=null;enabled=false;throw e;}try{await refresh();}catch{}return {state:"receipt_unconfirmed",view:current()};}finally{busy=false;}};
 async function load(){if(busy)return {state:"busy",view:current()};busy=true;try{return await refresh();}finally{busy=false;}}
 async function commit(f,confirmed){if(!confirmed)return {state:"consent_required",view:current()};const old=view.pending.find(x=>x.id===f&&x.state==="verified"&&x.canCommit);if(!old)return {state:"unavailable",view:current()};const r=await transport.fileCommit(project,f,view.revision,make(),true);await refresh();return {state:r.state,view:current()};}
 async function upload(file,confirmed){if(!confirmed)return {state:"consent_required",view:current()};const desc=projectFileDescriptor(file);return run(async()=>{const f=make(),request=make(),operation=make(),before=view.revision;const prepared=await transport.filePrepare(project,f,request,before,desc,true);if(prepared.state!=="prepared"||prepared.fileId!==f){await refresh();return {state:prepared.state,view:current()};}
   const r=await transport.fileEdge("upload",project,f,{operation,blob:file,mime:desc.mime});await refresh();if(r.state!=="verified"||r.fileId!==f)return {state:r.state,view:current()};if(view.revision!==before)return {state:"conflict",view:current()};return commit(f,true);});}
 async function attach(f,confirmed){return run(()=>commit(f,confirmed));}
 async function cleanup(f,confirmed){if(!confirmed)return {state:"consent_required",view:current()};const r=await transport.fileEdge("cleanup",project,f,{operation:f});await refresh();return {state:r.state,view:current()};}
 async function remove(f,confirmed){if(!confirmed)return {state:"consent_required",view:current()};return run(async()=>{const item=[...view.files,...view.pending].find(x=>x.id===f);if(!item)return {state:"not_found",view:current()};if(item.state==="deleting")return cleanup(f,true);if(item.state==="claimed")return {state:"cleanup_pending",view:current()};const r=await transport.fileDelete(project,f,view.revision,make(),true);await refresh();if(!["deleting","replayed"].includes(r.state)||!view.pending.some(x=>x.id===f&&x.state==="deleting"))return {state:r.state,view:current()};return cleanup(f,true);});}
 async function read(f){return run(async()=>{const item=view.files.find(x=>x.id===f);if(!item)return {state:"not_found"};const r=await transport.fileEdge("download",project,f);if(r.state!=="ready"||!(r.blob instanceof Blob)||r.blob.size!==item.bytes||r.blob.type!==item.mime)return {state:"verification_pending",view:current()};return {state:"ready",blob:r.blob,item:structuredClone(item),view:current()};});}
 return Object.freeze({load,upload,attach,remove,read,current});
}
