import {readFile,writeFile} from "node:fs/promises";
import {patchNativeMultiResearchSnapshot} from "./shared-native-multi-research-snapshot-patch.mjs";
const s=await readFile("/tmp/ravdic-native-rich-create-fixture.sql","utf8");
await writeFile("/tmp/ravdic-native-research-snapshot-create.sql",patchNativeMultiResearchSnapshot(s),"utf8");
