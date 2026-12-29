import {createGallerySyncHandler} from "./worker.mjs";
Deno.serve(createGallerySyncHandler());
