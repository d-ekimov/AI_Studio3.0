import {createQuickChatHandler} from "./worker.mjs";
// Deliberately disabled: no verified wallet/stream receipt adapters installed.
Deno.serve(createQuickChatHandler());
