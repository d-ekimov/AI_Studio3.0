import {mountWebCloudGallery} from '../../cloud-gallery-preview-ui.mjs';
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
 status.textContent='BROWSER_GALLERY_PASS';
}catch(error){status.textContent='BROWSER_GALLERY_FAIL '+error.message;}
