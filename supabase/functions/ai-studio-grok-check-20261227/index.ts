import {createDiagnostic} from "./diagnostic.mjs";
Deno.serve(createDiagnostic({env:name=>Deno.env.get(name)}));
