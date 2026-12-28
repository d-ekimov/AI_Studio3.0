import test from 'node:test';
import assert from 'node:assert/strict';
import {createProfileReadPreview} from './profile-read-preview.mjs';
const A='10000000-0000-4000-8000-000000000001',B='10000000-0000-4000-8000-000000000002',stamp='2026-12-28T15:00:00.123456+00:00';
const profile=()=>({user_id:A,display_name:'Tester',username:'tester_a',bio:'',language:'ru',timezone:'UTC',created_at:stamp,updated_at:stamp,mobile_avatar_path:A+'/'+ 'a'.repeat(32)+'.png'});
const sessions=()=>({total:'2',rows:[{is_current:true,created_at:stamp,updated_at:stamp,not_after:null},{is_current:false,created_at:stamp,updated_at:stamp,not_after:null}]});
const png=new Uint8Array(33);png.set([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]);new DataView(png.buffer).setUint32(16,32);new DataView(png.buffer).setUint32(20,32);
function fixture(){const f={id:A,token:'synthetic-a',aal:'aal1',next:'aal1',data:[profile()],sessionData:sessions(),calls:[],mutate:null};
 f.auth={getUser:async()=>({data:{user:{id:f.id}}}),getSession:async()=>({data:{session:{user:{id:f.id},access_token:f.token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:f.aal,nextLevel:f.next}})}};
 f.from=name=>{f.calls.push(['from',name]);return {select(cols){f.calls.push(['select',cols]);return {eq(k,v){f.calls.push(['eq',k,v]);return {async limit(n){f.calls.push(['limit',n]);if(f.mutate)f.mutate();return {data:f.data};}};}};}};};
 f.rpc=async(name,params)=>{f.calls.push(['rpc',name,params]);if(f.mutate)f.mutate();return {data:f.sessionData};};
 f.readPrivateAvatar=async input=>{f.calls.push(['avatar',input]);if(f.mutate)f.mutate();return {owner:A,version:stamp,mime:'image/png',bytes:png};};return f;}
const create=f=>createProfileReadPreview(f,{enabled:true,readPrivateAvatar:f.readPrivateAvatar});
test('default off and low assurance require no database or avatar request',async()=>{
 const f=fixture();assert.equal((await createProfileReadPreview(f).readProfile()).state,'not_enabled');assert.equal(f.calls.length,0);f.next='aal2';assert.equal((await create(f).readProfile()).state,'denied');assert.equal((await create(f).sessions()).state,'denied');assert.equal(f.calls.length,0);
});
test('shared own profile exact fields, no legacy URL or raw private path exposed',async()=>{
 const f=fixture(),c=create(f);const r=await c.readProfile();assert.equal(r.state,'ok');assert.equal(r.profile.owner,A);assert.equal(r.profile.hasPrivateAvatar,true);assert.equal(r.profile.updatedAt,stamp);assert.equal(Object.hasOwn(r.profile,'mobile_avatar_path'),false);
 assert.equal(f.calls[0][1],'ravdic_profiles');assert.ok(!f.calls[1][1].includes('avatar_url'));assert.deepEqual(f.calls[2],['eq','user_id',A]);assert.equal(f.calls[3][1],2);
});
test('foreign owner, malformed path, unexpected fields and duplicate profile fail closed',async()=>{
 const f=fixture(),c=create(f);
 for(const rows of [[{...profile(),user_id:B}],[{...profile(),mobile_avatar_path:B+'/'+ 'a'.repeat(32)+'.png'}],[{...profile(),mobile_avatar_path:'https://evil.example/p.png'}],[{...profile(),avatar_url:'https://evil.example'}],[profile(),profile()]]){
  f.data=rows;assert.equal((await c.readProfile()).state,'invalid_response');assert.equal((await c.avatar()).state,'profile_required');
 }
 f.data=[];assert.equal((await c.readProfile()).state,'missing');
});
test('private avatar only from trusted gateway scoped to owner and profile revision; bytes verified',async()=>{
 const f=fixture(),c=create(f);await c.readProfile();const r=await c.avatar();assert.equal(r.state,'ok');assert.deepEqual(r.bytes,png);assert.deepEqual(f.calls.at(-1),['avatar',{expectedOwner:A,token:'synthetic-a',expectedProfileVersion:stamp}]);
 const g=fixture();g.readPrivateAvatar=async()=>({owner:B,version:stamp,mime:'image/png',bytes:png});const d=create(g);await d.readProfile();assert.equal((await d.avatar()).state,'invalid_response');
 const small=fixture();small.readPrivateAvatar=async()=>({owner:A,version:stamp,mime:'image/png',bytes:new Uint8Array(5)});const e=create(small);await e.readProfile();assert.equal((await e.avatar()).state,'invalid_response');
});
test('missing private avatar never falls back to public URL',async()=>{
 const f=fixture();f.data=[{...profile(),mobile_avatar_path:null}];const c=create(f);await c.readProfile();assert.equal((await c.avatar()).state,'missing');assert.equal(f.calls.some(x=>x[0]==='avatar'),false);
});
test('own active session metadata only, no invented device name, IP, token or revoke operation',async()=>{
 const f=fixture(),c=create(f);const r=await c.sessions();assert.equal(r.state,'ok');assert.equal(r.total,'2');assert.deepEqual(f.calls,[['rpc','ravdic_my_sessions',{}]]);assert.equal(Object.hasOwn(c,'revoke'),false);
 for(const bad of [{...sessions(),rows:[{...sessions().rows[0],id:'private'}]}, {...sessions(),rows:[]}, {...sessions(),total:'0'}, {...sessions(),rows:[{...sessions().rows[0],is_current:false}]}, {...sessions(),rows:[{...sessions().rows[0],ip:'private'}]}]){f.sessionData=bad;assert.equal((await c.sessions()).state,'invalid_response');}
});
test('account change, token rotation and invalidation discard profile/session or private avatar response',async()=>{
 const f=fixture(),c=create(f);f.mutate=()=>{f.id=B;};assert.equal((await c.readProfile()).state,'account_changed');
 f.id=A;f.mutate=null;await c.readProfile();f.mutate=()=>{f.token='rotated';};assert.equal((await c.avatar()).state,'account_changed');
 f.mutate=()=>c.invalidate();assert.equal((await c.sessions()).state,'account_changed');
});
