import {mountOwnerWebPilot} from './owner-web-pilot.mjs?v=20261230-065';
// Deliberately disabled in the release candidate. Enable only in a separately approved exact owner web deployment.
export const OWNER_PREVIEW_PAGE_ENABLED=true;
// Owner approved this exact read-only closed-page release. RPC still enforces a single server-side pilot account. No URL/local-storage toggle.
export const OWNER_LEGACY_HISTORY_ENABLED=true;
// Independently disabled. Only an explicitly approved bounded stable-workspace pilot may set this true.
export const OWNER_STABLE_WORKSPACE_ENABLED=false;
const URL='https://zzjfceazpjpavnyyigek.supabase.co';
const PUBLIC_KEY='sb_publishable_uZhcc1D66aEzG5xqoe1jcg_Ts7NZI3V';
export function mountOwnerPreviewPage(root,client,{enabled=false,document:doc=globalThis.document,mount=mountOwnerWebPilot,legacyEnabled=false,stableWorkspaceEnabled=false}={}){
 if(!root)return null;
 const el=(tag,txt)=>{const x=doc.createElement(tag);if(txt!==undefined)x.textContent=txt;return x;};
 if(enabled!==true){root.replaceChildren(el('p','Закрытая версия пока выключена.'));return null;}
 if(!client){root.replaceChildren(el('p','Не удалось подключить аккаунт. Войдите через обычный сайт и вернитесь сюда.'));return null;}
 const note=el('p','Если вы ещё не вошли, нажмите «Войти» вверху. Обычный сайт откроется в новой вкладке: войдите через тот же Google-аккаунт, что на телефоне, затем вернитесь сюда и нажмите одну кнопку ниже. Если вход уже выполнен, просто нажмите эту кнопку. Здесь нет генераций, пополнений, списаний, импорта'+(stableWorkspaceEnabled===true?'. Закрытый тест задач разрешает только отдельно подтверждённые операции задач.':' или удаления.'));
 const panel=el('section');root.replaceChildren(note,panel);
 let controller;try{controller=mount(panel,client,{enabled:true,mode:'both',document:doc,legacyEnabled:legacyEnabled===true,...(stableWorkspaceEnabled===true?{stableWorkspaceEnabled:true}:{})});}catch{controller?.close();root.replaceChildren(el('p','Закрытую версию открыть не удалось.'));return null;}
 return {clear(){controller?.clear();},close(){controller?.close();}};
}
async function bootstrap(){
 const root=document.querySelector('#ownerPreviewPage[data-owner-preview-page]');
 if(!root)return;
 if(!OWNER_PREVIEW_PAGE_ENABLED){mountOwnerPreviewPage(root,null);return;}
 try{const {createClient}=await import('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.121.0/+esm');
  const client=createClient(URL,PUBLIC_KEY,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:false}});
  const controller=mountOwnerPreviewPage(root,client,{enabled:true,legacyEnabled:OWNER_LEGACY_HISTORY_ENABLED,stableWorkspaceEnabled:OWNER_STABLE_WORKSPACE_ENABLED});window.addEventListener('pagehide',()=>controller?.clear());
 }catch{mountOwnerPreviewPage(root,null,{enabled:true});}
}
if(typeof window!=='undefined')void bootstrap();
