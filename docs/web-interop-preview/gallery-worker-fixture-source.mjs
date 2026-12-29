import {readFileSync,writeFileSync} from "node:fs";
for(const name of ["gallery-sync-v2","gallery-storage-proof","gallery-worker-v2"]){
 const s=readFileSync(new URL(name+"-draft.sql",import.meta.url),"utf8");
 if(!s.endsWith("ROLLBACK;\n")||s.match(/ROLLBACK;/g).length!==1)throw Error("draft guard "+name);
 writeFileSync(new URL(name+"-fixture.sql",import.meta.url),s.replace(/ROLLBACK;\n$/,"COMMIT;\n"));
}
