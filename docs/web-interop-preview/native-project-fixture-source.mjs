import {readFile,writeFile} from "node:fs/promises";
import {patchNativeProjectSnapshot} from "./shared-native-project-snapshot-patch.mjs";
const s=await readFile("/tmp/ravdic-native-research-snapshot-create.sql","utf8");
await writeFile("/tmp/ravdic-native-project-snapshot-create.sql",patchNativeProjectSnapshot(s),"utf8");
const ordinary=await readFile(new URL("./canonical-project-context-v3-candidate.sql",import.meta.url),"utf8"),a=ordinary.indexOf("CREATE FUNCTION ravdic_shared_route_private.canonical_project_snapshot("),b=ordinary.indexOf("-- Single operation",a);
if(a<0||b<=a)throw Error("exact shared canonical project helper not found");
await writeFile("/tmp/ravdic-canonical-project-helper.sql",ordinary.slice(a,b),"utf8");
