import {createMediaDiagnostic} from "./diagnostic.mjs";
Deno.serve(createMediaDiagnostic({env:name=>Deno.env.get(name)}));
