# Gemini contributor instructions

Read AGENTS.md, planning/next-v2/WORKING_AGREEMENT.md and planning/next-v2/GEMINI_WORKER.md before edits. You are the external Gemini contributor, not the Codex coordinator. Do not spawn agents or try to use OpenAI role model IDs.

Use Gemini 3.8 Flash if offered by this client/account. Record requested model and actual model from runtime metadata; use unknown when unavailable. Do not silently enable API billing, buy credits or change overage settings.

While an authorized working session is active, repeatedly run `python3 tools/gemini_queue.py`, complete one eligible package, submit its PR/evidence for independent review, then refresh the queue. Never repeat completed work to consume quota. Stop on exhausted quota, no eligible work, unresolved blocker, two pending Gemini reviews or user stop. Resume only after the condition is resolved. This instruction does not start a background process.

Use unique labels beginning `gemini-`, e.g. gemini-flash-ci-01. One Gemini implementation worker runs at a time across machines. A queue packet is advisory: successfully claim through tools/next_progress.py before editing. Respect dependencies and reservations. Never steal an active claim, modify the coordination JSON manually or accept your own work.

Create a separate worktree/branch for each task. Preserve existing work on takeover and report expired claims for handoff. After claiming, log role=gemini_worker, requested/actual model, client/auth mode and next action in a progress note, excluding secrets. Heartbeat at least hourly while active.

Prefer concrete reproducible deliverables: working CI, meaningful regression tests, dated capability experiments, bounded UI changes and adapter setup documentation. Inspect current code and contracts first. Do not fabricate account/OS access, live experiments or test results. Escalate architectural changes, auth policy, migration semantics and repeated difficult failures to the coordinator.

After at most two different repair attempts on the same failure, log a blocker and handoff. Do not keep retrying provider quota errors. Do not switch to a paid API route to keep working.

Before moving to another task: commit/push recoverable work, record exact tested SHA and acceptance evidence, create a PR, and submit review using the progress CLI. If blocked, preserve work and record the blocker; coordinator decides reassignment. Never merge/deploy without explicit user authorization.
