# GenAPI text catalog v1 (AI Studio 0.4.0)

Audit date: 2026-12-27. The catalog is metadata, not confirmation of successful live inference, model entitlement or billing. No production rollout or paid inference was performed.

## Client API

POST `{ "action": "catalog" }` to the existing authenticated `genapi` Edge Function. It returns `{catalogVersion:1,models:[{id,family,name,available,reason,contextTokens,maxOutputTokens,pricing:null}]}`. The existing origin, user allowlist and MFA checks apply before returning metadata. No route keys, provider credentials or cost rates are attached to the DTO. The three existing model aliases remain usable; their stable IDs work identically. Legacy health format is unchanged.

For text generation, send `{action:"chat",model:<stable id>,messages:[...]}`. The response adds stable `modelId`; existing `model` semantics are retained. The stable ID is not a request URL or upstream model selection override. All provider requests retain the existing fixed host, 2048 output budget, server-side authentication and per-user best-effort throttling. Newly piloted models accept only user/assistant text messages, not research or attachments, and reject mismatched or unsupported upstream responses without retries or fallback.

`available` means eligible through configured server policy; it does not certify the provider currently serves the model. The controlled reason values are `pilot_disabled` (documented candidate, not approved for use), `unverified_route` (exact route/pricing still lacks sufficient evidence), or null when eligible. Null limits mean not verified. A context ceiling is not a promise the gateway accepts a request of that size; existing smaller message constraints apply.

## Server-only audit record

Official public base rates are RUB per 1000 input/output tokens, not balance/account-specific quotes. The approved GPT-4 selection is GPT-4.1 mini. Legacy entries are intentionally not migrated to different route keys. Price is not exposed or charged by this change.

| ID | GenAPI native catalog slug | Exact documented candidate proxy model / status | Input | Output | Context / max output |
| --- | --- | --- | ---: | ---: | --- |
| gpt-6-sol | gpt-6-sol | legacy | 0.5 | 2.5 | 1050000 / 128000 |
| gpt-5-6-sol | gpt-5-6-sol | gpt-5.6-sol | 1.25 | 7.5 | 1000000 / 128000 |
| gpt-5-6-luna | gpt-5-6-luna | gpt-5.6-luna | 0.25 | 1.5 | 1000000 / 128000 |
| gpt-5-6-terra | gpt-5-6-terra | gpt-5.6-terra | 0.625 | 3.75 | 1000000 / 128000 |
| gpt-4-1-mini | gpt-4-1 | gpt-4.1-mini | 0.1 | 0.4 | 1050000 / 33000 |
| deepseek-v4-1-flash | deepseek-v4-1-flash | legacy (tariff lists DeepSeek-V4.1-Flash and -1214) | 0.0375 | 0.15 | 1048576 / 384000 |
| deepseek-v3-2 | deepseek-chat | deepseek-chat | 0.065 | 0.095 | 128000 / 64000 |
| deepseek-v3 | deepseek-v3 | deepseek-v3 | 0.2 | 1 | 64000 / 16000 |
| gemini-3-7-flash | gemini-3-7-flash | legacy | 0.09375 | 0.46875 | 1000000 / 65000 |
| gemini-3-8-flash | gemini-3-8-flash | gemini-3-8-flash | 0.1875 | 0.9375 | 1000000 / 65000 |
| gemini-2-5-flash | gemini-2-5-flash | gemini-2.5-flash-preview-04-17 (not thinking variant) | 0.075 | 0.625 | 1050000 / 66000 |
| grok-4-7 | grok-4-7 | grok-4.7 | 0.4 | 1.2 | 500000 / 500000 |
| grok-4-1 | grok-4-1 | grok-4-1-fast-reasoning (fresh API default; exact non-reasoning eligibility unverified) | 0.3125 family | 0.625 family | unknown / unknown |
| grok-4 | grok-4 | grok-4 (base, premium tariff 2x published; no premium model selection) | 0.3125 | 0.625 | 131072 total limit / unknown |
| grok-3 | grok-3 | grok-3-beta | 0.3125 | 0.625 | 131072 / 131072 |

Sources: [GenAPI price list](https://gen-api.ru/pricing), [OpenAI-compatible format](https://gen-api.ru/docs/openai-format), [payment](https://gen-api.ru/docs/payment). Per-model API cards: [GPT-6 Sol](https://gen-api.ru/model/gpt-6-sol/api), [GPT-5.6 Sol](https://gen-api.ru/model/gpt-5-6-sol/api), [Luna](https://gen-api.ru/model/gpt-5-6-luna/api), [Terra](https://gen-api.ru/model/gpt-5-6-terra/api), [GPT-4.1](https://gen-api.ru/model/gpt-4-1/api), [DeepSeek V4.1](https://gen-api.ru/model/deepseek-v4-1-flash), [V3.2](https://gen-api.ru/model/deepseek-chat/api), [V3](https://gen-api.ru/model/deepseek-v3/api), [Gemini 3.7](https://gen-api.ru/model/gemini-3-7-flash/api), [3.8](https://gen-api.ru/model/gemini-3-8-flash/api), [2.5](https://gen-api.ru/model/gemini-2-5-flash/api), [Grok 4.7](https://gen-api.ru/model/grok-4-7/api), [4.1](https://gen-api.ru/model/grok-4-1/api), [4](https://gen-api.ru/model/grok-4/api), [3](https://gen-api.ru/model/grok-3/api).

Grok 4.1 pricing is family-level; the selected documented reasoning default is eligible only for a separately approved bounded pilot, with reasoning billing unconfirmed. The older non-reasoning example is not present in the fresh API page and is not substituted. Prices are not current contractual account pricing. Cache and reasoning cost details, usage fields, rate limits and provider cancellation/refund remain unverified. Reasoning may already be included in total consumption; do not double-charge. The fixed 0.005 RUB/1000 billable-token markup is a future billing requirement, not implemented here.

## Rollout boundary

By default **no new model is callable**. `GENAPI_TEXT_PILOT_MODELS` is a comma-separated list of exact catalog product IDs, empty/absent by default. Both this setting and `GENAPI_TEXT_PILOT_USER_IDS` (comma-separated exact authenticated user IDs, absent/empty by default) must match. Neither setting accepts wildcards. The existing user allowlist and MFA still apply. Only compiled documented candidates with a known route can be enabled, and only for the explicitly listed pilot users; the catalog is per user. Existing legacy keys remain independent. Changing that setting is a separate approved deployment/pilot step and not authorized by this branch. Before enabling, verify account entitlement, exact returned model identity and price/usage with bounded owner-approved calls; use existing allowlisted account restrictions. Strict mismatches may still incur provider charges, so do not retry. This branch does not alter production function, secrets, database, web UI, or billing.
