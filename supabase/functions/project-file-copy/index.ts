import {createProjectFileCopyHandler} from "./worker.mjs";
if(import.meta.main) Deno.serve(createProjectFileCopyHandler());
export {createProjectFileCopyHandler};
