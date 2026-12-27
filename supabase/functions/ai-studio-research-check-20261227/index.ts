import {createResearchDiagnostic} from "./diagnostic.mjs";
Deno.serve(createResearchDiagnostic({env:name=>Deno.env.get(name)}));
