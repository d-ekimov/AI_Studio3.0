# Media v2 preview — isolated, NOT deployed

Base: fc4ac299b26485b3af036c0fda7352bf60ef799f. New actions only:
- `media-catalog-v2`: authenticated capability catalog, no provider call.
- `media-v2`: future media generation with exact typed parameters; separate adapter.
- `media-status-v2`: restore only v2 signed tickets to their original owner (24h expiry).

The default handler's policy disables v2 and has **no approved voices or asset hosts**. No DB, project secrets, migrations, production functions, release or mobile binaries are changed. This does not replace legacy web media routes, legacy health, image generation, or v1 status/ticket handling. All new tests use fake provider responses and fake asset/voice identifiers. No real generations ran.

## Video

Provider network `gemini-omni-flash-1-2`, official [model card](https://gen-api.ru/model/gemini-omni-flash-1-2), [API](https://gen-api.ru/model/gemini-omni-flash-1-2/api), and [pricing](https://gen-api.ru/pricing). Provider fields are not a pass-through. Client sends one explicit mode:
- `text`, prompt/duration 3–15s/aspectRatio 16:9 or 9:16.
- `image`, prompt/duration 3–15s/imageId/optional endImageId.
- `reference`, prompt/duration 3–15s/imageIds <=10/videoIds <=3/aspectRatio.
- `edit`, prompt/videoId, no duration in provider payload.
- `extend`, prompt/videoId/duration 3–10s.
- `upscale`, videoId and higher confirmed resolution, no prompt or duration.

360p, 720p, 1080p, 4K advertised by GenAPI; only the first three are accepted by the preview, default 360p for economy. 4K remains visibly pending until wire casing is verified. Provider app defaults 720p; output aspect for image/edit/extend/upscale is not claimed. Generation published rate ₽7/20/31/61 per second; upscale target 720p/1080p/4K ₽10/20/41 per second; AI Studio markup 5%. **Rate card, not confirmed account billing.** No guarantee of charged input/output seconds, rounding, 4K wire casing, file limits or failure billing. No independent runtime validation of any mode.

Asset modes remain unavailable until future server integration can verify actual owner, published consent/output, non-redirecting allowlisted public origin, MIME, size, duration and resolution; no raw client URL forwards. Resolver is a trusted metadata interface injected only in fake-provider tests; there is no production resolver in this branch. No signed/private storage links, URL credentials, query strings, percent-encoded paths or arbitrary destinations accepted. Application caps 10 MiB image/25 MiB video and 15s input video (conservative app policy, not provider maximum). Do not enable file modes until provider billing and limits are confirmed.

## Audio

Provider network `eleven-v4`, [model card](https://gen-api.ru/model/eleven-v4), [API](https://gen-api.ru/model/eleven-v4/api).
GenAPI published ₽10/1000 characters Turbo or ₽20 standard; +5% gives ₽10.50/21. Not token-priced. Client sends explicit `voiceId` mapped through local server-owned verified catalog to provider's `voice` string; caller cannot pass raw voice or provider ID. Default catalog is empty because GenAPI has not published the current accepted voice enum. ElevenLabs native Infinity IDs are not proven GenAPI values; old Alice retires 2026-12-31 per [ElevenLabs](https://elevenlabs.io/docs/help-center/product/voices/my-voices/what-are-default-voices). No guessed voices or fallback. New TTS supports only documented baseline `ru`, `mp3_44100_128`, max 3000 chars application cap, optional stability/similarity; no unsupported speed setting. The fake test fixture name must never be shipped as a voice. Populate catalog only after confirming exact current provider values and availability/licensing.

## Future release checklist

- Confirm actual GenAPI contract for voice enum, video file size, 4K casing, exact billing units/rounding and failure costs.
- Implement owner-bound trusted public asset verification/storage consent; no direct private assets or authenticated URLs to provider.
- Add durable request ledger, idempotency, cost reservation and reconciliation before enabling real money. Current legacy local throttling is not durable billing. New status returns `reportedCost` only when numeric, `billingStatus: unreconciled`; error/timeout does not imply free. Never automatically retry a paid submission; reconcile ambiguous acceptance by provider ID. New read-only polling requires matching result ID and retains original signed ticket; expired provider result links still obey provider retention (24h links, 14d full history).
- Verify media output and actual provider support in a separately authorized bounded pilot, then review and publish. No deployment from this branch.
