# Multi AI implementation roadmap
Work on staging branches only; no production deployment or paid provider calls until explicitly approved.
- [x] Initial lexical memory selector and round planner/runner.
- [x] Recent history selector: economy 100, standard 200, extended 500; preserve original history.
- [x] History tests and CI configuration (execution not yet verified).
- [ ] Integrate recent history and authorized memory into participant context; preserve current-round replies.
- [ ] Align gateway and mobile limits; use verified model token limits and explicit cost budgets, not blindly larger requests.
- [ ] Durable Supabase round state with atomic claims and no automatic retry after uncertain settlement.
- [ ] Full original conversation storage, branch and participant isolation, provenance, memory extraction, lexical and semantic retrieval (pgvector, embedding model/version).
- [ ] Server-side authorization and RLS; no service credentials in mobile.
- [ ] Mobile settings and coordinator integration, cancellation and partial outcomes.
- [ ] Test 5000+ messages, isolation, concurrency, crash recovery, billing, migration and rollback.
- [ ] Review actual CI results; prepare Supabase deployment instructions, do not deploy yet.
