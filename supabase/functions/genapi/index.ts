// Provider access and research receipts stay inside this authenticated gateway.
// Kept in standard JavaScript syntax so its security paths can also run in Node tests.
import { hydrateAttachments, CAPABILITIES } from "./attachments.mjs";
import { authenticatedUser, AuthError } from "../_shared/auth.mjs";
import { postGenapiChat } from "../_shared/genapi-transport.mjs";
import { groundedChat } from "../_shared/grounded-chat.mjs";
import { textCatalog, resolveTextModel, validPilotResponse } from "./text-catalog.mjs";
import { mediaV2Catalog, mediaV2Input, MediaV2Error, MEDIA_V2_MODELS } from "./media-v2.mjs";
import { runtimePolicy, estimateMediaV2, createMediaV2Confirmations, sufficientProviderBalance } from "./media-v2-runtime.mjs";
class GatewayError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

const MODELS = Object.freeze({
  chatgpt: "gpt-6-sol",
  deepseek: "deepseek-v4-1-flash",
  gemini: "gemini-3-7-flash",
  image: "recraft-v4-1",
  video: "runway-gen-4-aleph",
  audio: "eleven-v4",
});
const encoder = new TextEncoder();
const csv = (value) => (value || "").split(",").map(v => v.trim()).filter(Boolean);
const base64url = bytes => btoa(String.fromCharCode(...bytes)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
const unbase64url = value => Uint8Array.from(atob(value.replace(/-/g, "+").replace(/_/g, "/")), c => c.charCodeAt(0));

function text(value, name, limit = 6000) {
  if (typeof value !== "string" || !value.trim() || value.length > limit) {
    throw new GatewayError(400, `Поле ${name}: требуется текст до ${limit} символов.`);
  }
  return value.trim();
}

function validateMessages(messages) {
  if (!Array.isArray(messages) || !messages.length || messages.length > 40) {
    throw new GatewayError(400, "Допускается от 1 до 40 сообщений.");
  }
  const clean = messages.map(m => {
    if (!m || !["user", "assistant"].includes(m.role)) throw new GatewayError(400, "Недопустимая роль сообщения.");
    if (m.attachments !== undefined && (!Array.isArray(m.attachments) || m.attachments.length > 4 || m.role !== "user" && m.attachments.length)) {
      throw new GatewayError(400, "Недопустимые вложения сообщения.");
    }
    return { role: m.role, content: text(m.content, "сообщение", 12000), ...(m.attachments?.length ? { attachments: m.attachments } : {}) };
  });
  if (clean.reduce((sum, m) => sum + m.content.length, 0) > 60000 || clean.at(-1).role !== "user") {
    throw new GatewayError(400, "Сократи контекст; последнее сообщение должно быть от пользователя.");
  }
  return clean;
}

function videoUrl(value) {
  let url;
  try { url = new URL(text(value, "ссылка на видео", 2048)); } catch { throw new GatewayError(400, "Укажи HTTPS-ссылку на исходное видео."); }
  // The gateway never fetches this URL itself. Disallow obvious local targets and credentials.
  if (url.protocol !== "https:" || url.username || url.password || url.port ||
      !url.hostname.includes(".") || /^[\d.]+$/.test(url.hostname) ||
      url.hostname.includes(":") || /\.(local|internal|localhost)$/.test(url.hostname)) {
    throw new GatewayError(400, "Нужна публичная HTTPS-ссылка на видео без пароля.");
  }
  return url.href;
}

function mediaInput(body) {
  const prompt = text(body.prompt, "запрос", body.model === "audio" ? 3000 : 6000);
  if (body.model === "image") return { prompt, model: "flash", width: 1024, height: 1024, enable_safey_checker: true };
  if (body.model === "video") return { promptText: prompt, videoUri: videoUrl(body.videoUrl), model: "gen4_aleph", ratio: "1280:720" };
  if (body.model === "audio") return { text: prompt, voice: "Alice", language_code: "ru", turbo: true, output_format: "mp3_44100_128" };
  throw new GatewayError(400, "Неизвестная медиа-модель.");
}

function outputUrls(data) {
  const candidates = data.result ?? data.output ?? [];
  const values = Array.isArray(candidates) ? candidates : [candidates];
  return values.map(v => typeof v === "string" ? v : v?.url).filter(v => {
    if (typeof v !== "string") return false;
    try { const u = new URL(v); return u.protocol === "https:" && !u.username && !u.password; } catch { return false; }
  }).slice(0, 8);
}

export function createHandler({ env = name => Deno.env.get(name), fetcher = fetch, now = Date.now, attachmentTools = {}, mediaV2Policy } = {}) {
  // Best-effort local throttling, NOT a durable quota or billing system.
  const confirmations=createMediaV2Confirmations(now);
  const windows = new Map();
  const inFlight = new Map();
  const keyForTickets = async secret => crypto.subtle.importKey("raw", encoder.encode(`genapi-ticket-v1:${secret}`), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
  async function ticket(secret, userId, requestId, model) {
    const payload = base64url(encoder.encode(JSON.stringify({ userId, requestId, model, expires: now() + 24 * 60 * 60 * 1000 })));
    const signature = await crypto.subtle.sign("HMAC", await keyForTickets(secret), encoder.encode(payload));
    return `${payload}.${base64url(new Uint8Array(signature))}`;
  }
  async function readTicket(secret, userId, value) {
    try {
      if (typeof value !== "string" || value.length > 2048) throw new Error();
      const [payload, signature, extra] = value.split(".");
      if (extra || !await crypto.subtle.verify("HMAC", await keyForTickets(secret), unbase64url(signature), encoder.encode(payload))) throw new Error();
      const data = JSON.parse(new TextDecoder().decode(unbase64url(payload)));
      if (data.userId !== userId || data.expires <= now() || !/^\d+$/.test(String(data.requestId)) || !["image", "video", "audio"].includes(data.model)) throw new Error();
      return data;
    } catch { throw new GatewayError(403, "Недействительный или просроченный доступ к результату."); }
  }
  // A separate signature domain prevents legacy status and new status from
  // interpreting each other's tickets. Original v1 functions above are untouched.
  const keyForMediaV2Tickets = async secret => crypto.subtle.importKey("raw", encoder.encode(`genapi-ticket-media-v2:${secret}`), { name:"HMAC", hash:"SHA-256" }, false, ["sign","verify"]);
  async function mediaV2Ticket(secret,userId,requestId,model,mode) {
    const payload=base64url(encoder.encode(JSON.stringify({version:2,userId,requestId:String(requestId),model,mode,expires:now()+24*60*60*1000})));
    const signature=await crypto.subtle.sign("HMAC",await keyForMediaV2Tickets(secret),encoder.encode(payload));
    return `${payload}.${base64url(new Uint8Array(signature))}`;
  }
  async function readMediaV2Ticket(secret,userId,value) {
    try {
      if(typeof value!=="string"||value.length>2048)throw new Error();
      const [payload,signature,extra]=value.split(".");
      if(!payload||!signature||extra!==undefined||!await crypto.subtle.verify("HMAC",await keyForMediaV2Tickets(secret),unbase64url(signature),encoder.encode(payload)))throw new Error();
      const data=JSON.parse(new TextDecoder().decode(unbase64url(payload)));
      const modes=data.model==="video"?["text","image","reference","edit","extend","upscale"]:data.model==="audio"?["turbo","standard"]:[];
      if(data.version!==2||data.userId!==userId||!Number.isFinite(data.expires)||data.expires<=now()||!/^\d{1,32}$/.test(data.requestId)||!modes.includes(data.mode))throw new Error();
      return data;
    } catch {throw new GatewayError(403,"Недействительный или просроченный доступ к результату.");}
  }
  function mediaV2ResultUrls(result, secret) {
    return outputUrls(result).filter(value => {
      if(value.includes(secret)||value.length>8192)return false;
      try {
        const u=new URL(value);
        return !u.port&&!u.hash&&/^(?:[a-z0-9-]+\.)+[a-z]{2,63}$/.test(u.hostname)&&!/(^|\.)(localhost|local|internal|lan|home|test|invalid|onion|intranet|corp|private|arpa)$/.test(u.hostname)&&
          !u.hostname.split(".").some(part=>part.startsWith("xn--"));
      }catch{return false;}
    });
  }
  async function provider(path, apiKey, body, mediaV2 = false) {
    const isChat = path === "chat";
    const response = isChat ? await postGenapiChat(apiKey, body, fetcher) : await fetcher(`https://api.gen-api.ru/api/v1/${path}`, {
      method: body === undefined ? "GET" : "POST",
      headers: { Authorization: `Bearer ${apiKey}`, Accept: "application/json", ...(body === undefined ? {} : { "Content-Type": "application/json" }) },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      signal: AbortSignal.timeout(isChat ? 90000 : 25000),
      redirect: "error",
    });
    // Never return raw upstream errors, request headers, inputs or secrets to the browser/log.
    if (!response.ok) {
      if (response.status === 422) {
        // Return only known parameter names, never upstream messages or submitted values.
        let validation;
        try { validation = (await response.json()).errors_validation; } catch {}
        const known = ["callback_url", "prompt", "model", "width", "height", "enable_safey_checker", "videoUri", "promptText", "ratio", "text", "voice", "language_code", "turbo", "output_format", "messages", "attachments", "file"];
        if(mediaV2)known.push("image_urls", "end_image_url", "reference_video_urls", "video_url", "duration", "aspect_ratio", "resolution", "is_sync", "stability", "similarity_boost");
        const fields = validation && typeof validation === "object" ? Object.keys(validation).filter(name => known.includes(name)) : [];
        throw new GatewayError(422, fields.length ? `GenAPI отклонил параметры: ${fields.join(", ")}. Проверь значения этих полей.` : "GenAPI отклонил параметры (HTTP 422). Проверь описание, исходный файл и настройки модели.");
      }
      const hints = { 401: "Проверь ключ GenAPI в Secrets Supabase.", 402: "Недостаточно средств на GenAPI.", 429: "GenAPI ограничил частоту запросов. Подожди перед новой попыткой." };
      throw new GatewayError(response.status === 429 ? 429 : 502, hints[response.status] || `GenAPI отклонил запрос (HTTP ${response.status}). Проверь модель и параметры.`);
    }
    return await response.json();
  }

  return async request => {
    const origin = request.headers.get("origin");
    const origins = csv(env("GENAPI_ALLOWED_ORIGINS"));
    const headers = { "Content-Type": "application/json", "Cache-Control": "no-store", Vary: "Origin" };
    if (origin && origins.includes(origin)) {
      headers["Access-Control-Allow-Origin"] = origin;
      headers["Access-Control-Allow-Headers"] = "authorization, apikey, content-type, x-client-info";
      headers["Access-Control-Allow-Methods"] = "POST, OPTIONS";
    }
    const json = (status, body) => new Response(JSON.stringify(body), { status, headers });
    let runningUser, releaseMediaClaim;
    try {
      if (!origins.length) throw new GatewayError(503, "Настрой GENAPI_ALLOWED_ORIGINS в Secrets Supabase.");
      if (origin && !origins.includes(origin)) throw new GatewayError(403, "Этот адрес сайта не разрешён.");
      if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
      if (request.method !== "POST") throw new GatewayError(405, "Используй POST.");
      const { user, authorization, supabaseUrl, supabaseKey } = await authenticatedUser(request, env, fetcher);
      const raw = await request.text();
      if (encoder.encode(raw).length > 128000) throw new GatewayError(413, "Слишком большой запрос.");
      let body;
      try { body = JSON.parse(raw); } catch { throw new GatewayError(400, "Некорректный JSON."); }
      if (!body || typeof body !== "object" || Array.isArray(body)) throw new GatewayError(400, "Некорректный запрос.");
      const apiKey = env("GENAPI_API_KEY");
      if (!apiKey) throw new GatewayError(503, "В Secrets Supabase отсутствует GENAPI_API_KEY.");
      if (body.action === "health") return json(200, { ready: true, models: MODELS, capabilities: CAPABILITIES });
      if (body.action === "catalog") return json(200, textCatalog(env, user.id));
      // Only tests explicitly inject a synthetic adapter policy. Deno.serve below uses env-gated policy.
      const mediaPolicy=mediaV2Policy??runtimePolicy(env,user.id);
      if (body.action === "media-catalog-v2") return json(200, {...mediaV2Catalog(mediaPolicy),quoteRequired:mediaV2Policy===undefined});
      if(body.action==="media-quote-v2"){
        const input=await mediaV2Input({...body,action:"media-v2"},user.id,mediaPolicy);
        const estimate=estimateMediaV2(input,mediaPolicy);
        return json(200,await confirmations.issue(apiKey,user.id,input,estimate));
      }
      if (body.action === "media-status-v2") {
        if(Object.keys(body).some(k=>!["action","ticket"].includes(k)))throw new GatewayError(400,"Недопустимые поля запроса.");
        const job=await readMediaV2Ticket(apiKey,user.id,body.ticket);
        const result=await provider(`request/get/${job.requestId}`,apiKey);
        if(String(result.id)!==job.requestId||(result.model!==undefined&&result.model!==MEDIA_V2_MODELS[job.model]))throw new GatewayError(502,"GenAPI вернул неподтверждённый результат.");
        const status=["processing","success","error"].includes(result.status)?result.status:result.status==="failed"?"error":"unknown";
        const urls=status==="success"?mediaV2ResultUrls(result,apiKey):[];
        const cost=typeof result.cost==="number"&&Number.isFinite(result.cost)&&result.cost>=0?result.cost:typeof result.cost==="string"&&/^\d{1,12}(?:\.\d{1,12})?$/.test(result.cost)?result.cost:null;
        return json(200,{version:2,requestId:job.requestId,model:job.model,modelId:MEDIA_V2_MODELS[job.model],mode:job.mode,status:status==="success"&&!urls.length?"unknown":status,urls,reportedCost:cost,billingStatus:"unreconciled"});
      }
      if (body.action === "status") {
        const job = await readTicket(apiKey, user.id, body.ticket);
        const result = await provider(`request/get/${job.requestId}`, apiKey);
        const failed = ["error", "failed"].includes(result.status);
        if (failed) throw new GatewayError(502, "GenAPI не выполнил задачу. Проверь её статус в личном кабинете GenAPI.");
        return json(200, { requestId: job.requestId, model: job.model, status: result.status === "success" ? "success" : "processing", urls: result.status === "success" ? outputUrls(result) : [] });
      }
      if (!["chat", "media", "media-v2"].includes(body.action)) throw new GatewayError(400, "Неизвестное действие.");
      let slug, textModel, payload, mediaMode, runtimeMediaEstimate;
      if (body.action === "chat") {
        textModel = resolveTextModel(body.model, env, user.id);
        if (!textModel) throw new GatewayError(400, "Выбери текстовую модель.");
        if (textModel.unavailable) throw new GatewayError(403, "Эта модель пока недоступна.");
        slug = textModel.alias ? MODELS[textModel.alias] : textModel.route;
        const messages = validateMessages(body.messages);
        if (!textModel.alias && (body.researchId !== undefined || body.answerRequestId !== undefined || messages.some(message => message.attachments?.length))) {
          throw new GatewayError(400, "Для этой текстовой модели пока доступны только сообщения без вложений и поиска.");
        }
        payload = { model: slug, messages, max_tokens: 2048, stream: false };
      } else if (body.action === "media-v2") {
        const {quoteTicket,...mediaBody}=body;
        // Test-only injection keeps the offline resolver and old fixture contract isolated.
        const input=await mediaV2Input(mediaV2Policy===undefined?mediaBody:body,user.id,mediaPolicy);
        ({slug,payload,mode:mediaMode}=input);
        if(mediaV2Policy===undefined){
          const estimate=estimateMediaV2(input,mediaPolicy);
          releaseMediaClaim=await confirmations.claim(apiKey,user.id,input,estimate,quoteTicket);
          runtimeMediaEstimate=estimate;
        }
      } else {
        if (typeof body.model !== "string" || !["image", "video", "audio"].includes(body.model)) throw new GatewayError(400, "Неизвестная медиа-модель.");
        slug = MODELS[body.model];
        // Polling is used instead of webhooks. GenAPI rejects an explicitly null callback_url.
        payload = mediaInput(body);
      }
      const minute = Math.floor(now() / 60000);
      if (windows.size > 1000) for (const [id, window] of windows) if (window.minute !== minute) windows.delete(id);
      const window = windows.get(user.id) || { minute, count: 0 };
      if (window.minute !== minute) { window.minute = minute; window.count = 0; }
      if (window.count >= 8 || (inFlight.get(user.id) || 0) >= 3) throw new GatewayError(429, "Слишком много запросов. Дождись завершения или попробуй через минуту.");
      window.count++; windows.set(user.id, window);
      inFlight.set(user.id, (inFlight.get(user.id) || 0) + 1); runningUser = user.id;
      if (body.action === "chat" && payload.messages.some(message => message.attachments?.length)) {
        try {
          payload.messages = await hydrateAttachments(payload.messages, textModel.alias, { userId: user.id, supabaseUrl, supabaseKey, authorization, fetcher, tools: attachmentTools });
        } catch (error) {
          throw new GatewayError(400, `Не удалось обработать вложения: ${String(error.message || "проверь формат и размер файлов").slice(0, 350)}`);
        }
      }
      if (body.action === "chat" && body.researchId) {
        try { return json(200, { ...await groundedChat({ body: { ...body, model: textModel.alias }, user, env, fetcher, messages: payload.messages, provider: value => provider("chat", apiKey, value) }), modelId: textModel.id }); }
        catch (error) { if (error instanceof GatewayError) throw error; throw new GatewayError(400, String(error.message || "Не удалось проверить поисковый ответ.").slice(0, 350)); }
      }
      if(runtimeMediaEstimate){
        let account;
        try{account=await provider("user",apiKey);}catch{throw new GatewayError(503,"Не удалось проверить средства провайдера. Генерация не запущена.");}
        if(!sufficientProviderBalance(account,runtimeMediaEstimate))throw new GatewayError(403,"Средства провайдера не подтверждены или недостаточны для закрытого теста.");
      }
      const result = await provider(body.action === "chat" ? "chat" : `networks/${slug}`, apiKey, payload, body.action === "media-v2");
      if (body.action === "chat") {
        if (!textModel.alias && !validPilotResponse(result, slug)) throw new GatewayError(502, "GenAPI вернул неподтверждённую модель или неподдерживаемый ответ.");
        const content = result.choices?.[0]?.message?.content;
        const answer = typeof content === "string" ? content : Array.isArray(content) ? content.map(p => p.text || "").join("") : "";
        if (!answer.trim() || answer.length > 100000) throw new GatewayError(502, "GenAPI вернул пустой или неподдерживаемый ответ.");
        return json(200, { content: answer, model: slug, modelId: textModel.id });
      }
      const requestId = result.request_id ?? result.id;
      if(body.action==="media-v2"){
        if(result.model!==slug || !/^\d{1,32}$/.test(String(requestId)) || (typeof requestId==="number"&&!Number.isSafeInteger(requestId)))throw new GatewayError(502,"GenAPI не подтвердил модель или ID задачи. Проверь кабинет перед повторной отправкой.");
        return json(200,{version:2,requestId:String(requestId),ticket:await mediaV2Ticket(apiKey,user.id,requestId,body.model,mediaMode),model:body.model,modelId:slug,mode:mediaMode});
      }
      if (!/^\d+$/.test(String(requestId))) throw new GatewayError(502, "GenAPI не вернул ID задачи. Проверь личный кабинет перед повторной отправкой.");
      return json(200, { requestId, ticket: await ticket(apiKey, user.id, requestId, body.model), model: body.model });
    } catch (error) {
      if (error instanceof GatewayError || error instanceof AuthError || error instanceof MediaV2Error) return json(error.status, { error: error.message });
      if (["TimeoutError", "AbortError"].includes(error?.name)) return json(504, { error: "Время ожидания истекло. Задача могла быть принята GenAPI; проверь кабинет перед повтором." });
      return json(502, { error: "Не удалось выполнить запрос. Проверь подключение и кабинет GenAPI перед повтором." });
    } finally {
      releaseMediaClaim?.();
      if (runningUser) { const count = (inFlight.get(runningUser) || 1) - 1; if (count) inFlight.set(runningUser, count); else inFlight.delete(runningUser); }
    }
  };
}

if (typeof Deno !== "undefined") Deno.serve(createHandler());
