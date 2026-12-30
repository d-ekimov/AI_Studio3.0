import {createWebTextCatalogPreview,webCatalogFamilies} from './web-text-catalog-preview.mjs';

const aliases=Object.freeze({'gpt-6-sol':'chatgpt','deepseek-v4-1-flash':'deepseek','gemini-3-7-flash':'gemini'});
const legacyNames=Object.freeze({chatgpt:'GPT-6 Sol',deepseek:'DeepSeek V4.1 Flash',gemini:'Gemini 3.7 Flash'});
const legacyFamilies=Object.freeze({chatgpt:'openai',deepseek:'deepseek',gemini:'gemini'});
export const familyTitles=Object.freeze({openai:'GPT',deepseek:'DeepSeek',gemini:'Gemini',grok:'Grok'});
export const modelKey=id=>aliases[id]??id;
export const stableModelId=key=>Object.keys(aliases).find(id=>aliases[id]===key)??key;
export const isLegacyTextModel=key=>Object.hasOwn(legacyNames,key)||Object.hasOwn(aliases,key);
export function assertPlainTextRoute(key,{research=false,attachments=false}={}){
 if(!key)throw Error('Выбери текстовую модель.');
 if(!isLegacyTextModel(key)&&(research||attachments))throw Error('Эта модель пока поддерживает только текст без файлов и поиска. Выбери совместимую модель для этого запроса.');
}
export function mountWebTextModelRouting(client,{getOwner,labels,document:doc=globalThis.document,onSelection=()=>{},api}={}){
 const select=doc.querySelector('#modelSelect'),reload=doc.querySelector('#refreshTextCatalog');
 if(!select||!reload||typeof getOwner!=='function'||!labels)throw Error('text catalog shell missing');
 api??=createWebTextCatalogPreview(client,{enabled:true,expectedOwner:getOwner});
 const cards=Array.from(doc.querySelectorAll('[data-text-family]'));
 let models=[],epoch=0,busy=false,closed=false,subscription=null;
 const option=(value,label,disabled=false)=>{const el=doc.createElement('option');el.value=value;el.textContent=label;el.disabled=disabled;return el;};
 function renderChoices(preferred,rows){
  select.replaceChildren(option('','Выбери модель',true));
  for(const m of rows)select.append(option(m.key,m.name+(m.available?'':' · недоступна'),!m.available));
  select.value=rows.some(m=>m.key===preferred&&m.available)?preferred:'';
  onSelection();
 }
 function renderFamilies(confirmed){
  for(const card of cards){
   const f=card.dataset.textFamily,slot=card.querySelector('.text-family-status');
   if(!slot||!webCatalogFamilies.includes(f))continue;
   const rows=models.filter(m=>m.family===f),available=rows.filter(m=>m.available).length;
   slot.textContent=confirmed?(available===0?'Нет доступных моделей':available===rows.length?'Доступно':`Доступно ${available} из ${rows.length}`):'Каталог не подтверждён';
  }
 }
 function renderLegacy(preferred){
  renderChoices(isLegacyTextModel(preferred)?modelKey(stableModelId(preferred)):'',Object.keys(legacyNames).map(key=>({key,name:legacyNames[key],available:true})));
  renderFamilies(false);
 }
 function invalidate(){
  const preferred=select.value;epoch++;api.invalidate();models=[];busy=false;reload.disabled=false;renderLegacy(preferred);
 }
 async function load(){
  if(closed||busy)return false;
  const preferred=select.value,mark=++epoch;busy=true;reload.disabled=true;models=[];api.invalidate();renderLegacy(preferred);
  try{
   const r=await api.load();if(mark!==epoch||closed)return false;
   if(r.state!=='ok')return false;
   models=r.models;
   for(const m of models){labels[m.id]=m.name;labels[modelKey(m.id)]=m.name;}
   renderChoices(preferred,models.map(m=>({...m,key:modelKey(m.id)})));renderFamilies(true);return true;
  }catch{return false;}finally{if(mark===epoch){busy=false;reload.disabled=false;}}
 }
 async function authorize(key,options={}){
  assertPlainTextRoute(key,options);
  const owner=getOwner();if(!owner)throw Error('Войди в аккаунт.');
  const id=stableModelId(key);
  // Preserve the established three legacy routes on catalogue/network failure.
  // Never treat any unconfirmed new route as available.
  if(!models.length&&isLegacyTextModel(key))return {key,id,owner,legacy:true};
  const row=models.find(m=>m.id===id);
  if(!row?.available||busy)throw Error('Эта модель пока недоступна. Обнови каталог в разделе «Модели».');
  const mark=epoch,r=await api.select([id]);
  if(mark!==epoch||getOwner()!==owner||r.state!=='ok'||r.ids?.length!==1||r.ids[0]!==id)throw Error('Доступ к модели не подтверждён. Обнови каталог в разделе «Модели».');
  return {key,id,owner,legacy:isLegacyTextModel(key)};
 }
 reload.addEventListener('click',load);
 if(typeof client.auth.onAuthStateChange==='function'){
  subscription=client.auth.onAuthStateChange((event,session)=>{
   if(event==='INITIAL_SESSION')return;
   if(event==='SIGNED_OUT'||!session||session.user?.id!==getOwner()||event==='TOKEN_REFRESHED')invalidate();
  })?.data?.subscription;
 }
 return Object.freeze({load,authorize,invalidate,chooseSaved(key){const id=stableModelId(key),actual=modelKey(id);select.value=models.some(m=>m.id===id&&m.available)||(!models.length&&isLegacyTextModel(key))?actual:'';onSelection();},family:key=>models.find(m=>m.id===stableModelId(key))?.family??legacyFamilies[modelKey(stableModelId(key))]??null,close(){invalidate();closed=true;subscription?.unsubscribe();}});
}
