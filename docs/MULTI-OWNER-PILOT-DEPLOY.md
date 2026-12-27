# Multi-AI owner pilot deployment
Do not merge to main or deploy until the owner approves the target project.
1. Verify target Supabase project and backup; inspect migration history and conflicts with existing public multi tables.
2. Apply only the reviewed eight multi draft migrations 202612270001 through 202612270008 in order. Do not push unrelated pending migrations.
3. Deploy genapi from work/multi-coordinator-draft-20261227 after comparing its existing chat/media routes with the deployed version. Preserve existing authentication, secrets and routes.
4. Set GENAPI_MULTI_PILOT_USER_IDS to the existing authenticated owner's UUID. Enable GENAPI_MULTI_OWNER_DIRECT=true only after migrations and function verification. Keep service role key server-side.
5. Verify multi-capabilities returns owner_direct only for owner; verify ordinary chat still works.
6. Test two available catalog models with a short prompt. Check sequential replies, history, reopening, isolation, and actual provider charges. Do not retry claimed or settlement_unknown rounds.
7. Build mobile feature/multi-ai-staging against the approved backend and test on device.
8. Disable GENAPI_MULTI_OWNER_DIRECT if any issue occurs. Preserve data and do not drop tables automatically.
Limitations: isolated CI uses mock replies and PostgreSQL auth fixture, not live Supabase or GenAPI. Archive retrieval is lexical, not guaranteed semantic recall. Automatic memory extraction and legacy history import are not enabled. New billing and authentication are deferred.
