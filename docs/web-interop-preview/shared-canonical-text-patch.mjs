// Patch exact deployed-source anchors without storing or publishing that source.
export function patchCanonicalTextTurn(source) {
 const replaceOnce=(text,old,next)=>{if(text.split(old).length!==2)throw Error("gateway_source_mismatch");return text.replace(old,()=>next);};
 const rateStart='      const minute = Math.floor(now() / 60000);';
 const rateEnd='      inFlight.set(user.id, (inFlight.get(user.id) || 0) + 1); runningUser = user.id;';
 if(source.split(rateStart).length!==2||source.split(rateEnd).length!==2)throw Error("gateway_rate_limit_mismatch");
 const a=source.indexOf(rateStart),b=source.indexOf(rateEnd)+rateEnd.length;
 if(b<=a)throw Error("gateway_rate_limit_mismatch");
 const rate=source.slice(a,b);
 let result=replaceOnce(source,'import { textCatalog, resolveTextModel, validPilotResponse, CHAT_LENGTH_LIMITS } from "./text-catalog.mjs";',
 'import { textCatalog, resolveTextModel, validPilotResponse, CHAT_LENGTH_LIMITS } from "./text-catalog.mjs";\nimport { canonicalTextTurn, createSharedTurnStore, SharedTurnError } from "./shared-canonical-text-gate.mjs";');
 const anchor='      if (body.action === "catalog") return json(200, textCatalog(env, user.id));';
 const insert=anchor+"\n      if(body.action===\"shared-chat-turn\"){\n        try{\n          const store=createSharedTurnStore({supabaseUrl,anonKey:supabaseKey,authorization,serviceKey:env(\"SUPABASE_SERVICE_ROLE_KEY\"),fetcher});\n          const value=await canonicalTextTurn({body,user,authorization,store,\n            beforeClaim:()=>{\n"+rate+"\n            },\n            selectModel:(key,length)=>{const entry=resolveTextModel(key,env,user.id);if(!entry||entry.unavailable||!Object.hasOwn(CHAT_LENGTH_LIMITS,length))return null;return {id:entry.id,alias:entry.alias,slug:entry.alias?MODELS[entry.alias]:entry.route,limit:CHAT_LENGTH_LIMITS[length]};},\n            makePayload:async(messages,model)=>{let clean=validateMessages(messages);if(clean.some(m=>m.attachments?.length)){if(!model.alias)throw new GatewayError(400,\"Для этой модели вложения недоступны.\");clean=await hydrateAttachments(clean,model.alias,{userId:user.id,supabaseUrl,supabaseKey,authorization,fetcher,tools:attachmentTools});}return {model:model.slug,messages:clean,...chatCompletionLimit(model.id,model.limit),stream:false};},\n            runProvider:async(payload,model)=>{const result=await provider(\"chat\",apiKey,payload);if(!model.alias&&!validPilotResponse(result,model.slug))throw new GatewayError(502,\"Неподтверждённый ответ модели.\");const content=result.choices?.[0]?.message?.content;return typeof content===\"string\"?content:Array.isArray(content)?content.map(p=>p.text||\"\").join(\"\"):\"\";}\n          });\n          return json(200,value);\n        }catch(error){if(error instanceof SharedTurnError)throw new GatewayError(error.status,error.message);throw error;}\n      }";
 return replaceOnce(result,anchor,insert);
}
