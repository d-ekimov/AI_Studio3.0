import assert from 'node:assert/strict';
import {resolveTextModel,textCatalog} from './fixtures/live-text-catalog-v29.mjs';
const a='11111111-1111-4111-8111-111111111111';
const all=['gpt-6-sol','gpt-5-6-sol','gpt-5-6-luna','gpt-5-6-terra','gpt-4-1-mini','deepseek-v4-1-flash','deepseek-v3-2','deepseek-v3','gemini-3-7-flash','gemini-3-8-flash','gemini-2-5-flash-lite','grok-4-7','grok-4-6','grok-4','grok-4-3'];
const env=k=>k==='GENAPI_TEXT_PILOT_USER_IDS'?a:k==='GENAPI_TEXT_PILOT_MODELS'?all.join(','):'';
const expected=textCatalog(env,a).models.map(m=>{const r=resolveTextModel(m.id,env,a);return {id:m.id,key:r.alias||m.id,route:r.route||m.id};});
const sleep=ms=>new Promise(r=>setTimeout(r,ms));const pause=async fn=>{for(let i=0;i<100;i++){try{const v=await fn();if(v)return v;}catch{}await sleep(200);}throw Error('Browser state not reached');};
let ws;
try{
 const target=await pause(async()=>{const r=await fetch('http://127.0.0.1:9223/json/list').then(x=>x.json());return r.find(x=>x.type==='page'&&x.webSocketDebuggerUrl);});
 ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((resolve,reject)=>{ws.addEventListener('open',resolve,{once:true});ws.addEventListener('error',reject,{once:true});});
 let n=0;const pending=new Map();ws.addEventListener('message',({data})=>{const r=JSON.parse(data);if(r.id&&pending.has(r.id)){pending.get(r.id)(r);pending.delete(r.id);}});const call=(method,params={})=>new Promise((resolve,reject)=>{const id=++n;pending.set(id,r=>r.error?reject(Error(r.error.message)):resolve(r.result));ws.send(JSON.stringify({id,method,params}));});
 await call('Network.enable');await call('Network.setBlockedURLs',{urls:['https://*','http://*supabase.co*']});
 await call('Page.navigate',{url:'http://127.0.0.1:4173/__mock__/index.html'});
 await pause(async()=>{const x=await call('Runtime.evaluate',{expression:'document.querySelector("#modelSelect")?.options.length===16&&!!window.__textCatalogFixture',returnByValue:true});return x.result.value;});
 const expression='('+ (async function(expected){
  const q=s=>document.querySelector(s),catalog=window.__textCatalogFixture,select=q('#modelSelect');
  const wait=async fn=>{for(let i=0;i<150;i++){if(fn())return;await new Promise(r=>setTimeout(r,30));}throw Error('UI timeout');};
  const choose=key=>{select.value=key;select.dispatchEvent(new Event('change',{bubbles:true}));};
  const submit=text=>{q('#messageInput').value=text;q('#chatForm').requestSubmit();};
  const submitButton=q('#chatForm button[type=submit]');
  q('[data-page="models"]').click();
  const titles=[...document.querySelectorAll('#page-models [data-text-family] h3')].map(e=>e.textContent);
  const familyText=q('#page-models .provider-list').textContent;
  const legacyCompare=[...q('#compareModel1').options].map(x=>x.value);
  const legacyMulti=[...document.querySelectorAll('input[name=multiModel]')].map(x=>x.value);
  const media=[...document.querySelectorAll('#mediaModels h3')].map(x=>x.textContent);
  q('[data-page="chat"]').click();
  const entries=[...select.options].filter(o=>o.value).map(o=>({key:o.value,name:o.textContent,disabled:o.disabled}));
  for(const [i,row] of expected.entries()){
   choose(row.key);
   if(row.key===row.id&&!['gpt-6-sol','deepseek-v4-1-flash','gemini-3-7-flash'].includes(row.id)){
    if(!q('#attachButton').disabled||!q('#chatResearchMode').disabled||q('#chatModelCompatibility').hidden)throw Error('new route compatibility controls missing '+row.key);
   }
   submit('Synthetic plain text '+i);await wait(()=>catalog.observed.length===i+1&&!submitButton.disabled);
  }
  const assistantCount=(catalog.rows.ai_messages||[]).filter(r=>r.role==='assistant').length;
  choose('grok-4-6');q('#chatResearchMode').value='web';q('#chatResearchMode').dispatchEvent(new Event('change',{bubbles:true}));
  const before=catalog.rows.ai_messages.length,count=catalog.observed.length;
  submit('Unsupported search should never write');await new Promise(r=>setTimeout(r,100));
  const researchBlocked=catalog.observed.length===count&&catalog.rows.ai_messages.length===before;
  q('#chatResearchMode').value='off';q('#chatResearchMode').dispatchEvent(new Event('change',{bubbles:true}));
  const dt=new DataTransfer();dt.items.add(new File(['fixture content'],'fixture.txt',{type:'text/plain'}));q('#chatFileInput').files=dt.files;q('#chatFileInput').dispatchEvent(new Event('change',{bubbles:true}));
  await wait(()=>!!q('#chatAttachments button'));submit('Unsupported file should never write');await new Promise(r=>setTimeout(r,100));
  const attachmentBlocked=catalog.observed.length===count&&catalog.rows.ai_messages.length===before;
  q('#chatAttachments button').click();await wait(()=>!q('#chatAttachments button'));
  catalog.disable('grok-4-6');q('#refreshTextCatalog').click();await wait(()=>select.querySelector('option[value="grok-4-6"]')?.disabled);
  choose('grok-4-6');submit('Unavailable should never write');await new Promise(r=>setTimeout(r,100));
  const unavailableBlocked=catalog.observed.length===count&&catalog.rows.ai_messages.length===before;
  catalog.changeOwner();await wait(()=>!select.querySelector('option[value="gpt-4-1-mini"]'));
  const accountCleared=!select.querySelector('option[value="grok-4-6"]');
  return {titles,familyText,legacyCompare,legacyMulti,media,entries,observed:catalog.observed.map(x=>({key:x.body.model,id:x.modelId,route:x.route,extra:!!(x.body.researchId||x.body.answerRequestId)})),assistantCount,researchBlocked,attachmentBlocked,unavailableBlocked,accountCleared};
 }).toString()+')('+JSON.stringify(expected)+')';
 const result=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(result.exceptionDetails)throw Error('Browser fixture: '+JSON.stringify(result.exceptionDetails));const v=result.result.value;
 assert.deepEqual(v.titles,['GPT','DeepSeek','Gemini','Grok']);for(const id of all)assert.ok(!v.familyText.includes(id));for(const row of textCatalog(env,a).models)if(!v.titles.includes(row.name))assert.ok(!v.familyText.includes(row.name));
 assert.deepEqual(v.legacyCompare,['chatgpt','deepseek','gemini']);assert.deepEqual(v.legacyMulti,['chatgpt','deepseek','gemini']);assert.equal(v.media.length,3);
 assert.equal(v.entries.length,15);assert.ok(v.entries.every(o=>!o.disabled));assert.deepEqual(v.observed,expected.map(x=>({key:x.key,id:x.id,route:x.route,extra:false})));assert.equal(v.assistantCount,15);
 assert.ok(v.researchBlocked&&v.attachmentBlocked&&v.unavailableBlocked&&v.accountCleared);
 console.log('WEB_REAL_BROWSER_TEXT_CATALOG_15_EXACT_ROUTES_FAMILY_ONLY_FAIL_CLOSED_PASS',JSON.stringify({models:v.entries.length,assistantCount:v.assistantCount,researchBlocked:v.researchBlocked,attachmentBlocked:v.attachmentBlocked,unavailableBlocked:v.unavailableBlocked,accountCleared:v.accountCleared,legacyCompare:v.legacyCompare,legacyMulti:v.legacyMulti}));
}finally{ws?.close();}
