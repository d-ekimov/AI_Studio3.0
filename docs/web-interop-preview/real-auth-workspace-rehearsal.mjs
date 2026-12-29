// Actual disposable Auth/PostgREST + exact workspace candidate RPCs. No provider.
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {createSharedHistoryClient} from "../../shared-history-client.mjs";
import {createCanonicalWorkspaceClient} from "../../shared-workspace-client.mjs";
const api=new URL(process.env.API_URL??""),db=new URL(process.env.DB_URL??"");
for(const u of [api,db])if(!["127.0.0.1","localhost"].includes(u.hostname))throw Error("LOCAL_FIXTURE_ONLY");
if(api.protocol!=="http:"||db.protocol!=="postgresql:"||api.port!=="54321"||db.port!=="54322")throw Error("LOCAL_FIXTURE_PORTS_ONLY");
const service=process.env.SERVICE_ROLE_KEY,anon=process.env.ANON_KEY;if(!service||!anon)throw Error("LOCAL_KEYS_REQUIRED");
const query=sql=>execFileSync("psql",[db.toString(),"-v","ON_ERROR_STOP=1","-At","-c",sql],{encoding:"utf8",stdio:["ignore","pipe","pipe"]}).trim();
const id=()=>crypto.randomUUID(),uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const headers=(token=anon,key=anon)=>({apikey:key,authorization:"Bearer "+token,"content-type":"application/json"});
async function login(email,password){const r=await fetch(api.origin+"/auth/v1/token?grant_type=password",{method:"POST",headers:headers(),body:JSON.stringify({email,password})});assert.equal(r.ok,true,"local sign in");const x=await r.json();assert.ok(uuid.test(x.user.id));const claims=JSON.parse(Buffer.from(x.access_token.split(".")[1],"base64url").toString("utf8"));assert.ok(uuid.test(claims.session_id));return {id:x.user.id,token:x.access_token,sid:claims.session_id,aal:claims.aal};}
async function account(label){const email="workspace-"+label+"@example.test",password="Fixture-"+id();const r=await fetch(api.origin+"/auth/v1/admin/users",{method:"POST",headers:headers(service,service),body:JSON.stringify({email,password,email_confirm:true})});assert.equal(r.ok,true,"local synthetic account");const first=await login(email,password),second=await login(email,password);assert.equal(first.id,second.id);assert.notEqual(first.sid,second.sid);return {first,second};}
const {first:a1,second:a2}=await account("a"),{first:b}=await account("b");
async function rpcRaw(name,args,user,privileged=false){return fetch(api.origin+"/rest/v1/rpc/"+name,{method:"POST",headers:privileged?headers(service,service):headers(user?.token),body:JSON.stringify(args)});}
async function rpc(name,args,user,privileged=false){const r=await rpcRaw(name,args,user,privileged);if(!r.ok){const x=await r.json().catch(()=>({}));throw Error(name+" HTTP "+r.status+" "+(x.code??"")+" "+String(x.message??"").slice(0,180));}return r.json();}
const cap=(u)=>rpc("ai_shared_workspace_capability_v2",{p_expected:u.id},u);
let ready=false;for(let i=0;i<30;i++){const r=await rpcRaw("ai_shared_workspace_capability_v2",{p_expected:a1.id},a1);if(r.status===403){ready=true;break;}await new Promise(r=>setTimeout(r,500));}assert.equal(ready,true,"real schema ready and default owner denied");
query(`INSERT INTO ravdic_legacy_envelope_private.pilot_accounts VALUES('${a1.id}'),('${b.id}');UPDATE ravdic_legacy_envelope_private.control SET mode='pilot';
INSERT INTO ravdic_shared_route_private.pilot_accounts VALUES('${a1.id}'),('${b.id}');UPDATE ravdic_shared_route_private.control SET mode='pilot',metadata_ready=true,turn_ready=true;`);
assert.equal((await cap(a1)).enabled,false);
assert.equal((await rpc("ai_shared_workspace_enroll_v2",{p_owner:a1.id,p_session:a1.sid,p_aal:a1.aal,p_confirmed:true},null,true)).state,"not_enabled");
query("UPDATE ravdic_shared_route_private.control SET workspace_ready=true;");
for(const user of [a1,b])assert.equal((await rpc("ai_shared_workspace_enroll_v2",{p_owner:user.id,p_session:user.sid,p_aal:user.aal,p_confirmed:true},null,true)).state,"enrolled");
assert.equal((await rpcRaw("ai_shared_workspace_enroll_v2",{p_owner:a1.id,p_session:b.sid,p_aal:b.aal,p_confirmed:true},null,true)).ok,false);
const storage=()=>{const m=new Map();return {getItem:k=>m.get(k)??null,setItem:(k,v)=>m.set(k,v),removeItem:k=>m.delete(k)};};
async function web(u){const session={user:{id:u.id},access_token:u.token};const t=await createSharedHistoryClient({supabaseUrl:"https://fixture.supabase.co",supabaseKey:"sb_publishable_fixture",auth:{getSession:async()=>({data:{session}})}},{enabled:true,fetcher:(url,opt)=>{const parsed=new URL(url);assert.equal(parsed.origin,"https://fixture.supabase.co");return fetch(api.origin+parsed.pathname+parsed.search,{...opt,headers:{...opt.headers,apikey:anon}});}});return createCanonicalWorkspaceClient(t,{owner:u.id,storage:storage()});}
const w=await web(a1),other=await web(b);assert.equal((await w.load()).view.revision,0);assert.equal((await other.load()).view.revision,0);
const p=id(),task=id(),m=id();
assert.equal((await w.mutate(0,{action:"project_create",id:p,patch:{name:"Web project",notes:"PRIVATE_WORKSPACE_TEST_MARKER"}})).state,"saved");
const phoneRead=await rpc("ai_shared_workspace_read_v2",{p_expected:a2.id},a2);assert.equal(phoneRead.payload.projects[0].id,p);assert.equal(phoneRead.payload.projects[0].notes,"PRIVATE_WORKSPACE_TEST_MARKER");
const phonePatch=await rpc("ai_shared_workspace_apply_v2",{p_expected:a2.id,p_revision:1,p_mutation:m,p_op:{action:"task_create",id:task,patch:{title:"Phone task",projectId:p,priority:3,deadline:"2027-01-03"}}},a2);
assert.equal(phonePatch.state,"saved");assert.equal((await w.load()).view.payload.tasks[0].id,task);
assert.equal((await other.load()).view.payload.projects.length,0);
assert.equal((await rpcRaw("ai_shared_workspace_read_v2",{p_expected:a1.id},b)).ok,false);
assert.equal((await rpc("ai_shared_workspace_apply_v2",{p_expected:b.id,p_revision:0,p_mutation:id(),p_op:{action:"task_create",id:id(),patch:{title:"foreign attempt",projectId:p}}},b)).state,"reference_conflict");
assert.equal((await rpcRaw("ai_shared_workspace_read_v2",{p_expected:a1.id},null)).ok,false);
const del=await w.mutate(2,{action:"project_delete",id:p,confirmed:true});assert.equal(del.state,"saved");assert.equal(del.view.payload.tasks[0].projectId,null);
const stale=await rpc("ai_shared_workspace_apply_v2",{p_expected:a2.id,p_revision:2,p_mutation:id(),p_op:{action:"task_patch",id:task,patch:{done:true}}},a2);assert.equal(stale.state,"conflict");
const receipt=await rpc("ai_shared_workspace_receipt_v2",{p_expected:a2.id,p_mutation:m},a2);assert.equal(receipt.appliedRevision,2);assert.equal(receipt.revision,3);assert.equal(receipt.payload.projects.length,0);
const snapshot=JSON.stringify([{id:"legacy-0",name:"Imported phone project",description:"",notes:"",instructions:"",archived:false,tasks:[]}]),digest=createHash("sha256").update(snapshot).digest("hex"),source=id(),imp=id();
const imported=await rpc("ai_shared_workspace_import_v2",{p_expected:a2.id,p_revision:3,p_mutation:imp,p_source_namespace:source,p_kind:"projects",p_snapshot:snapshot,p_snapshot_sha256:digest,p_confirmed:true},a2);assert.equal(imported.state,"saved");const latest=(await w.load()).view;assert.equal(latest.payload.projects[0].name,"Imported phone project");assert.equal(latest.payload.tasks[0].id,task);
const raw=await fetch(api.origin+"/rest/v1/ai_projects?id=eq."+latest.payload.projects[0].id,{method:"PATCH",headers:headers(a1.token),body:JSON.stringify({name:"old direct write"})});assert.equal(raw.ok,false);
query(`DELETE FROM auth.sessions WHERE id='${a2.sid}';`);
assert.equal((await rpcRaw("ai_shared_workspace_read_v2",{p_expected:a2.id},a2)).ok,false);assert.equal((await w.load()).view.payload.projects[0].name,"Imported phone project");
console.log("SHARED_REAL_AUTH_WORKSPACE_PASS two independent real owner sessions, actual web client and JSON Android-shaped RPC, separate real account, CAS deletion, receipt, explicit import, revoked session denied");
