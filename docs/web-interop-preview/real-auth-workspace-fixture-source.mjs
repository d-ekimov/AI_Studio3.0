import {readFile,writeFile} from "node:fs/promises";
const source=await readFile(new URL("./shared-real-text-turn-candidate.sql",import.meta.url),"utf8"),anchor="CREATE ROLE ravdic_shared_settler NOLOGIN NOINHERIT NOBYPASSRLS;";
if(source.split(anchor).length!==2)throw Error("exact fixture installer anchor changed");
await writeFile("/tmp/ravdic-local-real-text-turn.sql",source.replace(anchor,()=>anchor+"\nGRANT ravdic_shared_settler TO postgres WITH SET TRUE;"),"utf8");
