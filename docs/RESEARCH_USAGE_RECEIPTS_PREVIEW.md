# Research usage evidence preview (not deployed)

Base: fc4ac299b26485b3af036c0fda7352bf60ef799f. No production changes, paid calls, credentials, migrations or mobile changes.

Existing `research_calls.usage` is nullable JSONB and server-only (see 202611100002_research.sql). No schema migration is necessary. A staged code review and separate approval are required before deployment; all tests here use fake providers/stores.

## Contract v1 (internal data only)

Every new plan and analyse DeepSeek call has its existing unique row (`step_key=plan|analyse`, `reserved=0` for the *Tavily credit reservation*, not free AI tokens). Store a minimal usage envelope before interpreting content or advancing the existing queue RPC:

```json
{"version":1,"provider":"genapi","model":"deepseek-v4-1-flash","stage":"plan","unit":"tokens","status":"reported","reconciliation_required":false,"tokens":{"prompt_tokens":100,"completion_tokens":20,"total_tokens":120}}
```

Only finite nonnegative safe integer counts explicitly reported by the provider are accepted. Prompt/completion pair is required for reported status; an explicitly supplied total must be valid and consistent. Total is optional and is never synthesized, even if the pair is available. Partial valid evidence stays visible as reported counters with overall usage status unknown. No text-derived token reconstruction, raw response metadata, prices or currency conversion.

Tavily search/extract requests already send include_usage=true. Usage row now distinguishes exact provider credit count from the conservative legacy accounting fallback:

```json
{"version":1,"provider":"tavily","stage":"search:0","unit":"credits","status":"unknown","reconciliation_required":true,"reported_credits":null,"reserved_credits":1,"accounting_credits":1,"accounting_basis":"reservation_fallback"}
```

Accept reported nonnegative finite credits (including 0 and fractional values); null, strings, negatives, non-finite/out-of-range values are unknown. A reported amount above reservation remains intact and requires reconciliation; existing finish RPC still halts progression for over-reserve usage. Never assume a failed or missing response was free. The numeric `actual` column and `p_actual` remain the **legacy accounting value**, not proof of actual expense if the envelope says fallback. Baseline reservation/spent/monthly/24h limits, web/deep stage counts and answer limits are unchanged.

For grounded answer/verification (existing compound single row), preserve `usage.answer` and `usage.verification` as the validated reported token counters or null, and include `usage.receipts.answer` / `usage.receipts.verification` as independent envelopes including actual model and stage. Save draft receipt before verification; record pending verification before dispatch, and persist its result evidence before interpreting verdict. A failed/malformed verification cannot erase reported draft usage. Null stage means no stored evidence, NOT zero tokens.

## Failure and concurrency

Each worker stage still reserves via existing unique `research_begin_call` before provider dispatch and finishes with existing `research_finish_step`. Persist usage first with a separate PATCH bound to exact call id + job id, guarded on requested/unknown status and NULL usage, requiring exactly one matching returned ID. If this write is missing or ambiguous, do not advance or resubmit provider; mark unknown/retain existing lease safeguards. A transport/parse failure records unknown usage and requested->unknown; a received usage receipt survives later invalid content. No automatic provider retries, no additional provider calls. Grounded answer writes are status-guarded so an uncertain response cannot overwrite a settled answer. Empty extract cancellation guards preserved.

If the worker is killed before writing usage, existing lease/unknown status or old null usage row means reconciliation is needed; do not treat null as zero or backfill fabricated counts. Reported usage is provider-reported unit evidence only, not a fully reconciled charge. Account-specific tariff, provider billing reconciliation, monetary reservation and user-visible cost history belong to a future separately reviewed ledger phase. Current code does not perform currency conversions or price calculation.

The existing web HTTP status response, access control, client behavior, sources and citation rules are unchanged. Legacy rows remain unchanged; consumers must handle absent version/receipt fields conservatively as unclassified, not as true actual usage. Existing RLS keeps ledger inaccessible to browser; no new API exposes receipts or secrets.

## Verification

Isolated GitHub Actions branch only: existing GenAPI, text catalog, attachments, research and new usage-receipt tests. No production workflow or deployment.
