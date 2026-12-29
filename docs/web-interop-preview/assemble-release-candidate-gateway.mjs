import {readFile} from "node:fs/promises";
import {fileURLToPath} from "node:url";
import {dirname,basename} from "node:path";
import {build} from "esbuild";
import {patchCanonicalTextTurn} from "./shared-canonical-text-patch.mjs";
import {patchCanonicalSystemPrompt} from "./canonical-system-prompt-patch.mjs";
import {patchClosedBranchGateway} from "./closed-branch-gateway-patch.mjs";
import {patchSharedDeleteRoute} from "./shared-delete-gateway-patch.mjs";
import {patchSharedUploadCleanup} from "./shared-upload-cleanup-gateway-patch.mjs";
import {patchTemporaryChat} from "./shared-temporary-chat-patch.mjs";
import {patchNativeMultiAttachmentGateway} from "./shared-native-multi-attachment-gateway-patch.mjs";
import {patchNativeMultiAttachmentBindingGateway} from "./shared-native-multi-binding-gateway-patch.mjs";
import {patchNativeMultiCleanupGateway} from "./shared-native-multi-cleanup-gateway-patch.mjs";
import {patchNativeMultiRichHistoryGateway} from "./shared-native-multi-rich-history-gateway-patch.mjs";
import {patchNativeMultiRichCapabilitiesGateway} from "./shared-native-multi-rich-capability-patch.mjs";
import {patchNativeMultiResearchBindingGateway,patchNativeResearchLegacyGateway} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeMultiGroundedGateway} from "./shared-native-multi-grounded-gateway-patch.mjs";
import {patchNativeMultiResearchCleanupGateway} from "./shared-native-multi-research-cleanup-gateway-patch.mjs";
import {patchNativeMultiResearchHistoryGateway} from "./shared-native-multi-research-history-gateway-patch.mjs";
import {patchNativeProjectGateway} from "./shared-native-project-gateway-patch.mjs";
import {patchScopedMultiMemory} from "./scoped-multi-memory-gateway-patch.mjs";
import {patchSharedResearchGateway} from "./shared-research-gateway-patch.mjs";
import {patchNativeResearchStepGateway} from "./shared-native-multi-research-step-gateway-patch.mjs";
// Compose exact public repository sources. This is a local candidate compile only:
// no upload, no production function source, no secret, no provider or deployment.
const genapiPatches=[patchCanonicalTextTurn,patchCanonicalSystemPrompt,patchTemporaryChat,patchSharedDeleteRoute,patchSharedUploadCleanup,patchNativeMultiAttachmentGateway,patchNativeMultiAttachmentBindingGateway,patchNativeMultiCleanupGateway,patchNativeMultiRichHistoryGateway,patchNativeMultiRichCapabilitiesGateway,patchNativeMultiResearchBindingGateway,patchNativeMultiGroundedGateway,patchNativeMultiResearchCleanupGateway,patchNativeMultiResearchHistoryGateway,patchNativeProjectGateway,patchScopedMultiMemory,patchClosedBranchGateway];
const researchPatches=[patchSharedResearchGateway,patchNativeResearchLegacyGateway,patchNativeResearchStepGateway];
export async function assemblePublicCandidateSources(){
 const genapiPath=fileURLToPath(new URL("../../supabase/functions/genapi/index.ts",import.meta.url));
 const researchPath=fileURLToPath(new URL("../../supabase/functions/research/index.ts",import.meta.url));
 const apply=(s,patches)=>patches.reduce((acc,p)=>p(acc),s);
 return {genapi:{path:genapiPath,source:apply(await readFile(genapiPath,"utf8"),genapiPatches)},research:{path:researchPath,source:apply(await readFile(researchPath,"utf8"),researchPatches)}};
}
const helpers=new Set(["shared-canonical-text-gate.mjs","shared-delete-worker.mjs","shared-upload-cleanup.mjs","shared-temporary-chat.mjs","shared-research-gate.mjs"]);
const localHelpers={name:"reviewed-local-candidate-helpers",setup(b){b.onResolve({filter:/\.mjs$/},args=>{const name=basename(args.path);if(helpers.has(name))return {path:fileURLToPath(new URL("./"+name,import.meta.url))};return null;});}};
export async function compilePublicCandidate(){
 const sources=await assemblePublicCandidateSources(),out={};
 for(const [name,entry] of Object.entries(sources)){
  const r=await build({stdin:{contents:entry.source,resolveDir:dirname(entry.path),sourcefile:"index.ts",loader:"ts"},bundle:true,format:"esm",platform:"neutral",external:["npm:*"],plugins:[localHelpers],write:false,logLevel:"silent"});
  if(r.errors.length||r.outputFiles.length!==1||!r.outputFiles[0].text.includes("Deno.serve"))throw Error("candidate_compile_unconfirmed");
  out[name]={bytes:r.outputFiles[0].contents.length};
 }
 return out;
}
