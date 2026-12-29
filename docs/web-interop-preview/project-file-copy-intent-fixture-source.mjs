import {readFile,writeFile} from "node:fs/promises";
for(const name of ["project-file-registry","project-file-copy","project-file-copy-intent"]){
 const raw=await readFile(new URL("./"+name+"-draft.sql",import.meta.url),"utf8");
 if(!raw.endsWith("ROLLBACK;\n")||raw.match(/ROLLBACK;/g).length!==1)throw Error("draft guard "+name);
 await writeFile(new URL("./"+name+"-fixture.sql",import.meta.url),raw.replace(/ROLLBACK;\n$/,()=> "COMMIT;\n"));
}
