// One-shot, unauthenticated public GenAPI catalog metadata probe.
// https://gen-api.ru/docs/mcp explicitly says these two tools need no key.
// Never call account, balance, generation or status tools. No user data, key,
// prompts, uploads, environment secrets or credentials are read or sent.
const endpoint="https://mcp.gen-api.ru/mcp";
let session=null,protocol="2025-03-26",counter=0;
const allowedMethods=new Set(["initialize","notifications/initialized","tools/list","tools/call"]);
const allowedTools=new Set(["get_model_parameters","get_model_details"]);
const allowedModels=["eleven-v4"];
async function rpc(method,params,notify=false) {
 if(!allowedMethods.has(method)||method==="tools/call"&&!allowedTools.has(params?.name))throw Error("Non-allowlisted MCP operation");
 const id=notify?undefined:++counter;
 const headers={"Content-Type":"application/json","Accept":"application/json, text/event-stream"};
 if(session)headers["Mcp-Session-Id"]=session;
 if(method!=="initialize")headers["MCP-Protocol-Version"]=protocol;
 const response=await fetch(endpoint,{method:"POST",headers,redirect:"error",signal:AbortSignal.timeout(15000),body:JSON.stringify({jsonrpc:"2.0",method,params,...(notify?{}:{id})})});
 if(!response.ok)throw Error("Public MCP HTTP "+response.status+" for "+method);
 const nextSession=response.headers.get("mcp-session-id");if(nextSession)session=nextSession;
 if(notify){await response.body?.cancel();return null;}
 if(!response.body)throw Error("Empty public MCP response");
 const reader=response.body.getReader(),decoder=new TextDecoder();let raw="",bytes=0,result;
 try {
  for(;;){
   const {done,value}=await reader.read();
   if(done){raw+=decoder.decode();break;}
   bytes+=value.length;if(bytes>2*1024*1024)throw Error("Metadata exceeds bounded response size");
   raw+=decoder.decode(value,{stream:true});
   if(response.headers.get("content-type")?.includes("text/event-stream")){
    for(const block of raw.split(/\r?\n\r?\n/)){
     const lines=block.split(/\r?\n/).filter(line=>line.startsWith("data:")).map(line=>line.slice(5).trimStart());
     if(lines.length){try{const envelope=JSON.parse(lines.join("\n"));if(envelope.id===id){result=envelope;break;}}catch{}}
    }
    if(result){await reader.cancel();break;}
   }
  }
 }finally{reader.releaseLock();}
 if(!result){try{result=JSON.parse(raw);}catch{throw Error("Unsupported public MCP response format");}}
 if(result.id!==id||result.error||!Object.hasOwn(result,"result"))throw Error("Public MCP returned no accepted result for "+method);
 return result.result;
}
const wanted=new Set(["voice","resolution","duration","aspect_ratio","model","width","height","image_urls","end_image_url","reference_video_urls","video_url","output_format","language_code","turbo","stability","similarity_boost","colors","background_color","enable_safey_checker"]);
const metadataKeys=new Set(["name","key","parameter","field","api_name","apiName","parameter_name","parameterName","field_name","fieldName","code","slug","id","type","required","default","default_value","description","title","label","value","enum","options","choices","values","allowed_values","allowedValues","possible_values","possibleValues","variants","available_values","availableValues","valid_values","validValues","enumValues","enum_values","data","list","select","items","minimum","maximum","min","max","min_value","max_value","max_size","max_items","min_items","minLength","maxLength","minItems","maxItems","multipleOf","format","schema","constraints","items","extensions","variants","format_extensions","supported_formats","condition","conditions","dependsOn","depends_on","show_if","visible_if","custom","custom_field","customField","custom_placeholder","placeholder","pattern"]);
function clean(value,depth=0){
 if(depth>4)return null;
 if(typeof value==="string")return value.replace(/https?:\/\/[^\s]+/g,"[url]").slice(0,600);
 if(typeof value==="number"||typeof value==="boolean"||value===null)return value;
 if(Array.isArray(value))return value.slice(0,200).map(x=>clean(x,depth+1));
 if(value&&typeof value==="object")return Object.fromEntries(Object.entries(value).filter(([k])=>metadataKeys.has(k)).map(([k,v])=>[k,["enum","options","choices","values","allowed_values","allowedValues","possible_values","possibleValues","available_values","availableValues","valid_values","validValues","enumValues","enum_values"].includes(k)&&v&&typeof v==="object"&&!Array.isArray(v)?Object.fromEntries(Object.entries(v).slice(0,200).map(([a,b])=>[a.slice(0,160),clean(b,depth+1)])):clean(v,depth+1)]));
 return null;
}
function collect(root){
 const out=[];let nodes=0;
 function visit(value,depth){
  if(depth>10||++nodes>30000||value===null||typeof value!=="object")return;
  if(Array.isArray(value)){for(const child of value)visit(child,depth+1);return;}
  for(const [name,field] of Object.entries(value)){
   if(typeof field==="string"&&wanted.has(field)){out.push({field,metadata:clean(value)});break;}
  }
  for(const [key,child] of Object.entries(value)){
   if(wanted.has(key))out.push({field:key,metadata:clean(child)});
   if(typeof child==="object")visit(child,depth+1);
  }
 }
 visit(root,0);
 return [...new Map(out.map(x=>[JSON.stringify(x),x])).values()].slice(0,100);
}
function payloads(result) {
 const out=[];
 if(result?.structuredContent&&typeof result.structuredContent==="object")out.push(result.structuredContent);
 for(const item of Array.isArray(result?.content)?result.content:[]){
  if(item?.type!=="text"||typeof item.text!=="string")continue;
  try{out.push(JSON.parse(item.text));}catch{
   const match=item.text.match(/^\s*```(?:json)?\s*([\s\S]+?)\s*```\s*$/);
   if(match)try{out.push(JSON.parse(match[1]));}catch{}
   const first=item.text.indexOf("{"),last=item.text.lastIndexOf("}");if(first>=0&&last>first)try{out.push(JSON.parse(item.text.slice(first,last+1)));}catch{}
   if(!out.length){
    const lines=item.text.split(/\r?\n/);const selected=[];
    for(let i=0;i<lines.length;i++) if([...wanted].some(field=>new RegExp("(^|[^a-zA-Z0-9_])"+field+"([^a-zA-Z0-9_]|$)","i").test(lines[i])))selected.push(...lines.slice(i,i+5));
    if(selected.length)console.log("PUBLIC_TEXT_PARAMETERS",JSON.stringify([...new Set(selected)].slice(0,120).map(line=>line.replace(/https?:\/\/[^\s]+/g,"[url]").slice(0,1000))));
   }
  }
 }
 if(!out.length&&result&&typeof result==="object")out.push(result);
 return out;
}
try{
 const init=await rpc("initialize",{protocolVersion:protocol,capabilities:{},clientInfo:{name:"public-catalog-audit",version:"1.0.0"}});
 if(typeof init.protocolVersion==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(init.protocolVersion))protocol=init.protocolVersion;
 await rpc("notifications/initialized",{},true);
 const catalog=await rpc("tools/list",{});
 for(const name of allowedTools){
  const tool=catalog.tools?.find(x=>x?.name===name),schema=tool?.inputSchema;
  const props=schema?.properties??{},required=Array.isArray(schema?.required)?schema.required:[];
  console.log("PUBLIC_TOOL_SCHEMA",name,JSON.stringify({properties:Object.fromEntries(Object.entries(props).map(([k,v])=>[k,{type:v?.type}])),required}));
  const slugKey=["slug","model_slug","modelSlug","model_id","modelId","model"].find(k=>props[k]?.type==="string"||props[k]?.anyOf?.some(x=>x?.type==="string"));
  if(!slugKey||required.some(k=>k!==slugKey))throw Error("Metadata tool schema is not safely understood");
  for(const slug of allowedModels){
   const result=await rpc("tools/call",{name,arguments:{[slugKey]:slug}});
   if(result?.isError){console.log("PUBLIC_METADATA_UNAVAILABLE",name,slug);continue;}
   const selected=payloads(result).flatMap(collect);
   const names=[];const visitNames=(v,d=0)=>{if(d>9||v===null||typeof v!=="object")return;if(Array.isArray(v)){for(const item of v)visitNames(item,d+1);return;}if(typeof v.title==="string"&&typeof v.type==="string"){names.push({title:v.title,type:v.type,keys:Object.keys(v),conditions:clean(v)});}for(const child of Object.values(v))visitNames(child,d+1);};for(const p of payloads(result))visitNames(p);console.log("PUBLIC_PARAMETER_NAMES",name,slug,JSON.stringify(names).slice(0,40000));
   const shape=(v,depth=0)=>depth>4?typeof v:Array.isArray(v)?{array:v.length,first:shape(v[0],depth+1)}:v&&typeof v==="object"?Object.fromEntries(Object.entries(v).slice(0,35).map(([k,x])=>[k,shape(x,depth+1)])):typeof v;
   if(!selected.length)console.log("PUBLIC_METADATA_SHAPE",name,slug,JSON.stringify(payloads(result).map(x=>shape(x))).slice(0,12000));
   console.log("PUBLIC_METADATA",name,slug,JSON.stringify(selected).slice(0,45000));
  }
 }
}catch(error){
 console.error("PUBLIC_METADATA_BLOCKED",String(error.message||"Unable to read public metadata").replace(/https?:\/\/[^\s]+/g,"[url]").slice(0,200));process.exitCode=1;
}
