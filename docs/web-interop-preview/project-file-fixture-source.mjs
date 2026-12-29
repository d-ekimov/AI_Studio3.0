import {readFile,writeFile} from "node:fs/promises";
const source=await readFile(new URL("./project-file-registry-draft.sql",import.meta.url),"utf8");
if(!source.endsWith("ROLLBACK;\n")||source.match(/ROLLBACK;/g).length!==1)throw Error("draft guard");
await writeFile(new URL("./project-file-registry-fixture.sql",import.meta.url),source.replace(/ROLLBACK;\n$/,()=> "COMMIT;\n"));

const copy=await readFile(new URL('./project-file-copy-draft.sql',import.meta.url),'utf8');if(!copy.endsWith('ROLLBACK;\n')||copy.match(/ROLLBACK;/g).length!==1)throw Error('copy draft guard');await writeFile(new URL('./project-file-copy-fixture.sql',import.meta.url),copy.replace(/ROLLBACK;\n$/,()=> 'COMMIT;\n'));
