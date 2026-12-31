import {validateWebTextCatalog} from './web-text-catalog-preview.mjs';
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const isId=x=>typeof x==='string'&&UUID.test(x);
const allowed=new Set(['catalog','multi-capabilities','multi-list','multi-restore','multi-create','multi-status','multi-advance','multi-stop','multi-resume','multi-skip','multi-retry','multi-reconcile','multi-rename','multi-pin','multi-delete']);
const roundActions=new Set(['multi-create','multi-status','multi-advance','multi-stop','multi-resume','multi-skip','multi-retry','multi-reconcile']);
const statuses=new Set(['ready','claimed','completed','stopped','settlement_unknown']);
const fail=()=>{throw Error('Сервер не подтвердил операцию Мульти-ИИ. Обнови состояние; запрос не повторяется автоматически.');};
const same=(a,b)=>a.length===b.length&&a.every((x,i)=>x===b[i]);
const branchKey=(chat,branch)=>chat+':'+branch;
export function createNativeMulti041Transport(client,{enabled=false,getOwner,onInvalidate=()=>{}}={}){
 let epoch=0,bound=null,catalog=[],caps=null,permit=null,closed=false;
 const branches=new Map(),scopes=new Map(),latest=new Map();
 function invalidate(){epoch++;bound=null;catalog=[];caps=null;permit=null;branches.clear();scopes.clear();latest.clear();onInvalidate();}
 async function readBinding(){
  if(!enabled||closed||typeof getOwner!=='function')fail();
  const owner=getOwner(),u=await client.auth.getUser(),s=await client.auth.getSession(),m=await client.auth.mfa.getAuthenticatorAssuranceLevel();
  const session=s?.data?.session,token=session?.access_token;
  if(u?.error||s?.error||m?.error||!isId(owner)||u?.data?.user?.id!==owner||session?.user?.id!==owner||typeof token!=='string'||!token||!['aal1','aal2'].includes(m?.data?.currentLevel)||m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2')fail();
  return {owner,token,epoch};
 }
 async function current(request){
  const n=await readBinding();
  if(n.owner!==request.owner||n.token!==request.token||n.epoch!==request.epoch||getOwner()!==request.owner){invalidate();fail();}
 }
 function participants(value,{available=false}={}){
  if(!Array.isArray(value)||value.length<2||value.length>15)fail();
  const ids=value.map(p=>p?.modelId);
  if(new Set(ids).size!==ids.length||ids.some(id=>!catalog.some(m=>m.id===id&&(!available||m.available))))fail();
  return ids;
 }
 function validateRound(r,roundId){
  const scope=scopes.get(roundId);
  if(!scope||r?.id!==roundId||r.chatId!==scope.chat||r.branchId!==scope.branch||!statuses.has(r.status)||typeof r.prompt!=='string'||r.prompt.length>12000||!Number.isSafeInteger(r.currentIndex))fail();
  const ids=participants(r.participants);
  if(!same(ids,scope.ids)||r.currentIndex<0||r.currentIndex>ids.length||!Array.isArray(r.replies)||r.replies.length>ids.length)fail();
  let last=-1;for(const [i,p] of r.replies.entries()){
   const index=p?.index??i;
   if(!Number.isInteger(index)||index<=last||index>=r.currentIndex||p.modelId!==ids[index]||typeof p.text!=='string'||!p.text.trim()||p.text.length>100000)fail();last=index;
  }
  if(r.steps!==undefined&&(!Array.isArray(r.steps)||r.steps.length!==ids.length||r.steps.some((s,i)=>s.index!==i||s.modelId!==ids[i])))fail();
  if(r.attachments!==undefined&&(!Array.isArray(r.attachments)||r.attachments.length))fail();
  const old=latest.get(roundId);if(old&&r.currentIndex<old.currentIndex)fail();
  latest.set(roundId,{currentIndex:r.currentIndex,status:r.status});return r;
 }
 function knownChat(chat){return [...branches.values()].some(x=>x.chat===chat);}
 async function post(body){
  if(!enabled||closed||!body||!allowed.has(body.action))fail();
  const action=body.action,mark=epoch,n=await readBinding();
  if(n.epoch!==mark)fail();
  if(bound===null)bound=n;else if(n.owner!==bound.owner||n.token!==bound.token||n.epoch!==bound.epoch){invalidate();fail();}
  if(action!=='multi-capabilities'&&!caps)fail();
  if(action!=='multi-capabilities'&&action!=='catalog'&&!catalog.length)fail();
  if(action==='multi-create'){
   if(![body.chatId,body.branchId,body.roundId].every(isId)||body.clientControlsVersion!==1||body.discussionMode!=='sequential'||typeof body.prompt!=='string'||!body.prompt.trim()||body.prompt.length>12000||scopes.has(body.roundId))fail();
   if(body.attachmentBatch||body.researchMode||body.project)fail();
   const ids=participants(body.participants,{available:true});
   const known=knownChat(body.chatId);if(known&&!branches.has(branchKey(body.chatId,body.branchId)))fail();
   scopes.set(body.roundId,{chat:body.chatId,branch:body.branchId,ids});
  }else if(roundActions.has(action)){
   if(!isId(body.roundId)||!scopes.has(body.roundId))fail();
   if(action==='multi-advance'){
    const state=latest.get(body.roundId);
    if(!permit||permit.epoch!==epoch||permit.id!==body.roundId||permit.remaining<=0||state?.status!=='ready'||state.currentIndex!==body.expectedIndex)fail();
    permit.remaining--;
   }
   if((action==='multi-retry'||action==='multi-reconcile')&&body.confirmed!==true)fail();
  }else if(action==='multi-restore'){
   if(!isId(body.chatId)||!isId(body.branchId)||!branches.has(branchKey(body.chatId,body.branchId)))fail();
  }else if(action==='multi-delete'){
   if(body.confirmed!==true||!Array.isArray(body.chatIds)||!body.chatIds.length||body.chatIds.length>100||new Set(body.chatIds).size!==body.chatIds.length||body.chatIds.some(id=>!isId(id)||!knownChat(id)))fail();
  }else if(action==='multi-rename'||action==='multi-pin'){
   if(!isId(body.chatId)||!knownChat(body.chatId))fail();
  }
  await current(n);
  const payload=action==='multi-capabilities'?{action}:body;
  const r=await client.functions.invoke('genapi',{body:payload,headers:{Authorization:'Bearer '+n.token}});
  await current(n);if(r?.error||r?.data?.error)fail();const data=r.data;
  if(action==='multi-capabilities'){
   if(data?.enabled!==true||data.mode!=='owner_direct'||data.controlsVersion!==1||data.maxParticipants!==15||!Array.isArray(data.historyModes)||!same(data.historyModes,[100,200,500])||data.richAttachments===true||data.richHistoryVersion===1||data.nativeCleanupVersion===1)fail();
   caps=data;
  }else if(action==='catalog'){
   const rows=validateWebTextCatalog(data);if(!rows)fail();catalog=rows;
  }else if(action==='multi-list'){
   if(!Array.isArray(data?.chats)||data.chats.length>20)fail();
   if(!body.cursor)branches.clear();
   for(const row of data.chats){
    if(!isId(row.chat_id)||!isId(row.branch_id)||typeof row.title!=='string'||row.title.length>120)fail();
    const ids=participants(row.participants),key=branchKey(row.chat_id,row.branch_id);if(branches.has(key))fail();
    const scope={chat:row.chat_id,branch:row.branch_id,ids};branches.set(key,scope);
    if(row.round_id!==null&&row.round_id!==undefined){if(!isId(row.round_id))fail();scopes.set(row.round_id,scope);}
   }
  }else if(roundActions.has(action)){
   validateRound(data,body.roundId);
  }else if(action==='multi-delete'){
   if(data?.ok!==true||data.deleted!==body.chatIds.length)fail();
  }
  return data;
 }
 function beginAdvance(round){
  const state=latest.get(round?.id);if(!enabled||closed||permit||!state||state.status!=='ready'||round.status!=='ready'||round.interrupted||state.currentIndex!==round.currentIndex)fail();
  permit={id:round.id,epoch,remaining:15};
 }
 function endAdvance(){permit=null;}
 let subscription=null;
 if(typeof client.auth.onAuthStateChange==='function')subscription=client.auth.onAuthStateChange((event,session)=>{if(event!=='INITIAL_SESSION'&&(!session||session.user?.id!==getOwner()||event==='TOKEN_REFRESHED'))invalidate();})?.data?.subscription;
 return Object.freeze({post,beginAdvance,endAdvance,models:()=>catalog,hasBranch:(chat,branch)=>branches.has(branchKey(chat,branch)),invalidate,close(){invalidate();closed=true;subscription?.unsubscribe();}});
}
