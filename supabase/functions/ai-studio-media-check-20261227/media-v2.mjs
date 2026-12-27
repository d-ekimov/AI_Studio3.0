// Future media adapter. This branch is not deployed; production defaults fail closed.
// Source: https://gen-api.ru/model/gemini-omni-flash-1-2/api
// Source: https://gen-api.ru/model/eleven-v4/api
// No provider capabilities are inferred from a similarly named upstream model.
export class MediaV2Error extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
const bad = message => { throw new MediaV2Error(400, message); };
const unavailable = message => { throw new MediaV2Error(403, message); };
const plain = v => v !== null && typeof v === "object" && !Array.isArray(v);
const own = (o,k) => Object.hasOwn(o,k);
const requiredText = (value, limit) => {
  if(typeof value !== "string" || !value.trim() || value.length > limit || /[\u0000]/.test(value)) bad("Некорректный текст.");
  return value.trim();
};
const enumValue = (value, allowed, label) => {
  if(typeof value !== "string" || !allowed.includes(value)) bad("Недопустимое значение: " + label);
  return value;
};
const integer = (value, min, max, label) => {
  if(!Number.isInteger(value) || value < min || value > max) bad("Недопустимое значение: " + label);
  return value;
};
const number01 = (value, label) => {
  if(typeof value !== "number" || !Number.isFinite(value) || value < 0 || value > 1) bad("Недопустимое значение: " + label);
  return value;
};
const only = (body, fields) => {
  if(!plain(body) || Object.keys(body).some(k => !fields.includes(k))) bad("Недопустимые поля запроса.");
};
export const MEDIA_V2_MODELS = Object.freeze({video:"gemini-omni-flash-1-2", audio:"eleven-v4"});
// Public MCP metadata read 2026-12-27 exposes only Custom and deprecated/expiring preset voices.
// Custom is not an exact provider voice, so no durable voice value has been confirmed.
// Provider-native ElevenLabs IDs are NOT automatically GenAPI voice values.
// A future audited, server-owned policy must populate this list; never derive it from request data.
export const DEFAULT_MEDIA_V2_POLICY = Object.freeze({enabled:false, voiceCatalog:Object.freeze([]), publicAssetHosts:Object.freeze([])});
const RESOLUTIONS = Object.freeze(["360p","720p","1080p","4k"]); // Exact public GenAPI MCP enum.
const VIDEO_RUB_PER_SECOND = Object.freeze({"360p":7,"720p":20,"1080p":31,"4k":61});
const UPSCALE_RUB_PER_SECOND = Object.freeze({"720p":10,"1080p":20,"4k":41});
const AUDIO_RUB_PER_1000_CHARACTERS = Object.freeze({turbo:10,standard:20});
const VIDEO_MODES = Object.freeze(["text","image","reference","edit","extend","upscale"]);
const MEDIA_MIME = Object.freeze({image:Object.freeze({"image/png":["png"],"image/jpeg":["jpg","jpeg"],"image/webp":["webp"]}),video:Object.freeze({"video/mp4":["mp4"],"video/quicktime":["mov"],"video/webm":["webm"],"video/x-m4v":["m4v"],"image/gif":["gif"]})});
const HOST = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/;
const PRIVATE_HOST = /(^|\.)(localhost|local|internal|lan|home|test|invalid|example|onion|intranet|corp|private|arpa)$/i;
const validHost = host => typeof host === "string" && HOST.test(host) && !PRIVATE_HOST.test(host) && !host.split(".").some(part => part.startsWith("xn--"));
const hostList = policy => Array.isArray(policy.publicAssetHosts) ? policy.publicAssetHosts.filter(validHost) : [];
const voices = policy => {
  if(!Array.isArray(policy.voiceCatalog)) return [];
  const valid = policy.voiceCatalog.filter(v => plain(v) && typeof v.id === "string" && /^[a-zA-Z0-9_-]{1,64}$/.test(v.id) &&
    typeof v.label === "string" && v.label.trim() && v.label.length <= 120 && typeof v.value === "string" &&
    /^[\p{L}\p{N} _.-]{1,120}$/u.test(v.value) && v.value.trim().toLowerCase() !== "alice" && v.id !== "Xb7hH8MSUJpSbSDYk0k2" && v.value !== "Xb7hH8MSUJpSbSDYk0k2");
  return valid.filter(v => valid.filter(x => x.id === v.id || x.value === v.value).length === 1);
};
const assetsAvailable = policy => policy.enabled === true && typeof policy.resolvePublicAsset === "function" && hostList(policy).length > 0;
export function mediaV2Catalog(policy = DEFAULT_MEDIA_V2_POLICY) {
  const enabled = policy.enabled === true;
  const approvedVoices = enabled ? voices(policy) : [];
  return {
    version:2, enabled,
    video:{model:MEDIA_V2_MODELS.video, resolutions:[...RESOLUTIONS], advertisedResolutions:[...RESOLUTIONS], pendingResolutions:[], defaultResolution:"360p", aspectRatios:["16:9","9:16"],
      rates:{currency:"RUB",unit:"second",generation:VIDEO_RUB_PER_SECOND,upscale:UPSCALE_RUB_PER_SECOND,markupPercent:5,estimateOnly:true},
      modes:VIDEO_MODES.map(id => ({id,available:enabled&&policy.videoEnabled!==false&&(id==="text"||assetsAvailable(policy)),...(id==="text"||id==="image"||id==="reference"?{duration:[3,15]}:id==="extend"?{duration:[3,10]}:{maxInputDuration:15})})),
      inputAssetsRequireVerification:true, synchronizedAudio:true, inputBillingVerified:false},
    audio:{model:MEDIA_V2_MODELS.audio,available:enabled&&approvedVoices.length>0,voices:approvedVoices.map(({id,label})=>({id,label})),
      turboDefault:true, languageCodes:["ru"],outputFormats:["mp3_44100_128"],maxCharacters:3000,
      rates:{currency:"RUB",unit:"1000_characters",...AUDIO_RUB_PER_1000_CHARACTERS,markupPercent:5,estimateOnly:true}}
  };
}
// Asset IDs refer only to a future trusted, ownership-checked public asset service.
// No browser-provided URL is ever forwarded to GenAPI. The resolver is not a fetcher
// and must attest actual MIME, size, duration, public status, ownership and approved
// non-redirecting media origin; it must never accept client metadata as proof.
function assetId(value) {
  if(typeof value!=="string" || !/^[a-zA-Z0-9_-]{1,128}$/.test(value)) bad("Требуется идентификатор проверенного медиафайла, а не ссылка.");
  return value;
}
async function resolveAsset(value, kind, userId, policy) {
  const id = assetId(value);
  if(!assetsAvailable(policy)) unavailable("Загрузка медиа пока недоступна.");
  let a;
  try { a=await policy.resolvePublicAsset({id,kind,userId}); } catch { unavailable("Не удалось подтвердить медиафайл."); }
  if(!plain(a)||a.id!==id||a.ownerId!==userId||a.public!==true||a.noRedirect!==true||a.kind!==kind) unavailable("Медиафайл не подтверждён.");
  const types=MEDIA_MIME[kind];
  if(typeof a.mime!=="string"||!own(types,a.mime)) bad("Неподдерживаемый тип медиафайла.");
  // Conservative APPLICATION limits, not claims about provider limits.
  const ceiling = kind==="image"?10*1024*1024:25*1024*1024;
  if(!Number.isSafeInteger(a.bytes)||a.bytes<1||a.bytes>ceiling) bad("Размер медиафайла вне лимита приложения.");
  const raw = a.url;
  if(typeof raw!=="string" || raw.length>2048 || !/^https:\/\//.test(raw) || /[\s\\%?#]/.test(raw)) bad("Недопустимый публичный медиаадрес.");
  let u;
  try {u=new URL(raw);} catch {bad("Недопустимый публичный медиаадрес.");}
  if(u.href!==raw||u.protocol!=="https:"||u.username||u.password||u.port||!validHost(u.hostname)||!hostList(policy).includes(u.hostname)||
     !/^\/[A-Za-z0-9_/-]+\.[A-Za-z0-9]+$/.test(u.pathname)||
     !types[a.mime].includes(u.pathname.split(".").at(-1).toLowerCase())) bad("Недопустимый публичный медиаадрес.");
  if(kind==="video"&&(!Number.isFinite(a.duration)||a.duration<=0||a.duration>15)) bad("Длительность исходного видео вне лимита приложения.");
  return {...a,url:u.href};
}
async function assetList(ids, kind, limit, userId, policy) {
  if(!Array.isArray(ids)||ids.length>limit) bad("Слишком много референсов.");
  const checked=ids.map(assetId);
  if(new Set(checked).size!==checked.length) bad("Повторяющийся референс.");
  const output=[];
  for(const id of checked) output.push(await resolveAsset(id,kind,userId,policy));
  return output;
}
export async function mediaV2Input(body, userId, policy=DEFAULT_MEDIA_V2_POLICY) {
  if(!plain(body)||body.action!=="media-v2") bad("Некорректный запрос.");
  if(policy.enabled!==true) unavailable("Новый медиа-адаптер пока недоступен.");
  if(body.model==="audio"){
    only(body,["action","model","prompt","voiceId","turbo","stability","similarityBoost","languageCode","outputFormat"]);
    const choice=voices(policy).find(v=>v.id===body.voiceId);
    if(!choice) unavailable("Голос пока недоступен; выбери подтверждённый голос.");
    if(own(body,"turbo")&&typeof body.turbo!=="boolean") bad("Недопустимый режим Turbo.");
    const payload={text:requiredText(body.prompt,3000),voice:choice.value,turbo:body.turbo??true,
      language_code:enumValue(body.languageCode??"ru",["ru"],"язык"),output_format:enumValue(body.outputFormat??"mp3_44100_128",["mp3_44100_128"],"формат")};
    if(own(body,"stability"))payload.stability=number01(body.stability,"стабильность");
    if(own(body,"similarityBoost"))payload.similarity_boost=number01(body.similarityBoost,"сходство");
    return {slug:MEDIA_V2_MODELS.audio,payload,mode:payload.turbo?"turbo":"standard"};
  }
  if(body.model!=="video") bad("Неизвестная медиа-модель.");
  if(policy.videoEnabled===false) unavailable("Видео пока недоступно.");
  const mode=enumValue(body.mode,VIDEO_MODES,"режим");
  const shared=["action","model","mode","resolution"];
  const fields={
    text:[...shared,"prompt","duration","aspectRatio"],
    image:[...shared,"prompt","duration","imageId","endImageId"],
    reference:[...shared,"prompt","duration","aspectRatio","imageIds","videoIds"],
    edit:[...shared,"prompt","videoId"],
    extend:[...shared,"prompt","duration","videoId"],
    upscale:[...shared,"videoId"]
  };
  only(body,fields[mode]);
  const resolution=enumValue(body.resolution??"360p",mode==="upscale"?RESOLUTIONS.slice(1):RESOLUTIONS,"разрешение");
  const payload={resolution,is_sync:false};
  if(mode!=="upscale")payload.prompt=requiredText(body.prompt,6000);
  if(["text","image","reference","extend"].includes(mode))payload.duration=integer(body.duration,3,mode==="extend"?10:15,"длительность");
  if(mode==="text"||mode==="reference")payload.aspect_ratio=enumValue(body.aspectRatio??"16:9",["16:9","9:16"],"пропорции");
  if(mode==="image"){
    payload.image_urls=[(await resolveAsset(body.imageId,"image",userId,policy)).url];
    if(own(body,"endImageId"))payload.end_image_url=(await resolveAsset(body.endImageId,"image",userId,policy)).url;
  }
  if(mode==="reference"){
    const images=await assetList(body.imageIds??[],"image",10,userId,policy);
    const videos=await assetList(body.videoIds??[],"video",3,userId,policy);
    if(!images.length&&!videos.length)bad("Выбери хотя бы один референс.");
    if(images.length)payload.image_urls=images.map(a=>a.url);
    if(videos.length)payload.reference_video_urls=videos.map(a=>a.url);
  }
  if(["edit","extend","upscale"].includes(mode)){
    const video=await resolveAsset(body.videoId,"video",userId,policy);
    if(mode==="upscale"){
      const input=RESOLUTIONS.indexOf(video.resolution),target=RESOLUTIONS.indexOf(resolution);
      if(input<0||target<=input)bad("Целевое разрешение должно быть выше подтверждённого исходного.");
    }
    payload.video_url=video.url;
  }
  return {slug:MEDIA_V2_MODELS.video,payload,mode};
}
