# Synchronization phase A: review only

Exact source order: legacy route barrier, dispatch drain, canonical metadata, revision reads. The builder checks source Git blob hashes and always ends in ROLLBACK. No production migration is produced. It must not be used to activate a pilot: the actual provider deployment, canonical turn/delete, workspace, attachments and subsequent native Multi phase remain separate dependencies.

The metadata-only fingerprint query and expected aggregate snapshot record a verified read-only production observation. Recompute and compare all fields before reviewing any new real migration. The fingerprint is not a data backup; current protected data and object bytes and a tested restore are separately required. No account IDs, raw content or credentials are included. A mismatch stops the rollout. Never automatically convert rollback output into a production commit.
