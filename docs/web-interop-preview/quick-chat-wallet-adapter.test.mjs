import test from "node:test";
import assert from "node:assert/strict";
import {createQuickWalletAdapter,usageFingerprint} from "../../supabase/functions/ai-studio-quick-chat/wallet-adapter.mjs";
const owner="11111111-1111-4111-8111-111111111111",session="22222222-2222-4222-8222-222222222222",requestId="33333333-3333-4333-8333-333333333333",claimId="44444444-4444-4444-8444-444444444444",holdId="55555555-5555-4555-8555-555555555555";
test("stable stream evidence and exact narrow service RPCs never transmit prompt or raw response",async()=>{
 const x={owner,session,aal:"aal2",requestId,claimId,holdId,modelId:"grok-4-6",route:"grok-4-6",fingerprint:"a".repeat(64),inputBytes:5,question:"must not be forwarded",providerId:"provider-fixture",usage:{prompt_tokens:2,completion_tokens:3,total_tokens:5}};
 const calls=[],adapter=createQuickWalletAdapter({supabaseUrl:"https://fixture.supabase.co",serviceKey:"fixture-only",fetcher:async(url,opt)=>{assert.equal(opt.redirect,"error");assert.equal(opt.headers.authorization,"Bearer fixture-only");const args=JSON.parse(opt.body);assert.equal(JSON.stringify(args).includes(x.question),false);calls.push({url,args});return Response.json(url.endsWith("current_v1")?true:{state:"fixture"});}});
 await adapter.capability(x);assert.equal(await adapter.current(x),true);await adapter.reserve(x);await adapter.markDispatch(x);await adapter.settle(x);await adapter.unknown(x);
 assert.deepEqual(calls.map(c=>c.url.split("/").at(-1)),["ai_quick_chat_capability_v1","ai_quick_chat_current_v1","ai_quick_chat_reserve_v1","ai_quick_chat_mark_dispatch_v1","ai_quick_chat_settle_v1","ai_quick_chat_unknown_v1"]);
 assert.equal(calls[4].args.p_stream_usage_hash,await usageFingerprint({total_tokens:5,completion_tokens:3,prompt_tokens:2}));assert.equal("p_usage" in calls[4].args,false);
 await assert.rejects(usageFingerprint({total_tokens:"5"}));assert.throws(()=>createQuickWalletAdapter({supabaseUrl:"http://fixture.invalid",serviceKey:"x"}));
});
