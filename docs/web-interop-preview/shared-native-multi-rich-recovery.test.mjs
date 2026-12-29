import test from "node:test";import assert from "node:assert/strict";import {readFile} from "node:fs/promises";
import {patchNativeMultiAttachmentGateway} from "./shared-native-multi-attachment-gateway-patch.mjs";
import {patchNativeMultiAttachmentBindingGateway} from "./shared-native-multi-binding-gateway-patch.mjs";
import {patchNativeMultiCleanupGateway} from "./shared-native-multi-cleanup-gateway-patch.mjs";
import {patchNativeMultiRichHistoryGateway} from "./shared-native-multi-rich-history-gateway-patch.mjs";
import {patchNativeMultiRichCapabilitiesGateway} from "./shared-native-multi-rich-capability-patch.mjs";
test("capability negotiated only for explicit rich client version and exact enabled runtime",async()=>{const src=await readFile(new URL("../../supabase/functions/genapi/index.ts",import.meta.url),"utf8");const earlier=patchNativeMultiRichHistoryGateway(patchNativeMultiCleanupGateway(patchNativeMultiAttachmentBindingGateway(patchNativeMultiAttachmentGateway(src)))),p=patchNativeMultiRichCapabilitiesGateway(earlier);assert.match(p,/body.richHistoryVersion===1/);assert.match(p,/r.richAttachments&&env\("GENAPI_MULTI_RICH_ATTACHMENTS"\)==="true"/);assert.match(p,/nativeCleanupVersion:r.nativeCleanupVersion/);assert.throws(()=>patchNativeMultiRichCapabilitiesGateway(p));});
