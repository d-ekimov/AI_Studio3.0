import {readFile,writeFile} from "node:fs/promises";
import {patchNativeMultiResearchCreate} from "./shared-native-multi-research-create-patch.mjs";
const s=await readFile(new URL("../../supabase/migrations/202611100002_research.sql",import.meta.url),"utf8"),a=s.indexOf("create function public.research_create("),b=s.indexOf("create function public.research_claim(",a);if(a<0||b<=a)throw Error("actual public research source not found");
await writeFile("/tmp/ravdic-native-research-create.sql",patchNativeMultiResearchCreate(s.slice(a,b)),"utf8");
