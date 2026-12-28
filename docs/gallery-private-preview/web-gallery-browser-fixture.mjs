import {mountWebCloudGallery} from '../../cloud-gallery-preview-ui.mjs';
import {createWebCloudGalleryPreview} from '../../cloud-gallery-preview.mjs';
const status=document.getElementById('result');
const check=(condition,message)=>{if(!condition)throw Error(message);};
const flush=()=>new Promise(r=>setTimeout(r,25));
const click=(root,label)=>{const b=[...root.querySelectorAll('button')].find(e=>e.textContent===label);check(b&&!b.disabled,'button unavailable '+label);b.click();};
let calls=[],notifyAuth=null,release=0;
const task={taskId:'a'.repeat(32),index:0,kind:'image',model:'Тест',createdAt:0};
const asset={...task,bytes:68,mime:'image/png',createdAt:'2026-12-28T10:00:00Z'};
const api={list:async()=>({state:'ok',rows:[asset],next:null}),existing:async()=>({state:'ok',items:[task],next:null}),open:async()=>{
 const png=Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF1sAAAAASUVORK5CYII='),c=>c.charCodeAt(0));
 const objectUrl=URL.createObjectURL(new Blob([png],{type:'image/png'}));return {state:'ok',objectUrl,release:()=>{URL.revokeObjectURL(objectUrl);release++;}};
},materialize:async(t,i)=>{calls.push(['copy',t,i]);return{state:'ready'};},remove:async(t,i,c)=>{calls.push(['remove',t,i,c]);return{state:'deleted'};},invalidate(){},close(){}};
try{
 const disabled=document.querySelector('#disabled'),root=document.querySelector('#gallery');check(mountWebCloudGallery(disabled,api,{enabled:false})===null&&disabled.hidden,'disabled gate');
 let confirmed=false;mountWebCloudGallery(root,api,{enabled:true,auth:{onAuthStateChange:f=>{notifyAuth=f;return {data:{subscription:{unsubscribe(){}}}};}},confirmDelete:()=>confirmed});
 check(!root.hidden&&root.querySelectorAll('img').length===0,'initial state');
 click(root,'Обновить галерею');await flush();click(root,'Открыть');await flush();const img=root.querySelector('img');check(img?.src.startsWith('blob:'),'private image only');
 await img.decode();check(img.naturalWidth===1,'actual browser decoded image');notifyAuth();check(!root.querySelector('img')&&release===1,'account switch revoked preview');
 click(root,'Готовые задачи');await flush();click(root,'Сохранить копию');await flush();check(calls.length===1&&calls[0][0]==='copy','explicit copy');
 click(root,'Обновить галерею');await flush();click(root,'Удалить облачную копию');await flush();check(calls.length===1,'delete denied without consent');confirmed=true;click(root,'Удалить облачную копию');await flush();check(calls.length===2&&calls[1][3]===true,'delete confirmed');
 // Actual browser Fetch cross-origin gzip, CORS-exposed headers and decoded media.
 const owner='10000000-0000-4000-8000-000000000001';
 const client={auth:{getUser:async()=>({data:{user:{id:owner}}}),getSession:async()=>({data:{session:{user:{id:owner},access_token:'synthetic-token'}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1',nextLevel:'aal1'}})}}};
 const observations=[];
 const real=createWebCloudGalleryPreview(client,{enabled:true,baseUrl:'https://fixture.supabase.co',publishableKey:'fixture',fetcher:async(url,init)=>{
  check(url==='https://fixture.supabase.co/functions/v1/ai-studio-gallery-preview','fixed destination');
  const r=await fetch('http://127.0.0.1:8766/fixture',init),bytes=await r.clone().arrayBuffer();
  observations.push([r.headers.get('content-encoding'),Number(r.headers.get('content-length')),bytes.byteLength]);return r;
 }});
 const empty=await real.list();check(empty.state==='ok'&&empty.rows.length===0,'compressed empty list');
 const png=Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aF1sAAAAASUVORK5CYII='),c=>c.charCodeAt(0));
 const chosen={taskId:task.taskId,index:0,kind:'image',bytes:png.length,mime:'image/png',createdAt:'2026-12-28T10:00:00Z',model:'fixture',mode:'flash',reportedProviderCost:null,userChargeMinor:null};
 const opened=await real.open(chosen);check(opened.state==='ok','compressed private bytes');const img2=new Image();img2.src=opened.objectUrl;await img2.decode();check(img2.naturalWidth===1,'decompressed image decoded');opened.release();real.close();
 check(observations.length===2&&observations.every(x=>x[0]==='gzip'&&x[1]!==x[2]),'wire and decoded lengths differ');
 status.textContent='BROWSER_GALLERY_PASS GZIP_CORS_PASS';
}catch(error){status.textContent='BROWSER_GALLERY_FAIL '+error.message;}
