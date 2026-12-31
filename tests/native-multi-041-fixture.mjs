// Disposable in-memory server fixture; no real user, storage, provider or payment.
export function createNativeMulti041Fixture(catalog,{newId=()=>crypto.randomUUID()}={}){
 const chats=new Map(),rounds=new Map(),calls=[],advances=[];
 let enabled=true,failDelete=false,lostAdvance=false,lostCreate=false,wrongReply=false,unknownAdvance=false,stopListFault=null,listFault=null;
 const clone=x=>structuredClone(x);
 const need=(x,msg='fixture invalid')=>{if(!x)throw Error(msg);};
 function publicRound(r){return clone({id:r.id,chatId:r.chatId,branchId:r.branchId,participants:r.participants,prompt:r.prompt,status:r.status,replies:r.replies,steps:r.steps,currentIndex:r.currentIndex,stopRequested:false,canResume:r.status==='stopped',canRetry:false,canSkip:false,canReconcile:r.status==='settlement_unknown'});}
 function message(chat,round,role,content,participant_id=null,speaker='Ты'){
  chat.messages.push({id:newId(),sequence_no:chat.messages.length,role,participant_id,content,round_id:round.id,speaker,avatar:'model',created_at:'2026-12-30T00:00:00Z'});
 }
 async function post(body){
  calls.push(clone(body));
  switch(body.action){
   case 'multi-capabilities':return {enabled,mode:enabled?'owner_direct':'disabled',historyModes:[100,200,500],maxParticipants:15,controlsVersion:enabled?1:0};
   case 'catalog':return clone(catalog);
   case 'multi-list':{
    const fault=listFault;listFault=null;if(fault==='fail')throw Error('fixture list unavailable');
    return {chats:[...chats.values()].map(c=>{const r=rounds.get(c.latest);return {chat_id:c.id,branch_id:c.branch,title:c.title,participants:r.participants,round_id:r.id,round_status:fault==='unresolved'&&r.status==='stopped'?'ready':r.status,pinned:false,updated_at:'2026-12-30T00:00:00Z'};}),nextCursor:null};}
   case 'multi-restore':{
    const c=chats.get(body.chatId);need(c&&c.branch===body.branchId);
    const rows=c.messages.filter(x=>body.before==null||x.sequence_no<body.before).slice().reverse();return {messages:clone(rows.slice(0,20)),nextBefore:rows.length>20?rows[19].sequence_no:null};
   }
   case 'multi-create':{
    need(body.clientControlsVersion===1&&body.discussionMode==='sequential'&&body.historyMode==='standard'&&body.sharePreviousRounds===true);
    need(body.participants.length>=2&&body.participants.length<=15&&new Set(body.participants.map(p=>p.modelId)).size===body.participants.length&&body.participants.every(p=>catalog.models.some(m=>m.id===p.modelId&&m.available)));
    need(!rounds.has(body.roundId));
    let c=chats.get(body.chatId);
    if(!c){c={id:body.chatId,branch:body.branchId,title:body.prompt.slice(0,120),messages:[]};chats.set(c.id,c);}need(c.branch===body.branchId);
    if(c.latest)need(!['ready','claimed','settlement_unknown'].includes(rounds.get(c.latest).status));
    const r={id:body.roundId,chatId:c.id,branchId:c.branch,prompt:body.prompt,participants:clone(body.participants),status:'ready',currentIndex:0,replies:[],steps:body.participants.map((p,index)=>({index,modelId:p.modelId,status:'waiting'}))};
    c.latest=r.id;rounds.set(r.id,r);message(c,r,'user',r.prompt);
    if(lostCreate){lostCreate=false;throw Error('fixture create ack lost');}return publicRound(r);
   }
   case 'multi-status':{const r=rounds.get(body.roundId);need(r);return publicRound(r);}
   case 'multi-advance':{
    const r=rounds.get(body.roundId);need(r&&r.status==='ready'&&body.expectedIndex===r.currentIndex);
    const index=r.currentIndex,p=r.participants[index],text='Синтетический ответ '+p.modelId;
    advances.push({roundId:r.id,index,modelId:p.modelId});if(unknownAdvance){unknownAdvance=false;r.status='settlement_unknown';r.steps[index].status='settlement_unknown';return publicRound(r);}r.replies.push({index,modelId:p.modelId,text});r.steps[index].status='completed';r.currentIndex++;
    message(chats.get(r.chatId),r,'assistant',text,p.modelId,p.name);if(r.currentIndex===r.participants.length)r.status='completed';
    if(lostAdvance){lostAdvance=false;throw Error('fixture advance ack lost');}const out=publicRound(r);if(wrongReply){wrongReply=false;out.replies.at(-1).modelId='not-the-model';}return out;
   }
   case 'multi-reconcile':{const r=rounds.get(body.roundId);need(r&&r.status==='settlement_unknown'&&body.confirmed===true&&body.decision==='skip_unknown'&&body.expectedIndex===r.currentIndex);r.steps[r.currentIndex].status='skipped';r.currentIndex++;r.status=r.currentIndex===r.participants.length?'completed':'ready';return publicRound(r);}
   case 'multi-stop':{const r=rounds.get(body.roundId);need(r);if(r.status==='ready'||r.status==='claimed')r.status='stopped';listFault=stopListFault;stopListFault=null;return publicRound(r);}
   case 'multi-resume':{const r=rounds.get(body.roundId);need(r&&r.status==='stopped');r.status='ready';return publicRound(r);}
   case 'multi-rename':{const c=chats.get(body.chatId);need(c);c.title=body.title;return {ok:true};}
   case 'multi-delete':{
    need(body.confirmed===true&&Array.isArray(body.chatIds)&&body.chatIds.length>0);
    if(failDelete)return {ok:true,deleted:0};
    for(const id of body.chatIds){const c=chats.get(id);need(c&&!['ready','claimed','settlement_unknown'].includes(rounds.get(c.latest).status));}
    for(const id of body.chatIds){chats.delete(id);for(const [rid,r] of rounds)if(r.chatId===id)rounds.delete(rid);}return {ok:true,deleted:body.chatIds.length};
   }
   default:throw Error('fixture unsupported action '+body.action);
  }
 }
 return {post,calls,advances,chats,rounds,setEnabled:v=>enabled=v,setFailDelete:v=>failDelete=v,loseAdvance:()=>lostAdvance=true,loseCreate:()=>lostCreate=true,wrongReply:()=>wrongReply=true,unknownAdvance:()=>unknownAdvance=true,stopListFault:v=>stopListFault=v};
}
