// Read-only public hosting check, no credentials or actual app/API access.
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
const allowed=new Set(['aistudio3-0.ru','www.aistudio3-0.ru','d-ekimov.github.io']);
const starts=['https://aistudio3-0.ru/','https://aistudio3-0.ru/AI_Studio3.0/','https://d-ekimov.github.io/AI_Studio3.0/'];
const hash=b=>createHash('sha256').update(b).digest('hex');
async function readPublic(url,limit=400000){
 let u=new URL(url);
 for(let hop=0;hop<4;hop++){
  if(u.protocol!=='https:'||!allowed.has(u.hostname)||u.username||u.password)return {state:'external_redirect',url:u.origin};
  try{const r=await fetch(u,{method:'GET',redirect:'manual',headers:{Accept:'text/html,application/javascript'},signal:AbortSignal.timeout(10000)});
   if([301,302,303,307,308].includes(r.status)){const location=r.headers.get('location');await r.body?.cancel();if(!location)return {state:'bad_redirect',status:r.status,url:u.href};u=new URL(location,u);continue;}
   if(r.status!==200){await r.body?.cancel();return {state:'http_error',status:r.status,url:u.href};}
   if(Number(r.headers.get('content-length')||0)>limit){await r.body?.cancel();return {state:'oversize',url:u.href};}
   const chunks=[];let n=0;for await(const c of r.body){n+=c.length;if(n>limit)return {state:'oversize',url:u.href};chunks.push(c);}
   const data=Buffer.concat(chunks),html=data.toString('utf8');
   return {state:'ok',url:u.href,contentType:r.headers.get('content-type'),sha:hash(data),isStudio:/AI Studio|AI\s+Studio|AI_STUDIO/i.test(html),authScript:/auth\.html|signInWithOAuth|supabase/i.test(html),data};
  }catch(e){return {state:'network_error',url:u.href,error:e.name+(e.cause?.code?':'+e.cause.code:'')};}
 }
 return {state:'redirect_limit',url:u.href};
}
const localIndex=hash(await readFile(new URL('../../index.html',import.meta.url))),localAuth=hash(await readFile(new URL('../../auth.html',import.meta.url)));
for(const start of starts){
 const entry=await readPublic(start);const {data,...short}=entry;const summary={start,entry:short,matchesMain:entry.sha===localIndex};
 if(entry.state==='ok'&&entry.isStudio){const root=new URL(entry.url);if(!root.pathname.endsWith('/'))root.pathname=root.pathname.replace(/[^/]*$/,'');const relative=new URL('auth.html',root),hardcoded=new URL('/AI_Studio3.0/auth.html',root.origin);
  const [a,h,p]=await Promise.all([readPublic(relative),readPublic(hardcoded),readPublic(new URL('profile.html',root))]);
  for(const [k,x] of [['authRelative',a],['authHardcoded',h],['profileRelative',p]]){const {data,...meta}=x;summary[k]={...meta,authMatchesMain:x.sha===localAuth};}
 }
 console.log(JSON.stringify(summary));
}
console.log('PUBLIC_HOSTING_READONLY_CHECK_COMPLETE');
