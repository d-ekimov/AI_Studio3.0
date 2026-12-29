import {readFile,writeFile} from "node:fs/promises";
const s=await readFile(new URL("./shared-real-storage-delete-candidate.sql",import.meta.url),"utf8"),a=s.indexOf("CREATE FUNCTION ravdic_shared_route_private.assert_research_call_write"),b=s.indexOf("CREATE FUNCTION ravdic_shared_route_private.reject_retired_request",a);
if(a<0||b<=a)throw Error("actual retention fence source missing");
await writeFile("/tmp/ravdic-native-research-retirement-fence.sql",s.slice(a,b),"utf8");
