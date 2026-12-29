import {readFile,writeFile} from "node:fs/promises";
import {patchOldWorkspaceRead,patchOldWorkspaceWrite} from "./canonical-workspace-v2-legacy-patch.mjs";
const t=await readFile(new URL("../../supabase/drafts/ai-mobile-workspace-templates-v1.sql",import.meta.url),"utf8"),a=t.indexOf("CREATE OR REPLACE FUNCTION public.ai_mobile_workspace_read_v1"),b=t.indexOf("END;$$;",a)+7;
const p=await readFile(new URL("../../supabase/drafts/ai-mobile-workspace-primary-v1.sql",import.meta.url),"utf8"),x=p.indexOf("CREATE FUNCTION public.ai_mobile_workspace_write_v1"),y=p.indexOf("END;$$;",x)+7;
if(a<0||b<=a||x<0||y<=x)throw Error("exact v1 workspace source missing");
await writeFile("/tmp/ravdic-workspace-read-write-v2-fixture.sql",patchOldWorkspaceRead(t.slice(a,b))+"\n"+patchOldWorkspaceWrite(p.slice(x,y)).replace("CREATE FUNCTION","CREATE OR REPLACE FUNCTION")+"\n","utf8");
