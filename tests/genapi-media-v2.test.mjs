import test from "node:test";
import assert from "node:assert/strict";
import {createHandler} from "../supabase/functions/genapi/index.ts";
const origin="https://studio.example";
const token=`header.${Buffer.from(JSON.stringify({aal:"aal1"})).toString("base64url")}.signature`;
const reply=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json"}});
const image=(id="img",overrides={})=>({id,ownerId:"user-a",public:true,noRedirect:true,kind:"image",mime:"image/png",bytes:1000,url:`https://media.example.com/${id}.png`,...overrides});
const video=(id="vid",overrides={})=>({id,ownerId:"user-a",public:true,noRedirect:true,kind:"video",mime:"video/mp4",bytes:2000,url:`https://media.example.com/${id}.mp4`,duration:5,resolution:"360p",...overrides});
const mockPolicy={enabled:true,voiceCatalog:[{id:"fixture",label:"Тестовый голос",value:"Fixture Voice"}],publicAssetHosts:["media.example.com"],resolvePublicAsset:async({id,kind})=>kind==="image"?image(id):video(id)};
const textVideo={action:"media-v2",model:"video",mode:"text",prompt:"A calm scene",duration:3};
const audio={action:"media-v2",model:"audio",prompt:"Привет",voiceId:"fixture"};
function fixture({policy=mockPolicy,userId="user-a",provider,clock={value:100000}}={}){
  const values={GENAPI_API_KEY:"fake-secret",GENAPI_ALLOWED_USER_IDS:userId,GENAPI_ALLOWED_ORIGINS:origin,SUPABASE_URL:"https://project.supabase.co",SUPABASE_ANON_KEY:"fake-public"};
  const calls=[];
  const fetcher=async(url,init)=>{
    if(url.endsWith("/auth/v1/user"))return reply({id:userId,factors:[]});
    calls.push({url,method:init.method,body:init.body?JSON.parse(init.body):undefined,redirect:init.redirect});
    if(provider)return provider(url,init);
    if(url.includes("/request/get/"))return reply({id:123,status:"success",cost:"21.25",result:["https://cdn.example.com/result.mp4?signature=valid"]});
    return reply({request_id:123,model:url.split("/").at(-1),status:"processing"});
  };
  const handler=createHandler({env:k=>values[k],fetcher,now:()=>clock.value,...(policy===null?{}:{mediaV2Policy:policy})});
  const request=async(body,auth=true)=>{
    const h={"Content-Type":"application/json",Origin:origin};if(auth)h.Authorization="Bearer "+token;
    const r=await handler(new Request("https://project.supabase.co/functions/v1/genapi",{method:"POST",headers:h,body:JSON.stringify(body)}));
    return {status:r.status,body:await r.json()};
  };
  return {request,calls,clock};
}
test("default deployment: media v2 catalog is truthful and generation fails closed",async()=>{
  const f=fixture({policy:null});
  const cat=await f.request({action:"media-catalog-v2"});
  assert.equal(cat.status,200);assert.equal(cat.body.enabled,false);
  assert.equal(cat.body.video.model,"gemini-omni-flash-1-2");
  assert.ok(cat.body.video.modes.every(m=>!m.available));
  assert.deepEqual(cat.body.audio.voices,[]);
  assert.deepEqual(cat.body.video.pendingResolutions,[]);
  assert.ok(cat.body.video.resolutions.includes("4k"));
  assert.ok(!cat.body.video.resolutions.includes("4K"));
  for(const body of [textVideo,audio])assert.equal((await f.request(body)).status,403);
  assert.equal((await f.request({action:"media-catalog-v2"},false)).status,401);
  assert.equal(f.calls.length,0);
});
test("legacy health, media routes and parameters remain unchanged",async()=>{
  const f=fixture();
  const health=await f.request({action:"health"});
  assert.equal(health.body.models.video,"runway-gen-4-aleph");
  assert.equal(health.body.models.audio,"eleven-v4");
  const started=await f.request({action:"media",model:"video",prompt:"edit",videoUrl:"https://old.example/video.mp4"});
  assert.equal(started.status,200);
  assert.deepEqual(f.calls[0].body,{promptText:"edit",videoUri:"https://old.example/video.mp4",model:"gen4_aleph",ratio:"1280:720"});
  assert.equal((await f.request({action:"status",ticket:started.body.ticket})).status,200);
  assert.equal((await f.request({action:"media-status-v2",ticket:started.body.ticket})).status,403);
  const oldVoice=await f.request({action:"media",model:"audio",prompt:"Привет"});
  assert.equal(oldVoice.status,200);
  assert.equal(f.calls.at(-1).body.voice,"Alice");
  const oldImage=await f.request({action:"media",model:"image",prompt:"cat"});
  assert.equal(oldImage.status,200);
  assert.deepEqual(f.calls.at(-1).body,{prompt:"cat",model:"flash",width:1024,height:1024,enable_safey_checker:true});
});
test("video text generation maps exact gateway endpoint and a bounded explicit schema",async()=>{
  const f=fixture();
  const r=await f.request(textVideo);
  assert.equal(r.status,200);assert.equal(r.body.modelId,"gemini-omni-flash-1-2");
  assert.equal(r.body.version,2);assert.equal(r.body.mode,"text");
  assert.deepEqual(f.calls,[{url:"https://api.gen-api.ru/api/v1/networks/gemini-omni-flash-1-2",method:"POST",body:{resolution:"360p",is_sync:false,prompt:"A calm scene",duration:3,aspect_ratio:"16:9"},redirect:"error"}]);
});
test("public asset modes map six operation contracts without unsupported mode or callback fields",async()=>{
  const cases=[
    [{mode:"image",prompt:"animate",duration:15,imageId:"img",endImageId:"end"},{prompt:"animate",duration:15,image_urls:["https://media.example.com/img.png"],end_image_url:"https://media.example.com/end.png"}],
    [{mode:"reference",prompt:"reference",duration:10,imageIds:["img"],videoIds:["vid"],aspectRatio:"9:16"},{prompt:"reference",duration:10,aspect_ratio:"9:16",image_urls:["https://media.example.com/img.png"],reference_video_urls:["https://media.example.com/vid.mp4"]}],
    [{mode:"edit",prompt:"change background",videoId:"vid"},{prompt:"change background",video_url:"https://media.example.com/vid.mp4"}],
    [{mode:"extend",prompt:"continue",duration:10,videoId:"vid"},{prompt:"continue",duration:10,video_url:"https://media.example.com/vid.mp4"}],
    [{mode:"upscale",resolution:"720p",videoId:"vid"},{video_url:"https://media.example.com/vid.mp4"}]
  ];
  for(const [body,payload] of cases){
    const f=fixture();
    const r=await f.request({action:"media-v2",model:"video",...body});
    assert.equal(r.status,200,r.body.error);
    assert.deepEqual(f.calls[0].body,{resolution:body.resolution??"360p",is_sync:false,...payload});
    assert.equal(r.body.mode,body.mode);
  }
});
test("no asset resolver, no allowlist, no raw links, no private or unowned assets",async()=>{
  for(const policy of [{enabled:true},{...mockPolicy,publicAssetHosts:[]}]){
    const f=fixture({policy});const r=await f.request({action:"media-v2",model:"video",mode:"edit",prompt:"edit",videoId:"vid"});
    assert.equal(r.status,403);assert.equal(f.calls.length,0);
  }
  for(const body of [
    {...textVideo,videoUrl:"https://media.example.com/vid.mp4"},
    {action:"media-v2",model:"video",mode:"edit",prompt:"edit",videoId:"https://media.example.com/vid.mp4"},
    {action:"media-v2",model:"video",mode:"edit",prompt:"edit",videoId:"https://user:pass@media.example.com/vid.mp4"}
  ]){
    const f=fixture();assert.equal((await f.request(body)).status,400);assert.equal(f.calls.length,0);
  }
  for(const changes of [
    {ownerId:"user-b"},{public:false},{noRedirect:false},{id:"other"},{kind:"image"},{mime:"text/html"},{bytes:26*1024*1024},{bytes:0},{duration:16},{duration:NaN},
    {url:"https://other.example.com/vid.mp4"},{url:"http://media.example.com/vid.mp4"},{url:"https://media.example.com:444/vid.mp4"},
    {url:"https://media.example.com/vid.mp4?token=credential"},{url:"https://media.example.com/vid.mp4#secret"},
    {url:"https://username:password@media.example.com/vid.mp4"},{url:"https://media.example.com/private%2fvid.mp4"},
    {url:"https://media.example.com/a/../vid.mp4"},{url:"https://media.example.com/vid.exe"},
    {url:"https://127.0.0.1/vid.mp4"},{url:"https://[::1]/vid.mp4"},{url:"https://storage.local/vid.mp4"}
  ]){
    const altered=video("vid",changes);
    const f=fixture({policy:{...mockPolicy,publicAssetHosts:["media.example.com","127.0.0.1","storage.local"],resolvePublicAsset:async()=>altered}});
    const r=await f.request({action:"media-v2",model:"video",mode:"edit",prompt:"edit",videoId:"vid"});
    assert.ok([400,403].includes(r.status),JSON.stringify(changes));assert.equal(f.calls.length,0);
  }
});
test("rejects ambiguous operations, unsupported ranges, untrusted provider fields and inputs before spending",async()=>{
  const base={action:"media-v2",model:"video"};
  const invalid=[
    {...textVideo,duration:2},{...textVideo,duration:16},{...textVideo,duration:"3"},{...textVideo,aspectRatio:"1:1"},
    {...textVideo,resolution:"480p"},{...textVideo,resolution:"4K"},{...textVideo,callback_url:"https://evil.example"},{...textVideo,endpoint:"https://evil.example"},
    {...textVideo,model:"runway-gen-4-aleph"},{...textVideo,mode:"unknown"},{...textVideo,prompt:""},
    {...base,mode:"edit",prompt:"edit",videoId:"vid",duration:5},
    {...base,mode:"extend",prompt:"extend",duration:11,videoId:"vid"},
    {...base,mode:"upscale",resolution:"720p",videoId:"vid",prompt:"upscale"},
    {...base,mode:"upscale",resolution:"360p",videoId:"vid"},
    {...base,mode:"reference",duration:3,prompt:"ref",imageIds:[]},
    {...base,mode:"reference",duration:3,prompt:"ref",imageIds:["img","img"]},
    {...base,mode:"reference",duration:3,prompt:"ref",imageIds:Array.from({length:11},(_,i)=>"i"+i)},
    {...base,mode:"reference",duration:3,prompt:"ref",videoIds:["a","b","c","d"]}
  ];
  for(const body of invalid){
    const f=fixture();const r=await f.request(body);assert.equal(r.status,400,JSON.stringify(body));assert.equal(f.calls.length,0);
  }
});
test("voice catalog uses only verified server values and no Alice or fallback",async()=>{
  const noVoices=fixture({policy:{enabled:true,voiceCatalog:[]}});
  assert.equal((await noVoices.request(audio)).status,403);assert.equal(noVoices.calls.length,0);
  const f=fixture({policy:{...mockPolicy,voiceCatalog:[...mockPolicy.voiceCatalog,{id:"old",label:"Alice",value:"Alice"}]}});
  const catalog=await f.request({action:"media-catalog-v2"});
  assert.deepEqual(catalog.body.audio.voices,[{id:"fixture",label:"Тестовый голос"}]);
  for(const body of [{...audio,voiceId:"Alice"},{...audio,voiceId:"unknown"},{...audio,voiceId:undefined},{...audio,voiceId:"old"}]){
    assert.equal((await f.request(body)).status,403);
  }
  assert.equal(f.calls.length,0);
  const r=await f.request(audio);
  assert.equal(r.status,200);
  assert.equal(f.calls[0].url,"https://api.gen-api.ru/api/v1/networks/eleven-v4");
  assert.deepEqual(f.calls[0].body,{text:"Привет",voice:"Fixture Voice",turbo:true,language_code:"ru",output_format:"mp3_44100_128"});
  for(const body of [{...audio,voice:"Alice"},{...audio,voice_id:"secret"},{...audio,speed:2},{...audio,stability:1.1},{...audio,similarityBoost:-1},{...audio,turbo:"true"},{...audio,outputFormat:"wav"},{...audio,languageCode:"zz"},{...audio,prompt:"x".repeat(3001)}]){
    const fx=fixture();assert.equal((await fx.request(body)).status,400);assert.equal(fx.calls.length,0);
  }
  const ff=fixture();
  assert.equal((await ff.request({...audio,turbo:false,stability:0.5,similarityBoost:0.75})).status,200);
  assert.deepEqual(ff.calls[0].body,{text:"Привет",voice:"Fixture Voice",turbo:false,language_code:"ru",output_format:"mp3_44100_128",stability:0.5,similarity_boost:0.75});
});
test("v2 result restore binds exact request and user, uses a separate ticket domain and survives disabled generation",async()=>{
  const f=fixture();
  const started=await f.request(textVideo);
  const ticket=started.body.ticket;
  assert.equal((await f.request({action:"status",ticket})).status,403);
  assert.equal((await f.request({action:"media-status-v2",ticket:ticket+"x"})).status,403);
  const other=fixture({userId:"user-b"});assert.equal((await other.request({action:"media-status-v2",ticket})).status,403);
  assert.equal(other.calls.length,0);
  const disabled=fixture({policy:null});
  const restored=await disabled.request({action:"media-status-v2",ticket});
  assert.equal(restored.status,200);assert.equal(restored.body.status,"success");assert.equal(restored.body.reportedCost,"21.25");
  assert.equal(restored.body.billingStatus,"unreconciled");
  assert.deepEqual(restored.body.urls,["https://cdn.example.com/result.mp4?signature=valid"]);
  assert.deepEqual(disabled.calls,[{url:"https://api.gen-api.ru/api/v1/request/get/123",method:"GET",body:undefined,redirect:"error"}]);
  f.clock.value+=24*60*60*1000;
  assert.equal((await f.request({action:"media-status-v2",ticket})).status,403);
});
test("reject unconfirmed model/id, never retry, sanitize error/unknown/unsafe output and preserve reported cost",async()=>{
  for(const result of [{request_id:123,model:"runway-gen-4-aleph"},{request_id:"no-id",model:"gemini-omni-flash-1-2"},{request_id:123}]){
    const f=fixture({provider:()=>reply(result)});
    assert.equal((await f.request(textVideo)).status,502);assert.equal(f.calls.length,1);
  }
  for(const [raw,wanted] of [
    [{id:123,status:"error",cost:9,result:["https://cdn.example.com/private.mp4"]},{status:"error",urls:[],reportedCost:9}],
    [{id:123,status:"processing",cost:0},{status:"processing",urls:[],reportedCost:0}],
    [{id:123,status:"mystery",cost:null},{status:"unknown",urls:[],reportedCost:null}],
    [{id:123,status:"success",cost:-1,result:["https://127.0.0.1/a","https://a.internal/a","https://user:pass@cdn.example.com/a","https://cdn.example.com/a?token=fake-secret","http://cdn.example.com/a"]},{status:"unknown",urls:[],reportedCost:null}]
  ]){
    const f=fixture({provider:url=>url.includes("request/get")?reply(raw):reply({request_id:123,model:"gemini-omni-flash-1-2"})});
    const started=await f.request(textVideo);
    const r=await f.request({action:"media-status-v2",ticket:started.body.ticket});
    assert.equal(r.status,200);for(const [k,v] of Object.entries(wanted))assert.deepEqual(r.body[k],v);
    assert.equal(r.body.billingStatus,"unreconciled");assert.equal(f.calls.length,2);
  }
  const f=fixture({provider:()=>reply({error:"fake-secret",errors_validation:{duration:["fake-secret"],unknown:["fake-secret"]}},422)});
  const result=await f.request(textVideo);
  assert.equal(result.status,422);assert.match(result.body.error,/duration/);assert.doesNotMatch(result.body.error,/fake-secret|unknown/);assert.equal(f.calls.length,1);
});

test("status rejects mismatched upstream id or model with no content leakage",async()=>{
  for(const raw of [{id:124,status:"success",result:["https://cdn.example.com/secret.mp4"]},{id:123,model:"runway-gen-4-aleph",status:"success",result:["https://cdn.example.com/secret.mp4"]}]){
    const f=fixture({provider:url=>url.includes("request/get")?reply(raw):reply({request_id:123,model:"gemini-omni-flash-1-2"})});
    const started=await f.request(textVideo);
    const restored=await f.request({action:"media-status-v2",ticket:started.body.ticket});
    assert.equal(restored.status,502);assert.doesNotMatch(JSON.stringify(restored.body),/secret.mp4/);assert.equal(f.calls.length,2);
  }
});

test("public metadata exact lowercase 4k is forwarded without guessing",async()=>{
 const f=fixture();const r=await f.request({...textVideo,resolution:"4k"});
 assert.equal(r.status,200);assert.equal(f.calls[0].body.resolution,"4k");
 const cat=await f.request({action:"media-catalog-v2"});assert.equal(cat.body.video.rates.generation["4k"],61);
});
