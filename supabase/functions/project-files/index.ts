import { createProjectFilesHandler } from "./worker.mjs";
// Candidate only; not in deployment config. Environment and DB gates default disabled.
if(import.meta.main) Deno.serve(createProjectFilesHandler());
export {createProjectFilesHandler};
