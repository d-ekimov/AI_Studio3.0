import {readFile,writeFile} from "node:fs/promises";
const source=await readFile(new URL("./project-file-registry-draft.sql",import.meta.url),"utf8");
if(!source.endsWith("ROLLBACK;\n")||source.match(/ROLLBACK;/g).length!==1)throw Error("draft guard");
await writeFile(new URL("./project-file-registry-fixture.sql",import.meta.url),source.replace(/ROLLBACK;\n$/,()=> "COMMIT;\n"));

const copy=await readFile(new URL('./project-file-copy-draft.sql',import.meta.url),'utf8');if(!copy.endsWith('ROLLBACK;\n')||copy.match(/ROLLBACK;/g).length!==1)throw Error('copy draft guard');await writeFile(new URL('./project-file-copy-fixture.sql',import.meta.url),copy.replace(/ROLLBACK;\n$/,()=> 'COMMIT;\n'));

const intent=await readFile(new URL('./project-file-copy-intent-draft.sql',import.meta.url),'utf8');if(!intent.endsWith('ROLLBACK;\n')||intent.match(/ROLLBACK;/g).length!==1)throw Error('intent guard');await writeFile(new URL('./project-file-copy-intent-fixture.sql',import.meta.url),intent.replace(/ROLLBACK;\n$/,()=> 'COMMIT;\n'));
const del=await readFile(new URL('./shared-real-storage-delete-candidate.sql',import.meta.url),'utf8'),anchor='CREATE ROLE ravdic_shared_deleter NOLOGIN NOINHERIT NOBYPASSRLS;';if(del.split(anchor).length!==2)throw Error('delete fixture anchor');await writeFile('/tmp/ravdic-project-copy-real-delete.sql',del.replace(anchor,()=>anchor+'\nGRANT ravdic_shared_deleter TO postgres WITH SET TRUE;'),'utf8');
