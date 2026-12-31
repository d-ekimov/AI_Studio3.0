// Local-only browser verification server; never deployed with the website.
import http from "node:http";
import { readFile } from "node:fs/promises";
import { resolve, extname } from "node:path";
const root=resolve(import.meta.dirname,"..");
const sources={"/source/index.ts":"supabase/functions/genapi/index.ts","/source/attachments.mjs":"supabase/functions/genapi/attachments.mjs"};
const types={".html":"text/html; charset=utf-8",".js":"text/javascript; charset=utf-8",".mjs":"text/javascript; charset=utf-8",".css":"text/css; charset=utf-8",".png":"image/png",".jpeg":"image/jpeg",".jpg":"image/jpeg",".svg":"image/svg+xml",".json":"application/json"};
const allowed=new Set(["index.html","auth.html","profile.html","app.js","genapi-client.js","genapi-media.js","ai-workflows.js","chat-attachments.js","research-client.js","enhancements.js","styles.css","enhancements.css","manifest.json","service-worker.js","web-text-model-routing.mjs","web-text-catalog-preview.mjs","native-multi-041-web-ui.mjs","native-multi-041-web-transport.mjs","shared-native-multi-client.mjs","tests/native-multi-041-fixture.mjs","workspace-only-web-transport.mjs","shared-workspace-client.mjs"]);
http.createServer(async(req,res)=>{
 try{
  const pathname=decodeURIComponent(new URL(req.url,"http://localhost").pathname);
  if(sources[pathname]){res.setHeader("Content-Type","text/plain; charset=utf-8");res.setHeader("Cache-Control","no-store");res.end(await readFile(resolve(root,sources[pathname])));return;}
  if(pathname==="/__mock__/sdk.js"){res.setHeader("Content-Type","text/javascript");res.end(await readFile(resolve(root,"tests/combined-workspace-native-sdk.js")));return;}
  if(pathname==="/__mock_native__/native-multi-041-sdk.js"){res.setHeader("Content-Type","text/javascript");res.end(await readFile(resolve(root,"tests/browser-native-multi-041-sdk.js")));return;}
  const native=pathname.startsWith("/__mock_native__/"),mock=native||pathname.startsWith("/__mock__/");const relative=pathname.replace(/^\/__mock(?:_native)?__\//,"").replace(/^\//,"")||"index.html";
  if(!allowed.has(relative)&&!/^images\/(logos|podpiska)\/[\w.-]+$/.test(relative)&&relative!=="icons/icon.svg")throw new Error("not found");
  let data=await readFile(resolve(root,relative));
  if(mock&&relative==="index.html"){let html=data.toString().replace('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2','/__mock__/sdk.js').replace('<script src="enhancements.js"></script>','');if(native)html=html.replace('<script src="/__mock__/sdk.js"></script>','<script src="/__mock__/sdk.js"></script><script src="/__mock_native__/native-multi-041-sdk.js"></script>');data=Buffer.from(html);}
  if(native&&relative==="app.js"&&req.headers.cookie?.includes("multi-fixture=enabled")){const body=data.toString(),anchor="const NATIVE_MULTI_041_WEB_ENABLED=false;";if(body.split(anchor).length!==2)throw Error("fixture flag drift");const owners="const NATIVE_MULTI_041_WEB_OWNERS=Object.freeze([]);";if(body.split(owners).length!==2)throw Error("fixture owner drift");data=Buffer.from(body.replace(anchor,"const NATIVE_MULTI_041_WEB_ENABLED=true;").replace(owners,"const NATIVE_MULTI_041_WEB_OWNERS=Object.freeze([\"11111111-1111-4111-8111-111111111111\"]);"));}
  if(native&&relative==="app.js"&&req.headers.cookie?.includes("workspace-fixture=enabled")){const body=data.toString(),flag="const WORKSPACE_ONLY_WEB_ENABLED=false;",owners="const WORKSPACE_ONLY_WEB_OWNERS=Object.freeze([]);";if(body.split(flag).length!==2||body.split(owners).length!==2)throw Error("workspace fixture drift");data=Buffer.from(body.replace(flag,"const WORKSPACE_ONLY_WEB_ENABLED=true;").replace(owners,"const WORKSPACE_ONLY_WEB_OWNERS=Object.freeze([\"11111111-1111-4111-8111-111111111111\"]);"));}
  res.setHeader("Content-Type",types[extname(relative)]||"application/octet-stream");res.setHeader("Cache-Control","no-store");res.end(data);
 }catch{res.statusCode=404;res.end("Not found");}
}).listen(4173,"127.0.0.1",()=>console.log("Local test server: http://127.0.0.1:4173/__mock__/index.html"));
