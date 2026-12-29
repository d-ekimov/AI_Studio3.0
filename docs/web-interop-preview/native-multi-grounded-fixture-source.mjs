import {readFile,writeFile} from "node:fs/promises";
import {patchNativeResearchGenericAnswerDeny} from "./shared-native-multi-research-binding-gateway-patch.mjs";
import {patchNativeGroundedClaim,patchNativeMultiGroundedStep} from "./shared-native-multi-grounded-step-patch.mjs";
const r=await readFile(new URL("../../supabase/migrations/202611100002_research.sql",import.meta.url),"utf8"),a=r.indexOf("create function public.research_answer_claim("),e=r.indexOf("revoke all on function public.research_answer_claim",a);
await writeFile("/tmp/ravdic-native-grounded-claim.sql",patchNativeGroundedClaim(patchNativeResearchGenericAnswerDeny(r.slice(a,e))).replace("create function","create or replace function"),"utf8");
const n=await readFile(new URL("../../supabase/drafts/041_multi_stabilization.sql",import.meta.url),"utf8"),s=n.indexOf("create or replace function public.multi_041_step("),t=n.indexOf("create or replace function public.multi_041_list(",s);
await writeFile("/tmp/ravdic-native-grounded-step.sql",patchNativeMultiGroundedStep(n.slice(s,t)),"utf8");
