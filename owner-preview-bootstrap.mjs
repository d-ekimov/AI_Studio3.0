import {mountOwnerWebPilot} from './owner-web-pilot.mjs';
// Deliberately disabled in the release candidate. Enable only in a separately approved exact owner web deployment.
export const OWNER_PREVIEW_PAGE_ENABLED=false;
const URL='https://zzjfceazpjpavnyyigek.supabase.co';
const PUBLIC_KEY='sb_publishable_uZhcc1D66aEzG5xqoe1jcg_Ts7NZI3V';
export function mountOwnerPreviewPage(root,client,{enabled=false,document:doc=globalThis.document,mount=mountOwnerWebPilot}={}){
 if(!root)return null;
 const el=(tag,txt)=>{const x=doc.createElement(tag);if(txt!==undefined)x.textContent=txt;return x;};
 if(enabled!==true){root.replaceChildren(el('p','Закрытая версия пока выключена.'));return null;}
 if(!client){root.replaceChildren(el('p','Не удалось подключить аккаунт. Войдите через обычный сайт и вернитесь сюда.'));return null;}
 const note=el('p','Для проверки войдите в обычный AI Studio под тем же аккаунтом Google, затем вернитесь на эту страницу. Доступ отдельно проверяется сервером. Здесь нет генераций, пополнений, списаний, импорта или удаления.');
 const a=el('section'),b=el('section');root.replaceChildren(note,a,b);
 const controllers=[];try{controllers.push(mount(a,client,{enabled:true,mode:'account',document:doc}));controllers.push(mount(b,client,{enabled:true,mode:'studio',document:doc}));}catch{for(const c of controllers)c?.close();root.replaceChildren(el('p','Закрытую версию открыть не удалось.'));return null;}
 return {clear(){for(const c of controllers)c?.clear();},close(){for(const c of controllers)c?.close();}};
}
async function bootstrap(){
 const root=document.querySelector('#ownerPreviewPage[data-owner-preview-page]');
 if(!root)return;
 if(!OWNER_PREVIEW_PAGE_ENABLED){mountOwnerPreviewPage(root,null);return;}
 try{const {createClient}=await import('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.121.0/+esm');
  const client=createClient(URL,PUBLIC_KEY,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:false}});
  const controller=mountOwnerPreviewPage(root,client,{enabled:true});window.addEventListener('pagehide',()=>controller?.clear());
 }catch{mountOwnerPreviewPage(root,null,{enabled:true});}
}
if(typeof window!=='undefined')void bootstrap();
