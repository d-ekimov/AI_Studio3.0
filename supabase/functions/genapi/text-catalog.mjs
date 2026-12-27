// Versioned product IDs are independent of any upstream model key. Keep these records server-side.
// Pilot routes are an exact immutable allowlist; unverified variants have no route.
export const CATALOG_VERSION = 1;
export const CHAT_LENGTH_LIMITS=Object.freeze({short:512,medium:1024,long:2048});
const records = Object.freeze([
  { id: "gpt-6-sol", family: "openai", name: "GPT-6 Sol", contextTokens: 1050000, maxOutputTokens: 128000, legacy: "chatgpt" },
  { id: "gpt-5-6-sol", family: "openai", name: "GPT-5.6 Sol", contextTokens: 1000000, maxOutputTokens: 128000, route: "gpt-5-6-sol" },
  { id: "gpt-5-6-luna", family: "openai", name: "GPT-5.6 Luna", contextTokens: 1000000, maxOutputTokens: 128000, route: "gpt-5-6-luna" },
  { id: "gpt-5-6-terra", family: "openai", name: "GPT-5.6 Terra", contextTokens: 1000000, maxOutputTokens: 128000, route: "gpt-5-6-terra" },
  { id: "gpt-4-1-mini", family: "openai", name: "GPT-4.1 mini", contextTokens: 1050000, maxOutputTokens: 4096, route: "gpt-4.1-mini" },
  { id: "deepseek-v4-1-flash", family: "deepseek", name: "DeepSeek V4.1 Flash", contextTokens: 1048576, maxOutputTokens: 384000, legacy: "deepseek" },
  { id: "deepseek-v3-2", family: "deepseek", name: "DeepSeek V3.2", contextTokens: 128000, maxOutputTokens: 8000, route: "deepseek-chat" },
  { id: "deepseek-v3", family: "deepseek", name: "DeepSeek V3", contextTokens: 64000, maxOutputTokens: 16000, route: "deepseek-v3" },
  { id: "gemini-3-7-flash", family: "gemini", name: "Gemini 3.7 Flash", contextTokens: 1000000, maxOutputTokens: 65000, legacy: "gemini" },
  { id: "gemini-3-8-flash", family: "gemini", name: "Gemini 3.8 Flash", contextTokens: 1000000, maxOutputTokens: 65000, route: "gemini-3-8-flash" },
  { id: "gemini-2-5-flash-lite", family: "gemini", name: "Gemini 2.5 Flash-Lite", contextTokens: 1048576, maxOutputTokens: 8192, route: "gemini-2-5-flash-lite" },
  { id: "grok-4-7", family: "grok", name: "Grok 4.7", contextTokens: 500000, maxOutputTokens: 500000, route: "grok-4-7" },
  { id: "grok-4-1", family: "grok", name: "Grok 4.1", contextTokens: null, maxOutputTokens: 32000, route: "grok-4-1" },
  { id: "grok-4", family: "grok", name: "Grok 4", contextTokens: 131072, maxOutputTokens: null, route: "grok-4" },
  { id: "grok-4-3", family: "grok", name: "Grok 4.3", contextTokens: 1000000, maxOutputTokens: 500000, route: "grok-4-3" },
].map(Object.freeze));

function enabled(entry, env, userId) {
  // A malformed or absent setting never grants access; names are stable product IDs, not routes.
  return !!entry.route && typeof userId === "string" && userId.length > 0 &&
    (env("GENAPI_TEXT_PILOT_USER_IDS") || "").split(",").some(value => value.trim() === userId) &&
    (env("GENAPI_TEXT_PILOT_MODELS") || "").split(",").some(value => value.trim() === entry.id);
}

export function textCatalog(env, userId) {
  return { catalogVersion: CATALOG_VERSION, chatLengthLimits: CHAT_LENGTH_LIMITS, models: records.map(entry => {
    const { id, family, name, contextTokens, maxOutputTokens } = entry;
    const available = !!entry.legacy || enabled(entry, env, userId);
    return { id, family, name, contextTokens, maxOutputTokens, available,
      reason: available ? null : entry.route ? "pilot_disabled" : "unverified_route",
      pricing: null };
  }) };
}

export function resolveTextModel(key, env, userId) {
  if (typeof key !== "string") return null;
  // Retired historical ID remains explicitly unavailable; never map it to Grok 4.3.
  if (key === "grok-3" || key === "gemini-2-5-flash") return {id:key,unavailable:true};
  const entry = records.find(entry => entry.id === key || entry.legacy === key);
  if (!entry) return null;
  if (entry.legacy) return { id: entry.id, alias: entry.legacy };
  return enabled(entry, env, userId) ? { id: entry.id, route: entry.route } : { id: entry.id, unavailable: true };
}

// Public proxy /v1/models lists these exact route IDs. Its native catalog lists
// the corresponding version spellings. Accept only the same known variant,
// never a related Pro, non-reasoning, generic family or different model.
const responseAliases=Object.freeze({
 "grok-4-3":["grok-4.3"],
 "gemini-2-5-flash-lite":["gemini-2.5-flash-lite"],
 "gpt-5-6-sol":["gpt-5.6-sol"],
 "gpt-5-6-luna":["gpt-5.6-luna"],
 "gpt-5-6-terra":["gpt-5.6-terra"],
 "grok-4-7":["grok-4.7"],
 // Owner approved the documented standard route after the exact subversion returned 404.
 "grok-4-1":["grok-4.1-fast-reasoning","grok-4-1-fast-reasoning"],
});
export function correctedModelMatches(reported,route,family){
 const aliases=responseAliases[route];
 if(!aliases)return false;
 const expectedFamily=route.startsWith("gpt-")?"openai":route.startsWith("gemini-")?"gemini":"grok";
 if(family!==undefined&&family!==expectedFamily)return false;
 return [route,...aliases].some(id=>reported===id||reported===expectedFamily+"/"+id);
}
// Strictly validate newly piloted models only, without modifying legacy compatibility.
export function validPilotResponse(result, route) {
  if (!result || typeof result !== "object" || (result.model !== route && !correctedModelMatches(result.model,route)) ||
      !Array.isArray(result.choices) || result.choices.length !== 1) return false;
  const message = result.choices[0]?.message;
  if (!message || typeof message !== "object" || message.tool_calls != null || message.function_call != null) return false;
  return typeof message.content === "string" ||
    Array.isArray(message.content) && message.content.length > 0 &&
      message.content.every(part => part && typeof part === "object" && part.type === "text" && typeof part.text === "string");
}
