// Provider access and research receipts stay inside this authenticated gateway.
// Kept in standard JavaScript syntax so its security paths can also run in Node tests.
import { hydrateAttachments, CAPABILITIES } from "./attachments.mjs";
import { authenticatedUser, AuthError } from "../_shared/auth.mjs";
import { postGenapiChat } from "../_shared/genapi-transport.mjs";
import { groundedChat } from "../_shared/grounded-chat.mjs";
import { createOwnerRuntime } from "./multi-owner-runtime.mjs";
import { planRound } from "./multi-plan.mjs";
import { advanceRound } from "./multi-runner.mjs";
import { createOwnerRuntime041, advanceRound041, callMultiProvider, chatCompletionLimit, publicRound, publicRoundForClient, MultiControlError } from "./multi-041.mjs";
import { createMediaTaskStore, mediaTaskAction } from "./media-task-runtime.mjs";
import { MediaV2Error } from "./media-v2.mjs";
import { textCatalog, resolveTextModel, validPilotResponse, CHAT_LENGTH_LIMITS } from "./text-catalog.mjs";
class GatewayError extends Error {
  constructor(status, message, code) { super(message); this.status = status; this.code = code; }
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

export function createHandler({ env = name => Deno.env.get(name), fetcher = fetch, now = Date.now, attachmentTools = {}, multiRuntime = null, mediaTaskStore = null } = {}) {
  // Best-effort local throttling, NOT a durable quota or billing system.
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
  async function provider(path, apiKey, body) {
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
        const fields = validation && typeof validation === "object" ? Object.keys(validation).filter(name => known.includes(name)) : [];
        throw new GatewayError(422, fields.length ? `GenAPI отклонил параметры: ${fields.join(", ")}. Проверь значения этих полей.` : "GenAPI отклонил параметры (HTTP 422). Проверь описание, исходный файл и настройки модели.","provider_validation");
      }
      const hints = { 401: "Проверь ключ GenAPI в Secrets Supabase.", 402: "Недостаточно средств на GenAPI.", 429: "GenAPI ограничил частоту запросов. Подожди перед новой попыткой." };
      throw new GatewayError([402,429].includes(response.status)?response.status:502,hints[response.status]||`GenAPI отклонил запрос (HTTP ${response.status}). Проверь модель и параметры.`,({401:"provider_auth",402:"provider_balance",429:"provider_rate_limit"})[response.status]??"provider_error");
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
    let runningUser;
    try {
      if (!origins.length) throw new GatewayError(503, "Настрой GENAPI_ALLOWED_ORIGINS в Secrets Supabase.");
      if (origin && !origins.includes(origin)) throw new GatewayError(403, "Этот адрес сайта не разрешён.");
      if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
      if (request.method !== "POST") throw new GatewayError(405, "Используй POST.");
      // Keep the existing text/research/Multi allowlist unchanged. Registered
      // accounts may be verified for the exact media-task route only after opt-in.
      const mediaRegistered=env("GENAPI_MEDIA_TASKS_ENABLED")==="true"&&env("GENAPI_MEDIA_TASKS_ALL_REGISTERED")==="true";
      const { user, authorization, supabaseUrl, supabaseKey, allowlisted } = await authenticatedUser(request, env, fetcher,{allowUnlisted:mediaRegistered});
      const declaredLength=Number(request.headers.get("content-length")||0);
      if(declaredLength>1600000)throw new GatewayError(413,"Слишком большой запрос.");
      const chunks=[];let total=0;
      if(request.body){const reader=request.body.getReader();
        try{while(true){const {done,value}=await reader.read();if(done)break;total+=value.byteLength;if(total>1600000){await reader.cancel();throw new GatewayError(413,"Слишком большой запрос.");}chunks.push(value);}}
        finally{reader.releaseLock();}}
      const bytes=new Uint8Array(total);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.byteLength;}
      const raw=new TextDecoder().decode(bytes);
      let body;
      try { body = JSON.parse(raw); } catch { throw new GatewayError(total>128000?413:400, total>128000?"Слишком большой запрос.":"Некорректный JSON."); }
      const mediaUpload=body && typeof body==="object" && !Array.isArray(body) && ["media-task-create","media-task-quote"].includes(body.action) && body.input?.model==="video" && body.input?.mode==="image" && typeof body.input?.imageData==="string";
      if(total>128000&&!(mediaUpload&&total<=1500000)&&body?.action!=="multi-create")throw new GatewayError(413,"Слишком большой запрос.");
      if (!body || typeof body !== "object" || Array.isArray(body)) throw new GatewayError(400, "Некорректный запрос.");
      const isMediaTask=typeof body.action==="string"&&body.action.startsWith("media-task-");
      const exactMediaAction=["media-task-catalog","media-task-list","media-task-status","media-task-archive","media-task-quote","media-task-create"].includes(body.action);
      const registeredMedia=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(user.id)
        &&user.is_anonymous!==true&&user.aud==="authenticated"
        &&[user.email_confirmed_at,user.phone_confirmed_at,user.confirmed_at].some(v=>typeof v==="string"&&Number.isFinite(Date.parse(v)));
      if(!allowlisted&&!(mediaRegistered&&exactMediaAction&&registeredMedia))throw new AuthError(403,"Доступ к GenAPI ещё не включён для этого аккаунта.");
      const apiKey = env("GENAPI_API_KEY");
      if (!apiKey) throw new GatewayError(503, "В Secrets Supabase отсутствует GENAPI_API_KEY.");
      if(isMediaTask)return json(200,await mediaTaskAction({body,userId:user.id,registered:registeredMedia,env,store:mediaTaskStore,provider:(path,payload)=>provider(path,apiKey,payload),secret:apiKey,now}));
      if (body.action === "health") return json(200, { ready: true, models: MODELS, capabilities: CAPABILITIES });
      if (body.action === "catalog") return json(200, textCatalog(env, user.id));
      if (body.action === "multi-capabilities") {
        let enabled=csv(env("GENAPI_MULTI_PILOT_USER_IDS")).includes(user.id)&&env("GENAPI_MULTI_OWNER_DIRECT")==="true"&&!!multiRuntime?.createRound;
        let controlsVersion=0;
        if(enabled&&multiRuntime.controlsVersion===1){try{if(await multiRuntime.version())controlsVersion=1;else enabled=false;}catch{enabled=false;}}
        return json(200,{enabled,mode:enabled?"owner_direct":"disabled",historyModes:[100,200,500],maxParticipants:15,controlsVersion});
      }
      // New version only on the owner-only pilot and after the reviewed 041 schema.
      // Old handlers remain below for injected legacy runtime regression tests.
      if(multiRuntime?.controlsVersion===1&&typeof body.action==="string"&&body.action.startsWith("multi-")){
        if(!csv(env("GENAPI_MULTI_PILOT_USER_IDS")).includes(user.id)||env("GENAPI_MULTI_OWNER_DIRECT")!=="true")throw new GatewayError(403,"Мульти-ИИ пока недоступен.");
        const uuid=v=>typeof v==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
        const indexOk=v=>v==null||Number.isInteger(v)&&v>=0&&v<=15;
        const legacyClient=body.clientControlsVersion!==1&&body.expectedIndex==null;
        if(body.action==="multi-list"){
          const query=body.query??"", cursor=body.cursor??null;
          if(typeof query!=="string"||query.length>120||cursor!==null&&(!uuid(cursor?.chatId)||!uuid(cursor?.branchId)||typeof cursor?.pinned!=="boolean"||typeof cursor?.updatedAt!=="string"||!Number.isFinite(Date.parse(cursor.updatedAt))))throw new GatewayError(400,"Некорректный курсор истории.");
          return json(200,await multiRuntime.listChats(user.id,{query,cursor}));
        }
        if(body.action==="multi-restore"){
          if(!uuid(body.chatId)||!uuid(body.branchId)||(body.before!=null&&(!Number.isSafeInteger(body.before)||body.before<0)))throw new GatewayError(400,"Некорректный запрос истории.");
          return json(200,await multiRuntime.restoreMessages({userId:user.id,chatId:body.chatId,branchId:body.branchId,before:body.before??null}));
        }
        if(body.action==="multi-create"){
          if(![body.chatId,body.branchId,body.roundId].every(uuid))throw new GatewayError(400,"Некорректные идентификаторы обсуждения.");
          let plan;try{plan=planRound(body,env,user.id);}catch{throw new GatewayError(400,"Некорректные настройки обсуждения.");}
          return json(200,publicRoundForClient(await multiRuntime.createRound({userId:user.id,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,plan}),legacyClient));
        }
        if(body.action==="multi-rename"||body.action==="multi-pin"){
          if(!uuid(body.chatId)||body.action==="multi-rename"&&(typeof body.title!=="string"||!body.title.trim()||body.title.length>120)||body.action==="multi-pin"&&typeof body.pinned!=="boolean")throw new GatewayError(400,"Некорректные параметры чата.");
          return json(200,await multiRuntime.metadata({userId:user.id,chatId:body.chatId,action:body.action.slice(6),title:body.title??null,pinned:body.pinned??null}));
        }
        if(body.action==="multi-delete"){
          const all=body.all===true||body.allHistory===true;
          if(body.confirmed!==true||all&&body.chatIds!=null||!all&&(!Array.isArray(body.chatIds)||body.chatIds.length<1||body.chatIds.length>100||!body.chatIds.every(uuid)||new Set(body.chatIds).size!==body.chatIds.length))throw new GatewayError(400,"Требуется подтверждение удаления.");
          return json(200,await multiRuntime.deleteChats(user.id,all?null:body.chatIds));
        }
        if(!uuid(body.roundId)||!indexOk(body.expectedIndex))throw new GatewayError(400,"Некорректный раунд.");
        if(body.action==="multi-status"){
          const round=await multiRuntime.store.load(body.roundId,user.id);
          if(!round)throw new MultiControlError("round_not_found",404);
          return json(200,publicRoundForClient(round,legacyClient));
        }
        if(["multi-stop","multi-resume","multi-skip","multi-retry","multi-reconcile"].includes(body.action)){
          if(body.action==="multi-reconcile"&&(body.decision!=="skip_unknown"||body.confirmed!==true)||body.action==="multi-retry"&&body.confirmed!==true)throw new GatewayError(400,"Требуется явное подтверждение.");
          return json(200,publicRound(await multiRuntime.control({userId:user.id,roundId:body.roundId,action:body.action.slice(6),expectedIndex:body.expectedIndex})));
        }
        if(body.action==="multi-advance"){
          const minute=Math.floor(now()/60000);
          if(windows.size>1000)for(const [id,w] of windows)if(w.minute!==minute)windows.delete(id);
          const window=windows.get(user.id)||{minute,count:0};
          if(window.minute!==minute){window.minute=minute;window.count=0;}
          if(window.count>=15||(inFlight.get(user.id)||0)>=3)throw new GatewayError(429,"Слишком много запросов. Попробуй через минуту.");
          window.count++;windows.set(user.id,window);inFlight.set(user.id,(inFlight.get(user.id)||0)+1);runningUser=user.id;
          const {store,memoryStore,authorize}=multiRuntime;
          const selected=modelId=>resolveTextModel(modelId,env,user.id);
          const result=await advanceRound041({store,memoryStore,roundId:body.roundId,userId:user.id,expectedIndex:body.expectedIndex,legacyClient,
            authorize:async params=>{const model=selected(params.participant.modelId);return !!model&&!model.unavailable&&model.id===params.participant.modelId&&await authorize(params);},
            reply:async({modelId,messages,length})=>{
              const model=selected(modelId);
              if(!model||model.unavailable||model.id!==modelId)return {ok:false,unknown:true,reason:"model_unavailable_after_claim"};
              // The v2 planner already validates bounded role/content. Validate again without trimming serialized JSON chunks.
              if(messages.length>40||messages.some(m=>m.role!=="user"||typeof m.content!=="string"||!m.content.trim()||m.content.length>12000)||messages.reduce((n,m)=>n+m.content.length,0)>60000)throw new Error("context_limit");
              const slug=model.alias?MODELS[model.alias]:model.route;
              const family=textCatalog(env,user.id).models.find(m=>m.id===modelId)?.family;
              if(!family)return {ok:false,unknown:true,reason:"model_unavailable_after_claim"};
              return await callMultiProvider({fetcher,apiKey,modelId,slug,family,messages,length,transport:postGenapiChat});
            }
          });
          return json(200,publicRoundForClient(result,legacyClient));
        }
        throw new GatewayError(400,"Неизвестное действие.");
      }
      if (body.action === "multi-list" || body.action === "multi-restore") {
        if (!csv(env("GENAPI_MULTI_PILOT_USER_IDS")).includes(user.id)||env("GENAPI_MULTI_OWNER_DIRECT")!=="true"||!multiRuntime) throw new GatewayError(403,"Мульти-ИИ пока недоступен.");
        if(body.action==="multi-list")return json(200,{chats:await multiRuntime.listChats(user.id)});
        const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        if(![body.chatId,body.branchId].every(v=>typeof v==="string"&&uuid.test(v))||(body.before!=null&&(!Number.isSafeInteger(body.before)||body.before<0)))throw new GatewayError(400,"Некорректный запрос истории.");
        const messages=await multiRuntime.restoreMessages({userId:user.id,chatId:body.chatId,branchId:body.branchId,before:body.before??null});
        return json(200,{messages,nextBefore:messages.length===20?messages.at(-1).sequence_no:null});
      }
      if (body.action === "multi-create") {
        if (!csv(env("GENAPI_MULTI_PILOT_USER_IDS")).includes(user.id) || env("GENAPI_MULTI_OWNER_DIRECT")!=="true" || !multiRuntime?.createRound) throw new GatewayError(403,"Мульти-ИИ пока недоступен.");
        const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        if (![body.chatId,body.branchId,body.roundId].every(v=>typeof v==="string"&&uuid.test(v))) throw new GatewayError(400,"Некорректные идентификаторы обсуждения.");
        let plan;
        try { plan=planRound(body,env,user.id); } catch { throw new GatewayError(400,"Некорректные настройки обсуждения."); }
        // The runtime must verify ownership, reservation and idempotency, and load history itself.
        const round=await multiRuntime.createRound({userId:user.id,chatId:body.chatId,branchId:body.branchId,roundId:body.roundId,plan});
        if(!round||round.userId!==user.id||round.id!==body.roundId)throw new GatewayError(403,"Раунд не подтверждён.");
        return json(200,{id:round.id,status:round.status,replies:round.replies,reason:round.reason??null});
      }
      if (body.action === "multi-status" || body.action === "multi-advance") {
        if (!csv(env("GENAPI_MULTI_PILOT_USER_IDS")).includes(user.id) || env("GENAPI_MULTI_OWNER_DIRECT")!=="true" || !multiRuntime) throw new GatewayError(403, "Мульти-ИИ пока недоступен.");
        if (typeof body.roundId !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(body.roundId)) throw new GatewayError(400,"Некорректный раунд.");
        if(body.action==="multi-advance"){
          const minute=Math.floor(now()/60000);
          if(windows.size>1000)for(const [id,w] of windows)if(w.minute!==minute)windows.delete(id);
          const window=windows.get(user.id)||{minute,count:0};
          if(window.minute!==minute){window.minute=minute;window.count=0;}
          if(window.count>=15||(inFlight.get(user.id)||0)>=3)throw new GatewayError(429,"Слишком много запросов. Попробуй через минуту.");
          window.count++;windows.set(user.id,window);
          inFlight.set(user.id,(inFlight.get(user.id)||0)+1);runningUser=user.id;
        }
        const {store,memoryStore,authorize}=multiRuntime;
        const round=body.action==="multi-status"?await store.load(body.roundId,user.id):await advanceRound({
          store,memoryStore,roundId:body.roundId,userId:user.id,authorize:authorize??(async()=>false),
          reply:async ({modelId,messages,length})=>{
            const model=resolveTextModel(modelId,env,user.id);
            if(!model||model.unavailable||model.id!==modelId)throw new Error("invalid_model");
            const slug=model.alias?MODELS[model.alias]:model.route;
            const result=await provider("chat",apiKey,{model:slug,messages:validateMessages(messages),...chatCompletionLimit(modelId,({short:512,medium:1024,long:2048})[length]??2048),stream:false});
            if(!model.alias&&!validPilotResponse(result,slug))throw new Error("invalid_reply");
            const value=result.choices?.[0]?.message?.content;
            return {modelId,text:typeof value==="string"?value:Array.isArray(value)?value.map(p=>p?.text||"").join(""):"",usage:result.usage??null};
          }
        });
        if(!round||round.userId!==user.id)throw new GatewayError(404,"Раунд не найден.");
        return json(200,{id:round.id,status:round.status,replies:round.replies,reason:round.reason??null});
      }
      if (body.action === "status") {
        const job = await readTicket(apiKey, user.id, body.ticket);
        const result = await provider(`request/get/${job.requestId}`, apiKey);
        const failed = ["error", "failed"].includes(result.status);
        if (failed) throw new GatewayError(502, "GenAPI не выполнил задачу. Проверь её статус в личном кабинете GenAPI.");
        return json(200, { requestId: job.requestId, model: job.model, status: result.status === "success" ? "success" : "processing", urls: result.status === "success" ? outputUrls(result) : [] });
      }
      // Once quote-bound media tasks are enabled, the legacy generation action must not bypass
      // the owner-only allowlist, selected price ceiling or durable duplicate claim.
      // Legacy status tickets remain read-only and supported above.
      if (body.action === "media" && env("GENAPI_MEDIA_TASKS_ENABLED") === "true") {
        throw new GatewayError(409, "Обновите приложение до 0.4.1 для запуска медиа-задач с подтверждением цены.", "media_task_required");
      }
      if (!["chat", "media"].includes(body.action)) throw new GatewayError(400, "Неизвестное действие.");
      let slug, textModel, payload;
      if (body.action === "chat") {
        textModel = resolveTextModel(body.model, env, user.id);
        if (!textModel) throw new GatewayError(400, "Выбери текстовую модель.");
        if (textModel.unavailable) throw new GatewayError(403, "Эта модель пока недоступна.");
        slug = textModel.alias ? MODELS[textModel.alias] : textModel.route;
        const messages = validateMessages(body.messages);
        if (!textModel.alias && (body.researchId !== undefined || body.answerRequestId !== undefined || messages.some(message => message.attachments?.length))) {
          throw new GatewayError(400, "Для этой текстовой модели пока доступны только сообщения без вложений и поиска.");
        }
        // Only a named server-owned choice may reduce the existing 2048 ceiling.
        // Old clients omit it, and attachments/research keep their established contract.
        if (body.responseLength !== undefined &&
            (typeof body.responseLength !== "string" || !Object.hasOwn(CHAT_LENGTH_LIMITS,body.responseLength) ||
             body.researchId !== undefined || body.answerRequestId !== undefined || messages.some(message=>message.attachments?.length))) {
          throw new GatewayError(400,"Недопустимый режим длины ответа.");
        }
        const requestedLimit = body.responseLength === undefined ? 2048 : CHAT_LENGTH_LIMITS[body.responseLength];
        payload = { model: slug, messages, ...chatCompletionLimit(textModel.id,requestedLimit), stream: false };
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
      const result = await provider(body.action === "chat" ? "chat" : `networks/${slug}`, apiKey, payload);
      if (body.action === "chat") {
        if (!textModel.alias && !validPilotResponse(result, slug)) throw new GatewayError(502, "GenAPI вернул неподтверждённую модель или неподдерживаемый ответ.");
        const content = result.choices?.[0]?.message?.content;
        const answer = typeof content === "string" ? content : Array.isArray(content) ? content.map(p => p.text || "").join("") : "";
        if (!answer.trim() || answer.length > 100000) throw new GatewayError(502, "GenAPI вернул пустой или неподдерживаемый ответ.");
        return json(200, { content: answer, model: slug, modelId: textModel.id });
      }
      const requestId = result.request_id ?? result.id;
      if (!/^\d+$/.test(String(requestId))) throw new GatewayError(502, "GenAPI не вернул ID задачи. Проверь личный кабинет перед повторной отправкой.");
      return json(200, { requestId, ticket: await ticket(apiKey, user.id, requestId, body.model), model: body.model });
    } catch (error) {
      if(error instanceof MultiControlError)return json(error.status,{error:error.code==="client_upgrade_required"?"Этот раунд использует новые возможности. Обновите приложение до 0.4.1; история сохранена.":"Операция Мульти-ИИ не завершена. Проверь состояние раунда.",code:error.code});
      if (error instanceof GatewayError || error instanceof AuthError || error instanceof MediaV2Error) return json(error.status, { error: error.message,...(error.code?{code:error.code}:{}) });
      if (["TimeoutError", "AbortError"].includes(error?.name)) return json(504, { error: "Время ожидания истекло. Задача могла быть принята GenAPI; проверь кабинет перед повтором." });
      return json(502, { error: "Не удалось выполнить запрос. Проверь подключение и кабинет GenAPI перед повтором." });
    } finally {
      if (runningUser) { const count = (inFlight.get(runningUser) || 1) - 1; if (count) inFlight.set(runningUser, count); else inFlight.delete(runningUser); }
    }
  };
}

if (typeof Deno !== "undefined") {
  const env=name=>Deno.env.get(name);
  let multiRuntime=null,mediaTaskStore=null;
  if((env("GENAPI_MULTI_OWNER_DIRECT")==="true"||env("GENAPI_MEDIA_TASKS_ENABLED")==="true")&&env("SUPABASE_URL")&&env("SUPABASE_SERVICE_ROLE_KEY")){
    const {createClient}=await import("npm:@supabase/supabase-js@2.49.4");
    const client=createClient(env("SUPABASE_URL"),env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false,autoRefreshToken:false}});
    if(env("GENAPI_MULTI_OWNER_DIRECT")==="true")multiRuntime=createOwnerRuntime041(client,env);
    if(env("GENAPI_MEDIA_TASKS_ENABLED")==="true")mediaTaskStore=createMediaTaskStore(client);
  }
  Deno.serve(createHandler({env,multiRuntime,mediaTaskStore}));
}
