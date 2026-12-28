// Candidate worker: no default network, storage or client auth adapter. No real data or deployment.
const OWNER=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TASK=/^[0-9a-f]{32}$/,SHA=/^[0-9a-f]{64}$/;
const HOSTS=new Set(['api.gen-api.ru','gen-api.storage.yandexcloud.net']);
const MIME=Object.freeze({image:Object.freeze({'image/png':'png','image/jpeg':'jpg','image/webp':'webp'}),video:Object.freeze({'video/mp4':'mp4'}),audio:Object.freeze({'audio/mpeg':'mp3'})});
const LIMIT=Object.freeze({image:10485760,video:67108864,audio:20971520});
const fail=state=>({state});
const validScope=(owner,task,index)=>typeof owner==='string'&&OWNER.test(owner)&&typeof task==='string'&&TASK.test(task)&&Number.isInteger(index)&&index>=0&&index<=7;
const digest=async b=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',b))).map(x=>x.toString(16).padStart(2,'0')).join('');
const exact=(x,keys)=>x!==null&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));
function providerUrl(s){if(typeof s!=='string'||s.length>8192||/[\x00-\x20\\]/.test(s))throw Error('source_url');const u=new URL(s);if(u.protocol!=='https:'||!HOSTS.has(u.hostname)||u.username||u.password||u.port||u.hash||u.pathname==='/'||/%2f|%5c/i.test(u.pathname))throw Error('source_url');return u;}
function keyFor(owner,task,index,kind,sha,mime){if(!validScope(owner,task,index)||!SHA.test(sha)||!Object.hasOwn(MIME,kind)||!Object.hasOwn(MIME[kind],mime))throw Error('object_key');return owner+'/'+task+'/'+index+'/'+sha+'.'+MIME[kind][mime];}
function signature(kind,mime,b){
 if(!(b instanceof Uint8Array)||b.length<12||b.length>LIMIT[kind])return false;
 if(kind==='image'&&mime==='image/png')return [137,80,78,71,13,10,26,10].every((v,i)=>b[i]===v);
 if(kind==='image'&&mime==='image/jpeg')return b[0]===255&&b[1]===216&&b[2]===255;
 if(kind==='image'&&mime==='image/webp')return String.fromCharCode(...b.slice(0,4))==='RIFF'&&String.fromCharCode(...b.slice(8,12))==='WEBP';
 if(kind==='video'&&mime==='video/mp4')return String.fromCharCode(...b.slice(4,8))==='ftyp';
 if(kind==='audio'&&mime==='audio/mpeg')return String.fromCharCode(...b.slice(0,3))==='ID3'||(b[0]===255&&(b[1]&224)===224);
 return false;
}
async function collect(response,kind){
 if(!Object.hasOwn(LIMIT,kind)||response.status!==200||!response.body)throw Error('source_response');
 const mime=(response.headers.get('content-type')||'').split(';')[0].trim().toLowerCase();
 if(!Object.hasOwn(MIME[kind],mime))throw Error('asset_type');
 const size=response.headers.get('content-length');
 if(size!==null&&(!/^\d{1,10}$/.test(size)||Number(size)>LIMIT[kind]||Number(size)<12))throw Error('asset_size');
 const reader=response.body.getReader(),chunks=[];let count=0;
 try{while(true){const {done,value}=await reader.read();if(done)break;count+=value.length;if(count>LIMIT[kind])throw Error('asset_size');chunks.push(value);}}catch(e){await reader.cancel().catch(()=>{});throw e;}finally{reader.releaseLock();}
 const bytes=new Uint8Array(count);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length;}
 if(size!==null&&Number(size)!==count)throw Error('asset_size');
 if(!signature(kind,mime,bytes))throw Error('asset_signature');return {bytes,mime,sha:await digest(bytes)};
}
async function fetchSource(fetcher,url,kind){
 let u=providerUrl(url),r=await fetcher(u.href,{method:'GET',redirect:'manual',headers:{Accept:Object.keys(MIME[kind]).join(', ')},signal:AbortSignal.timeout(30000)});
 if([301,302,303,307,308].includes(r.status)){
  const location=r.headers.get('location');await r.body?.cancel().catch(()=>{});
  if(typeof location!=='string'||location.length>8192||/[\x00-\x20\\]/.test(location))throw Error('source_redirect');
  u=providerUrl(new URL(location,u).href);r=await fetcher(u.href,{method:'GET',redirect:'error',headers:{Accept:Object.keys(MIME[kind]).join(', ')},signal:AbortSignal.timeout(30000)});
 }
 return collect(r,kind);
}
export function createPrivateGalleryPreview({enabled=false,authorize,store,privateStorage,fetcher}={}){
 function available(){return enabled===true&&typeof authorize==='function'&&store&&privateStorage;}
 async function permitted(owner){try{return available()&&await authorize(owner)===true;}catch{return false;}}
 async function materialize({owner,task,index,claimId}={}){
  if(!available()||typeof fetcher!=='function')return fail('not_enabled');if(!validScope(owner,task,index)||!OWNER.test(claimId||''))return fail('invalid');
  if(!(await permitted(owner)))return fail('denied');let claim;let uploadAttempted=false;
  try{
   claim=await store.beginImport({owner,task,index,claimId});
   if(!claim?.claimed)return fail('not_claimed');
   if(claim.claimId!==claimId||claim.state!=='fetching'||!Object.hasOwn(MIME,claim.kind)||typeof claim.sourceUrl!=='string'||!SHA.test(claim.sourceHash||'')||await digest(new TextEncoder().encode(claim.sourceUrl))!==claim.sourceHash)throw Error('claim');
   const asset=await fetchSource(fetcher,claim.sourceUrl,claim.kind);
   if(!(await permitted(owner))){await store.failImport({owner,task,index,claimId,noObjectVerified:true});return fail('denied');}
   const key=keyFor(owner,task,index,claim.kind,asset.sha,asset.mime);
   uploadAttempted=true;
   const proof=await privateStorage.putIfAbsent({key,bytes:asset.bytes,mime:asset.mime,sha:asset.sha,private:true});
   if(!exact(proof,['key','sha','bytes','mime','private'])||proof.key!==key||proof.sha!==asset.sha||proof.bytes!==asset.bytes.length||proof.mime!==asset.mime||proof.private!==true)throw Error('storage_proof');
   const state=await store.completeImport({owner,task,index,claimId,sourceHash:claim.sourceHash,key,sha:asset.sha,bytes:asset.bytes.length,mime:asset.mime});
   return ['ready','identical_ready','cleanup_required','review_required'].includes(state)?fail(state):fail('review_required');
  }catch{
   if(claim?.claimed){try{await store.failImport({owner,task,index,claimId,noObjectVerified:!uploadAttempted});}catch{}}
   return fail(uploadAttempted?'review_required':'unavailable');
  }
 }
 async function readPrivate({owner,task,index}={}){
  if(!available())return fail('not_enabled');if(!validScope(owner,task,index))return fail('invalid');if(!(await permitted(owner)))return fail('denied');
  try{
   const row=await store.privateReadKey({owner,task,index});if(!row)return fail('not_found');
   if(!exact(row,['objectKey','sha','bytes','mime','kind'])||row.objectKey!==keyFor(owner,task,index,row.kind,row.sha,row.mime)||!Number.isSafeInteger(row.bytes)||row.bytes<12||row.bytes>LIMIT[row.kind])return fail('unavailable');
   const body=await privateStorage.read({key:row.objectKey,maxBytes:LIMIT[row.kind]});
   if(!(await permitted(owner)))return fail('denied');
   if(!body||body.mime!==row.mime||!(body.bytes instanceof Uint8Array)||body.bytes.length!==row.bytes||!signature(row.kind,row.mime,body.bytes)||await digest(body.bytes)!==row.sha)return fail('unavailable');
   const again=await store.privateReadKey({owner,task,index});if(!again||again.objectKey!==row.objectKey||again.sha!==row.sha||!(await permitted(owner)))return fail('denied');
   return {state:'ok',bytes:body.bytes.slice(),mime:row.mime,headers:{'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}};
  }catch{return fail('unavailable');}
 }
 async function remove({owner,task,index,confirmed=false}={}){
  if(!available())return fail('not_enabled');if(!validScope(owner,task,index)||confirmed!==true)return fail('consent_required');if(!(await permitted(owner)))return fail('denied');
  try{
   const state=await store.beginDelete({owner,task,index,confirmed:true});if(state?.state==='deleted')return fail('deleted');if(state?.state!=='deleting')return fail('unavailable');if(state.pendingImport!==false)return fail('pending_import');
   const key=state.objectKey;
   if(key!==null){
    const prefix=owner+'/'+task+'/'+index+'/';
    if(typeof key!=='string'||!key.startsWith(prefix)||!/^([0-9a-f]{64})\.(png|jpg|webp|mp4|mp3)$/.test(key.slice(prefix.length)))return fail('unavailable');
    const proof=await privateStorage.removeAndConfirmAbsent({key});
    if(!exact(proof,['key','absent'])||proof.key!==key||proof.absent!==true)return fail('deleting');
   }
   if(!(await permitted(owner)))return fail('deleting');
   const done=await store.completeDelete({owner,task,index,key,confirmedAbsent:true});
   return done===true||done===false?fail('deleted'):fail('deleting');
  }catch{return fail('deleting');}
 }
 return Object.freeze({materialize,readPrivate,remove});
}
