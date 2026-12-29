import {readFile,writeFile} from "node:fs/promises";
import {patchMultiCreate,patchMultiDelete} from "./shared-multi-bridge-patch.mjs";
const source=await readFile(new URL("../../supabase/drafts/041_multi_stabilization.sql",import.meta.url),"utf8");
const first=source.indexOf("create or replace function public.multi_041_create("),last=source.indexOf("create or replace function public.multi_041_step(",first);
if(first<0||last<=first)throw Error("actual public create source missing");
await writeFile("/tmp/ravdic-native-create-fixture.sql",patchMultiCreate(source.slice(first,last)),"utf8");
const d0=source.indexOf("create or replace function public.multi_041_delete("),d1=source.indexOf("create or replace function public.multi_041_version(",d0);
if(d0<0||d1<=d0)throw Error("actual public delete source missing");
await writeFile("/tmp/ravdic-native-delete-fixture.sql",patchMultiDelete(source.slice(d0,d1)),"utf8");
