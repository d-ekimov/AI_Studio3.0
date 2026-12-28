import {createWebTextCatalogPreview,webCatalogFamilies} from './web-text-catalog-preview.mjs';
const WEB_TEXT_CATALOG_PREVIEW=false;
const names={openai:'OpenAI / GPT',deepseek:'DeepSeek',gemini:'Gemini',grok:'Grok'};
export function mountWebTextCatalog(root,api,{enabled=false,auth,document:doc=globalThis.document}={}){
 if(!root||enabled!==true||!api)return null;
 const el=(tag,text)=>{const x=doc.createElement(tag);if(text!==undefined)x.textContent=text;return x;};
 let epoch=0,busy=false,closed=false,models=[],selected=[],sub;
 const heading=el('h2','Каталог текстовых моделей RAVDIC'),note=el('p','Четыре семейства; доступность определяется сервером. Только выбор, без платных запросов.'),status=el('p','Обновите каталог.'),family=el('select'),model=el('select'),detail=el('div'),selection=el('div');status.setAttribute('role','status');status.setAttribute('aria-live','polite');family.setAttribute('aria-label','Семейство моделей');model.setAttribute('aria-label','Модель');
 for(const key of webCatalogFamilies){const option=el('option',names[key]);option.value=key;family.append(option);}family.value='openai';
 function button(label,fn){const x=el('button',label);x.type='button';x.className='outline-btn';x.addEventListener('click',fn);return x;}
 const reload=button('Обновить каталог',load),add=button('Добавить выбранную модель',async()=>choose(false)),validate=button('Подтвердить список',async()=>choose(true));
 function update(){reload.disabled=busy;family.disabled=busy||!models.length;model.disabled=busy||!models.length;add.disabled=busy||!models.some(m=>m.id===model.value&&m.available);validate.disabled=busy||!selected.length;}
 function renderChoices(preferred=null){
  model.replaceChildren();
  const f=models.filter(m=>m.family===family.value);for(const m of f){const x=el('option',m.name+(m.available?'':' · недоступна'));x.value=m.id;x.disabled=!m.available;model.append(x);}
  model.value=f.some(m=>m.id===preferred&&m.available)?preferred:f.find(m=>m.available)?.id??'';
  renderDetail();update();
 }
 function renderDetail(){detail.replaceChildren();const x=models.find(m=>m.id===model.value);if(x){detail.append(el('p',x.name),el('p','Контекст: '+x.contextTokens+' токенов'),el('p','Максимальный вывод: '+(x.maxOutputTokens??'не подтверждён')),el('p','Тариф: пока не подтверждён'));}}
 function renderSelected(){selection.replaceChildren();for(const id of selected){const m=models.find(x=>x.id===id);if(!m)continue;const row=el('div');row.append(el('span',m.name),button('Убрать '+m.name,()=>{if(busy)return;selected=selected.filter(x=>x!==id);renderSelected();update();}));selection.append(row);}}
 function clear(){epoch++;api.invalidate();busy=false;models=[];selected=[];model.replaceChildren();detail.replaceChildren();selection.replaceChildren();status.textContent='Каталог очищен. Обновите после входа.';update();}
 function begin(){if(closed||busy)return null;busy=true;update();return epoch;}
 async function load(){const rev=begin();if(rev===null)return;models=[];selected=[];renderChoices();renderSelected();status.textContent='Проверяем каталог…';try{const r=await api.load();if(rev!==epoch||closed)return;if(r.state!=='ok'){status.textContent='Каталог недоступен или не подтверждён.';return;}models=r.models;renderChoices();status.textContent='Каталог сервера загружен.';}catch{if(rev===epoch)status.textContent='Не удалось получить каталог.';}finally{if(rev===epoch){busy=false;update();}}}
 async function choose(confirm){const id=model.value,ids=confirm?[...selected]:[...selected,id];if(!confirm&&selected.includes(id))return;const rev=begin();if(rev===null)return;try{const r=await api.select(ids);if(rev!==epoch||closed)return;if(r.state!=='ok'){clear();status.textContent='Выбор не подтверждён. Обновите каталог.';return;}selected=[...r.ids];renderSelected();status.textContent=confirm?'Выбор подтверждён. Генерация не запускалась.':'Модель добавлена.';}catch{if(rev===epoch)status.textContent='Выбор не подтверждён.';}finally{if(rev===epoch){busy=false;update();}}}
 family.addEventListener('change',()=>{if(!busy)renderChoices();});model.addEventListener('change',()=>{renderDetail();update();});
 root.hidden=false;root.replaceChildren(heading,note,reload,family,model,detail,add,selection,validate,status);update();
 if(typeof auth?.onAuthStateChange==='function')sub=auth.onAuthStateChange(clear)?.data?.subscription;
 const visibility=()=>{if(doc.hidden)clear();};doc.addEventListener?.('visibilitychange',visibility);
 return {clear,close(){clear();closed=true;sub?.unsubscribe();doc.removeEventListener?.('visibilitychange',visibility);root.hidden=true;}};
}
if(typeof window!=='undefined'&&WEB_TEXT_CATALOG_PREVIEW){const client=window.aiStudioSupabase,root=document.querySelector('#webTextCatalogPreview');if(client&&root){const ctl=mountWebTextCatalog(root,createWebTextCatalogPreview(client,{enabled:true}),{enabled:true,auth:client.auth});window.addEventListener('pagehide',()=>ctl?.clear());}}
