// Apply only to an authorized checkout of exact deployed v29 source; refuses changed anchors.
export function patchLegacyDispatch(source) {
 const replaceOnce=(text,old,next)=>{if(text.split(old).length!==2)throw Error("gateway_source_mismatch");return text.replace(old,()=>next);};
 let result=replaceOnce(source,'import { postGenapiChat } from "../_shared/genapi-transport.mjs";','import { postGenapiChat } from "../_shared/genapi-transport.mjs";\nimport { legacyDispatchStore, withLegacyDispatch, LegacyDispatchUnavailable } from "./shared-legacy-dispatch-gate.mjs";');
 result=replaceOnce(result,'      if (body.action === "chat" && body.researchId) {','      const dispatchLegacy = async () => {\n      if (body.action === "chat" && body.researchId) {');
 const tail='      return json(200, { requestId, ticket: await ticket(apiKey, user.id, requestId, body.model), model: body.model });\n    } catch (error) {';
 const updated='      return json(200, { requestId, ticket: await ticket(apiKey, user.id, requestId, body.model), model: body.model });\n      };\n      if (body.action !== "chat") return await dispatchLegacy();\n      try {\n        return await withLegacyDispatch({owner:user.id,store:legacyDispatchStore({supabaseUrl,serviceKey:env("SUPABASE_SERVICE_ROLE_KEY"),fetcher}),dispatch:dispatchLegacy,onUnconfirmed:()=>console.warn("legacy_dispatch_receipt_unconfirmed")});\n      } catch(error) {\n        if(error instanceof LegacyDispatchUnavailable)throw new GatewayError(error.status,error.message);\n        throw error;\n      }\n    } catch (error) {';
 return replaceOnce(result,tail,updated);
}
