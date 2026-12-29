import {readFile,writeFile} from "node:fs/promises";
import {patchMultiCreate} from "./shared-multi-bridge-patch.mjs";
const source=await readFile(new URL("../../supabase/drafts/041_multi_stabilization.sql",import.meta.url),"utf8");
const first=source.indexOf("create or replace function public.multi_041_create("),last=source.indexOf("create or replace function public.multi_041_step(",first);
if(first<0||last<=first)throw Error("actual public create source missing");
await writeFile("/tmp/ravdic-native-create-fixture.sql",patchMultiCreate(source.slice(first,last)),"utf8");
