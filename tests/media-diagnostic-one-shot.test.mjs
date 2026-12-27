import test from "node:test";
import assert from "node:assert/strict";
import {createMediaDiagnostic,syntheticPng} from "../supabase/functions/ai-studio-media-check-20261227/diagnostic.mjs";
const now=()=>Date.parse("2026-12-27T19:55:00Z");
const admin="sb_secret_synthetic_admin_only",key="synthetic_genapi";
const env=k=>({SUPABASE_URL:"https://zzjfceazpjpavnyyigek.supabase.co",SUPABASE_SECRET_KEYS:JSON.stringify({default:admin}),GENAPI_API_KEY:key})[k];
const run="media-check-20261227-2253";
const request=(h,action="start",a=admin,body={run,action})=>h(new Request("https://example.test/check",{method:"POST",headers:{apikey:a,"Content-Type":"application/json"},body:JSON.stringify(body)}));
test("unauthorized / expired / unknown fields fail closed before provider or database",async()=>{
 let calls=0;const fetcher=async()=>{calls++;throw Error("unexpected");};
 const h=createMediaDiagnostic({env,fetcher,now});
 assert.equal((await request(h,"start","sb_publishable_fake")).status,403);
 assert.equal((await request(h,"start",admin,{run,action:"start",model:"arbitrary"})).status,400);
 assert.equal((await request(createMediaDiagnostic({env,fetcher,now:()=>Date.parse("2026-12-27T21:16:00Z")}))).status,410);
 assert.equal(calls,0);
});
test("minimum balance refusal causes no DB or paid generation",async()=>{
 let calls=0;
 const h=createMediaDiagnostic({env,now,fetcher:async(url)=>{calls++;assert.equal(url,"https://api.gen-api.ru/api/v1/user");return Response.json({balance:54.99});}});
 assert.equal((await request(h)).status,402);assert.equal(calls,1);
});
test("synthetic image is a 256x256 PNG with no personal source",async()=>{
 const png=await syntheticPng();assert.match(png,/^data:image\/png;base64,/);
 const bytes=Buffer.from(png.split(",")[1],"base64");assert.equal(bytes.readUInt32BE(16),256);assert.equal(bytes.readUInt32BE(20),256);
 assert.ok(bytes.length<1048576);
});
test("one run, 4 distinct exact paid payloads, durable receipts, status only reads, valid media signatures",async()=>{
 const db=new Map(),paid=[],receipts=new Map();let remaining=100;
 const h=createMediaDiagnostic({env,now,fetcher:async(url,init)=>{
   const u=new URL(url),p=u.pathname;
   if(p.startsWith("/rest/v1/ai_studio_media_check_20261227")){
    assert.equal(init.headers.apikey,admin);
    const id=u.searchParams.get("id")?.slice(3);
    if(init.method==="GET"){return Response.json(db.has(id)?[{id,record:db.get(id)}]:[]);}
    if(init.method==="POST"){const body=JSON.parse(init.body);if(db.has(body.id))return new Response("",{status:409});db.set(body.id,body.record);return new Response("",{status:201});}
    if(init.method==="PATCH"){const state=u.searchParams.get("record->>status")?.slice(3);if(db.get(id)?.status!==state)return Response.json([]);const {record}=JSON.parse(init.body);db.set(id,record);return Response.json([{id,record}]);}
   }
   if(u.hostname==="api.gen-api.ru"&&p.startsWith("/api/v1/")){
    assert.equal(init.headers.Authorization,"Bearer "+key);assert.equal(init.redirect,"error");
    if(p.endsWith("/user"))return Response.json({balance:remaining,private:"not returned"});
    if(p.includes("/networks/")){
      const slug=p.split("/").at(-1),payload=JSON.parse(init.body),i=paid.length;
      assert.deepEqual(slug,["recraft-v4-1","gen-tts","gemini-omni-flash-1-2","gemini-omni-flash-1-2"][i]);
      assert.ok(db.has(["11111111111111111111111111111111","22222222222222222222222222222222","33333333333333333333333333333333","44444444444444444444444444444444"][i]));
      if(i===0){assert.equal(payload.model,"flash");assert.equal(payload.width,1024);assert.equal(payload.height,1024);}
      if(i===1){assert.equal(payload.voice_id,"female");assert.equal(payload.audio_format,"mp3");assert.equal(payload.is_sync,false);}
      if(i>=2){assert.equal(payload.resolution,"360p");assert.equal(payload.duration,3);assert.equal(payload.is_sync,false);}
      if(i===2){assert.equal(payload.aspect_ratio,"16:9");assert.equal(payload.image_urls,undefined);}
      if(i===3){assert.equal(payload.aspect_ratio,undefined);assert.match(payload.image_urls[0],/^data:image\/png;base64,/);}
      const id=String(100+i),cost=[1.75,.9,21,21][i];remaining-=cost;paid.push(slug);receipts.set(id,{slug,cost,i});
      return Response.json({request_id:id,private:"never returned"});
    }
    const id=p.split("/").at(-1),r=receipts.get(id);assert.ok(r);assert.equal(init.method,"GET");
    return Response.json({id,model:r.slug,status:"success",cost:r.cost,result:["https://gen-api.storage.yandexcloud.net/synthetic/"+r.i]});
   }
   assert.equal(u.hostname,"gen-api.storage.yandexcloud.net");assert.equal(init.method,"GET");assert.equal(init.headers.Range,"bytes=0-63");assert.equal(init.headers.Authorization,undefined);
   const i=Number(p.split("/").at(-1));return new Response(Uint8Array.from(i===0?[137,80,78,71,13,10,26,10,0,0,0,0]:i===1?[73,68,51,0,0,0,0,0,0,0,0,0]:[0,0,0,24,102,116,121,112,0,0,0,0]),{status:206});
 }});
 const res=await Promise.all([request(h),request(h)]);
 assert.deepEqual(res.map(r=>r.status).sort(),[200,409]);const out=await res.find(r=>r.status===200).json();
 assert.equal(out.planned,44.65);assert.equal(out.observedBalanceDelta,44.65);assert.equal(out.results.length,4);assert.equal(paid.length,4);
 assert.ok(out.results.every(x=>x.status==="processing"&&x.requestId));
 const poll=await request(h,"status"),status=await poll.json();assert.equal(poll.status,200);assert.equal(paid.length,4);
 assert.ok(status.results.every(x=>x.status==="success"&&x.byteSignature.verified));assert.equal(status.observedBalanceDelta,44.65);
 assert.ok(!JSON.stringify(status).includes("yandexcloud"));assert.ok(!JSON.stringify(status).includes(key));assert.ok(!JSON.stringify(status).includes(admin));
 assert.equal((await request(h)).status,409);assert.equal(paid.length,4);
});
