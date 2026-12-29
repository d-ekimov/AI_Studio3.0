// Deployment candidate only; package existing authorized shared auth and attachment-signature modules.
import { authenticatedUser } from "../_shared/auth.mjs";
import { checkSignature } from "../genapi/attachments.mjs";
import { createSharedUploadHandler,createUploadStore,createUploadStorage } from "./shared-upload-worker.mjs";
const env=(key:string)=>Deno.env.get(key);
const allowedOrigins=(env("GENAPI_ALLOWED_ORIGINS")||"").split(",").map(x=>x.trim()).filter(Boolean);
const serviceKey=env("SUPABASE_SERVICE_ROLE_KEY");
Deno.serve(createSharedUploadHandler({
  authenticate:async request=>await authenticatedUser(request,env,fetch),
  storeFor:auth=>createUploadStore({supabaseUrl:auth.supabaseUrl,serviceKey,fetcher:fetch,kind:"multi"}),
  storageFor:auth=>createUploadStorage({supabaseUrl:auth.supabaseUrl,serviceKey,fetcher:fetch}),
  validateSignature:checkSignature,allowedOrigins,kind:'multi'
}));
