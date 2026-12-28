# Owner-only web preview publication — 2026-12-28

Owner approved a separate read-only page. Main 47fc6d2359f5e06f8b701a43656efcce8e493e56 (parent b918662c5aaeba2bdf0bc523dc354c37fde52aae) adds exactly 13 static files. Existing index, auth and profile are unchanged. Pages deployment 52379488817 completed successfully. URL: https://d-ekimov.github.io/AI_Studio3.0/owner-preview.html.

Gallery Edge v3: 48816f7251cd904c4466c9bb99cc13f13aecbbf7427d61bcf8bda29d067b354c, verify_jwt=true, readOnly=true, exact source readback. Two changes from v2: exact verified Pages origin and exposed content headers. Actual HTTP run 52379331848: permitted OPTIONS 204, foreign OPTIONS 403 with no allow-origin, anonymous POST 401, foreign POST 403. The owner wallet and gallery pilot lists remain exactly one matching owner each; session gate disabled and payment/spend/deposit flags disabled. No DB changes or paid requests.

Actual Pages verification run 52379593038 logged OWNER_WEB_LIVE_STATIC_EXACT_PASS (all 13 new static files and three old files matched source) and OWNER_WEB_LIVE_BROWSER_ANONYMOUS_DENIED_PASS (clean Chrome, both gates denied unauthenticated access). Workflow final exit was due only to temporary Chrome profile cleanup race after test pass; separate cleanup remediation follows. Actual signed-in owner's physical test is pending. No commercial or write rollout.
