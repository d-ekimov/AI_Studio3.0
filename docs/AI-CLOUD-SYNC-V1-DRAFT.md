# AI Studio cloud sync v1 — staged draft (27 December 2026)

**Not deployed. No actual user records exported/imported. No device action, no APK.**
Base: `fc4ac299b26485b3af036c0fda7352bf60ef799f`. This branch holds a draft outside
`supabase/migrations` to avoid accidental application. It needs owner-approved rollout,
a native Supabase integration rehearsal, fresh schema comparison, backup/restore test
and verified mobile authorization first.

## Actual read-only metadata and legacy compatibility

The RAVDIC main database reports PostgreSQL 17.11, RLS on all six AI chat/message/project/task
tables. Existing chat and message ownership predicates are direct owner / parent owner.
The existing source migration `202611100002_research.sql` already installs the 
`check_message_research()` guard: it checks research owner, exact ordinary/multi chat, and
source citations. Read-only live trigger metadata confirms both research guards and both
attachment guards are enabled. No duplicate research policy proposed.

Task insertion/update currently checks only its own user ID; `project_id` references
`ai_projects(id) ON DELETE SET NULL`. Our isolated PostgreSQL fixture reproduces the
cross-owner association and verifies restrictive policies prevent new incorrect links
while preserving own/null project behavior. Existing bad links, if any, are not repaired
automatically: use an owner-approved count-only preflight and review affected records
before any production correction.

The existing multi message `model_key` check admits only chatgpt/deepseek/gemini.
Old web reads exact legacy keys and does not understand new IDs. No constraint removal,
no new model substitution. Draft imports only the three previously supported models
using exact aliases from the current client. New models remain local until additive
catalog/history compatibility exists. Future migration: stable model identity and 
display-name snapshot in new nullable columns, retain old legacy key for old supported
rows; use an authoritative server catalog reference for new IDs (keep retired records),
explicit compatibility reads/writes before enabling new-model cloud history. Do not
silently map a new model to an old one.

Existing web project cards interpolate icon/color/state into markup. Project/task
import is deliberately deferred until renderer-safe explicit field allowlists and local
project ID mapping are tested; do not transmit an arbitrary project icon or state as
HTML, silently truncate data, or default incompatible fields.

## Implemented narrow contract

`ai_sync_import_v1(namespace, kind, local_id, payload, confirmed, temporary)`,
SECURITY INVOKER, fixed empty search path; auth.uid from the actual signed-in user and
existing RLS. No client-supplied user ID. Only authenticated may execute. The mapping
stores metadata and target ID, no duplicated message contents; authenticated can
select/insert only own valid target bindings, never update/delete. It is not a trusted
billing or identity ledger; direct caller-owned inserts are within that user's own
RLS privileges and cannot grant any additional access. Missing target stays a conflict.

- namespace: persistent random device/import UUID scoped by authenticated UID; keep
  namespace/local IDs unchanged on retries and record them in the backup manifest.
- `kind=chat`: payload exactly `{title,model}`, only 3 legacy-compatible model IDs.
- `kind=message`: exactly `{chat_local_id,role,content}`, existing mapping to own chat.
  No attachments, citations, research IDs, memory, or hidden system messages.
- `confirmed=true` only after a visible user confirmation AND immutable local backup
  (future client gate, tested separately). This boolean cannot independently prove
  human consent, and server cannot know a malicious client mislabeled a temporary
  chat; current draft excludes true/null and future client must never enqueue temporary.
- `created` returns the new server UUID; `replayed` returns the same UUID only if the
  row still matches the input and ownership; `conflict` requires human resolution and
  leaves originals untouched. `parent_missing`, `invalid`, `consent_required`,
  `temporary_excluded`, `unsupported_model` are non-writing outcomes.
- The RPC locks the caller-scoped source identity and inserts target plus mapping
  in one transaction. Parent row locks protect against concurrent deletion. Unique
  keys protect duplicates; an unexpected transaction error rolls back both writes.
  Test two independent concurrent sessions in CI. No retries of paid generation.

## Future client and deployment boundaries

Present local backup digest, exact row counts/unsupported fields, account identity and
explicit import consent. Keep originals after server acknowledgement, reconcile map
receipts and compare expected content. On conflict, show both versions or explicitly
copy to a new identity; never overwrite/delete or automatically re-upload deleted rows.
No cloud synchronization yet on mobile, no Realtime, full branch history, pins/archive,
projects/tasks, file/attachment or memory migration, no import of signed-in or legacy
local histories from current app. Cloud download/pull, bidirectional edit CAS, project
snapshots, gallery, attachment isolation, memory billing and full cross-device checks
are separate future contracts. Preserve IDs or mapping for every supported entity.

Rollback plan for an eventual deployment: first revoke authenticated RPC EXECUTE and
stop new import clients; keep imported rows and map receipts, never erase them to
roll back a release. Assess role policies and existing rows with owner before changes.
Do not apply this draft to production or Staging.

## Test evidence and limits

Branch-only GitHub Actions uses isolated PostgreSQL 17 synthetic schema, matching
observed relevant legacy columns/defaults and RLS shape. Applies exact repo research
migration and baseline/task gap proof, then the draft and SQL assertions under two
synthetic authenticated identities. Concurrent separate DB sessions test one create
and one replay. No production endpoint, secret, personal data or paid request. The
fixture is not a complete hosted schema clone (e.g. actual storage attachment policy
requires Supabase storage integration). Hosted PostgREST/RLS and actual Android
acceptance remain unverified. Relevant documentation:
[Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security),
[Postgres CREATE POLICY](https://www.postgresql.org/docs/current/sql-createpolicy.html).
