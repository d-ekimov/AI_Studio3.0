import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {patchSharedResearchGateway} from "./shared-research-gateway-patch.mjs";
import {patchNativeResearchLegacyGateway} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeResearchStepGateway} from "./shared-native-multi-research-step-gateway-patch.mjs";
test("actual research edge uses exact verified session and native step, old generic route cannot see native jobs",async()=>{
 const source=await readFile(new URL("../../supabase/functions/research/index.ts",import.meta.url),"utf8");
 const prior=patchNativeResearchLegacyGateway(patchSharedResearchGateway(source));const patched=patchNativeResearchStepGateway(prior);
 assert.match(patched,/body.action==="native-step"/);assert.match(patched,/verifiedSessionContext\(authorization,user.id\)/);assert.match(patched,/multi_041_research_step_v3/);assert.match(patched,/p_round:roundId,p_job:id/);assert.match(patched,/job.native_multi_round_id!=null\)throw new AuthError/);assert.throws(()=>patchNativeResearchStepGateway(patched));
});
