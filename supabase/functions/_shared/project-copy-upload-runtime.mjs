// Exact bounded create-only upload/readback core from the existing isolated shared-upload worker.
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,hash=/^[0-9a-f]{64}$/;
const max=10*1024*1024;
const sha=async bytes=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)),x=>x.toString(16).padStart(2,"0")).join("");
function target(owner,item,d,kind){return ["chat","multi"].includes(kind)&&d&&uuid.test(d.chat)&&typeof d.path==="string"&&d.path.startsWith(owner+"/"+kind+"/"+d.chat+"/"+item+".")&&d.path.split("/").length===4&&d.path.split("/").at(-1)===item+"."+d.path.split(".").at(-1)&&/\.(png|jpe?g|webp|pdf|txt|csv|docx|xlsx|pptx)$/.test(d.path)&&typeof d.mime==="string"&&Number.isSafeInteger(d.size)&&d.size>0&&d.size<=max&&hash.test(d.sha256);}
export async function runSharedUpload({owner,session,aal,batch,item,bytes,store,storage,validateSignature,kind="chat"}){
 if(!["chat","multi"].includes(kind))return {state:"invalid"};
 if(!uuid.test(owner)||!uuid.test(session)||!uuid.test(batch)||!uuid.test(item)||!["aal1","aal2"].includes(aal))return {state:"invalid"};
 let d;try{d=await store.inspect(owner,session,aal,batch,item);}catch{return {state:"unavailable"};}
 if(d.state==="received")return {state:"received"};if(!["pending","claimed","unknown"].includes(d.state)||!target(owner,item,d,kind))return {state:"conflict"};
 let claim=d.claim;
 if(d.state==="pending"){
  if(!(bytes instanceof Uint8Array)||bytes.length!==d.size||await sha(bytes)!==d.sha256)return {state:"invalid_file"};
  try{validateSignature({name:d.name,size:d.size,ext:d.path.split(".").at(-1)},bytes);}catch{return {state:"invalid_file"};}
  let c;try{c=await store.claim(owner,session,aal,batch,item);}catch{return {state:"unknown"};}
  if(c.state!=="admitted"||!uuid.test(c.claim))return {state:"unknown"};claim=c.claim;
  if(!target(owner,item,c,kind)||c.path!==d.path||c.sha256!==d.sha256||c.size!==d.size||c.mime!==d.mime){try{await store.ack(owner,batch,item,claim,"not_sent");}catch{}return {state:"conflict"};}
  try{await storage.put(d.path,d.mime,bytes);}catch{} // no second upload, even if acknowledgement lost
 }
 if(!uuid.test(claim))return {state:"unknown"};
 try{
  const verified=await storage.read(d.path);
  if(verified instanceof Uint8Array&&verified.length===d.size&&await sha(verified)===d.sha256){const r=await store.ack(owner,batch,item,claim,"received",d.sha256);return {state:r.state==="received"?"received":"unknown"};}
 }catch{}
 try{await store.ack(owner,batch,item,claim,"unknown");}catch{}return {state:"unknown"};
}
