// Browser tests only: synthetic account, local storage, no external requests or provider charges.
(() => {
  const KEY="aistudio_browser_fixture_v1";
  const state=JSON.parse(localStorage.getItem(KEY)||'{"rows":{},"files":{}}');
  const save=()=>localStorage.setItem(KEY,JSON.stringify(state));
  let user={id:"11111111-1111-4111-8111-111111111111",email:"fixture@example.test",user_metadata:{profile_name:"Тестовый аккаунт"}};
  const catalog={"catalogVersion":1,"chatLengthLimits":{"short":512,"medium":1024,"long":2048},"models":[{"id":"gpt-6-sol","family":"openai","name":"GPT-6 Sol","contextTokens":1050000,"maxOutputTokens":128000,"available":true,"reason":null,"pricing":null},{"id":"gpt-5-6-sol","family":"openai","name":"GPT-5.6 Sol","contextTokens":1000000,"maxOutputTokens":128000,"available":true,"reason":null,"pricing":null},{"id":"gpt-5-6-luna","family":"openai","name":"GPT-5.6 Luna","contextTokens":1000000,"maxOutputTokens":128000,"available":true,"reason":null,"pricing":null},{"id":"gpt-5-6-terra","family":"openai","name":"GPT-5.6 Terra","contextTokens":1000000,"maxOutputTokens":128000,"available":true,"reason":null,"pricing":null},{"id":"gpt-4-1-mini","family":"openai","name":"GPT-4.1 mini","contextTokens":1050000,"maxOutputTokens":4096,"available":true,"reason":null,"pricing":null},{"id":"deepseek-v4-1-flash","family":"deepseek","name":"DeepSeek V4.1 Flash","contextTokens":1048576,"maxOutputTokens":384000,"available":true,"reason":null,"pricing":null},{"id":"deepseek-v3-2","family":"deepseek","name":"DeepSeek V3.2","contextTokens":128000,"maxOutputTokens":8000,"available":true,"reason":null,"pricing":null},{"id":"deepseek-v3","family":"deepseek","name":"DeepSeek V3","contextTokens":64000,"maxOutputTokens":16000,"available":true,"reason":null,"pricing":null},{"id":"gemini-3-7-flash","family":"gemini","name":"Gemini 3.7 Flash","contextTokens":1000000,"maxOutputTokens":65000,"available":true,"reason":null,"pricing":null},{"id":"gemini-3-8-flash","family":"gemini","name":"Gemini 3.8 Flash","contextTokens":1000000,"maxOutputTokens":65000,"available":true,"reason":null,"pricing":null},{"id":"gemini-2-5-flash-lite","family":"gemini","name":"Gemini 2.5 Flash-Lite","contextTokens":1048576,"maxOutputTokens":8192,"available":true,"reason":null,"pricing":null},{"id":"grok-4-7","family":"grok","name":"Grok 4.7","contextTokens":500000,"maxOutputTokens":500000,"available":true,"reason":null,"pricing":null},{"id":"grok-4-6","family":"grok","name":"Grok 4.6","contextTokens":500000,"maxOutputTokens":128000,"available":true,"reason":null,"pricing":null},{"id":"grok-4","family":"grok","name":"Grok 4","contextTokens":131072,"maxOutputTokens":null,"available":true,"reason":null,"pricing":null},{"id":"grok-4-3","family":"grok","name":"Grok 4.3","contextTokens":1000000,"maxOutputTokens":500000,"available":true,"reason":null,"pricing":null}]};
  const routes={"gpt-6-sol":{"id":"gpt-6-sol","alias":"chatgpt"},"gpt-5-6-sol":{"id":"gpt-5-6-sol","route":"gpt-5-6-sol"},"gpt-5-6-luna":{"id":"gpt-5-6-luna","route":"gpt-5-6-luna"},"gpt-5-6-terra":{"id":"gpt-5-6-terra","route":"gpt-5-6-terra"},"gpt-4-1-mini":{"id":"gpt-4-1-mini","route":"gpt-4.1-mini"},"deepseek-v4-1-flash":{"id":"deepseek-v4-1-flash","alias":"deepseek"},"deepseek-v3-2":{"id":"deepseek-v3-2","route":"deepseek-chat"},"deepseek-v3":{"id":"deepseek-v3","route":"deepseek-v3"},"gemini-3-7-flash":{"id":"gemini-3-7-flash","alias":"gemini"},"gemini-3-8-flash":{"id":"gemini-3-8-flash","route":"gemini-3-8-flash"},"gemini-2-5-flash-lite":{"id":"gemini-2-5-flash-lite","route":"gemini-2-5-flash-lite"},"grok-4-7":{"id":"grok-4-7","route":"grok-4-7"},"grok-4-6":{"id":"grok-4-6","route":"grok-4-6"},"grok-4":{"id":"grok-4","route":"grok-4"},"grok-4-3":{"id":"grok-4-3","route":"grok-4-3"}};
  const observed=[],authListeners=[];let token=makeToken(user.id),catalogFailed=false;
  function makeToken(id){return "x."+btoa(JSON.stringify({sub:id,session_id:"33333333-3333-4333-8333-333333333333",role:"authenticated",aal:"aal1"})).replace(/=/g,"")+".x";}
  window.__textCatalogFixture={observed,rows:state.rows,catalog,disable(id){const m=catalog.models.find(x=>x.id===id);m.available=false;m.reason="pilot_disabled";},failCatalog(value){catalogFailed=value;},changeOwner(){user={...user,id:"22222222-2222-4222-8222-222222222222"};token=makeToken(user.id);for(const cb of authListeners)cb("SIGNED_IN",{user,access_token:token});}};
  const tableCalls=[];
  function query(table){tableCalls.push(table);
    let mode="select",payload,filters=[],sort=null,ascending=true,max=Infinity,offset=0;
    const execute=()=>{
      state.rows[table]||=[];
      if(mode==="insert"){const added=(Array.isArray(payload)?payload:[payload]).map(row=>({id:crypto.randomUUID(),created_at:new Date().toISOString(),updated_at:new Date().toISOString(),...row}));state.rows[table].push(...added);save();return{data:added};}
      let data=state.rows[table].filter(row=>filters.every(fn=>fn(row)));
      if(mode==="update"){data.forEach(row=>Object.assign(row,payload));save();}
      if(mode==="delete"){state.rows[table]=state.rows[table].filter(row=>!data.includes(row));save();}
      if(sort)data=[...data].sort((a,b)=>(String(a[sort]).localeCompare(String(b[sort])))*(ascending?1:-1));
      return{data:data.slice(offset,offset+max)};
    };
    const builder={select(){return builder;},insert(value){mode="insert";payload=value;return builder;},update(value){mode="update";payload=value;return builder;},delete(){mode="delete";return builder;},eq(key,value){filters.push(row=>row[key]===value);return builder;},in(key,values){filters.push(row=>values.includes(row[key]));return builder;},order(key,opts={}){sort=key;ascending=opts.ascending!==false;return builder;},limit(value){max=value;return builder;},range(a,b){offset=a;max=b-a+1;return builder;},async single(){return{data:execute().data[0]};},async maybeSingle(){return{data:execute().data[0]||null};},then(resolve,reject){return Promise.resolve(execute()).then(resolve,reject);}};
    return builder;
  }
  const storage={
    async upload(path,blob){const bytes=new Uint8Array(await blob.arrayBuffer());let str="";for(const b of bytes)str+=String.fromCharCode(b);state.files[path]={data:btoa(str),type:blob.type};save();return{data:{path}};},
    async createSignedUrl(path){const file=state.files[path];return file?{data:{signedUrl:`data:${file.type};base64,${file.data}`}}:{error:{message:"missing"}};},
    async download(path){const file=state.files[path];return file?{data:new Blob([Uint8Array.from(atob(file.data),c=>c.charCodeAt(0))],{type:file.type})}:{error:{message:"missing"}};},
    async remove(paths){for(const path of paths)delete state.files[path];save();return{data:[]};},
    async list(folder,{limit=100,offset=0}={}){return{data:Object.keys(state.files).filter(p=>p.startsWith(folder+"/")).slice(offset,offset+limit).map(p=>({id:p,name:p.slice(folder.length+1)}))};},
  };
  const client={from:query,auth:{async getSession(){return{data:{session:{user,access_token:token}}};},async getUser(){return{data:{user}};},onAuthStateChange(cb){authListeners.push(cb);return{data:{subscription:{unsubscribe(){}}}};},mfa:{async getAuthenticatorAssuranceLevel(){return{data:{currentLevel:"aal1",nextLevel:"aal1"}};}}},storage:{from:()=>storage},functions:{async invoke(_name,{body,headers}){
    if(body.action==="health")return{data:{ready:true}};
    if(body.action==="catalog"){if(headers?.Authorization!=="Bearer "+token||catalogFailed)return{error:{message:"fixture catalog denied"}};return{data:structuredClone(catalog)};}
    const route=routes[body.model]||Object.values(routes).find(x=>x.alias===body.model);
    if(body.action==="chat"&&route){const entry=catalog.models.find(x=>x.id===route.id);if(!entry.available||(!route.alias&&(headers?.Authorization!=="Bearer "+token||body.researchId||body.answerRequestId||body.messages.some(m=>m.attachments?.length))))return{error:{message:"fixture unsupported route"}};
      observed.push({body:structuredClone(body),route:route.route||route.id,modelId:route.id});
      return{data:{content:"Тест интерфейса: "+body.model,model:route.route||route.id,modelId:route.id}};}
    return{data:{content:"Тест интерфейса: "+body.model,model:body.model}};}}};
  const rpcCalls=[],payload={projects:[],tasks:[]};let revision=0,eligible=!new URLSearchParams(location.search).has('workspace-denied'),receipt=null;
  const now="2026-12-30T00:00:00Z";
  window.__workspaceFixture={rpcCalls,tableCalls,payload,disable(){eligible=false;},enable(){eligible=true;},changeOwner(){window.__textCatalogFixture.changeOwner();}};
  const originalFetch=window.fetch.bind(window);
  window.fetch=async(url,req)=>{if(typeof url!=="string"||!url.startsWith("https://zzjfceazpjpavnyyigek.supabase.co/rest/v1/rpc/"))return originalFetch(url,req);
    const name=url.split("/").pop(),arg=JSON.parse(req.body);rpcCalls.push({name,arg});if(arg.p_expected!==user.id||req.headers.Authorization!=="Bearer "+token)return Response.json({}, {status:403});
    if(name==="ai_shared_workspace_capability_v2")return Response.json({version:2,enabled:eligible,sealed:eligible});
    if(!eligible)return Response.json({}, {status:403});
    if(name==="ai_shared_workspace_read_v2")return Response.json({state:"ready",revision,payload});
    if(name==="ai_shared_workspace_receipt_v2")return Response.json(receipt?.mutationId===arg.p_mutation?receipt:{state:"not_found",mutationId:arg.p_mutation,revision});
    if(name!=="ai_shared_workspace_apply_v2")throw Error("unexpected RPC");
    if(arg.p_revision!==revision)return Response.json({state:"conflict",revision});
    const o=arg.p_op,rows=o.action.startsWith("project")?payload.projects:payload.tasks;
    if(o.action==="project_create")rows.push({id:o.id,name:"",description:"",notes:"",instructions:"",archived:false,state:"В работе",icon:"✧",color:"purple-bg",createdAt:now,updatedAt:now,...o.patch});
    else if(o.action==="task_create")rows.push({id:o.id,projectId:null,title:"",description:"",tag:"",done:false,priority:1,deadline:null,createdAt:now,updatedAt:now,...o.patch});
    else if(o.action.endsWith("_patch"))Object.assign(rows.find(r=>r.id===o.id),o.patch);
    else if(o.action.endsWith("_delete")){if(o.confirmed!==true)throw Error("confirm");rows.splice(rows.findIndex(r=>r.id===o.id),1);}
    else throw Error("unsupported fixture op");
    revision++;receipt={state:"replayed",mutationId:arg.p_mutation,revision,appliedRevision:revision,payload:structuredClone(payload)};return Response.json({...receipt,state:"saved"});
  };
  window.supabase={createClient:()=>client};
})();
