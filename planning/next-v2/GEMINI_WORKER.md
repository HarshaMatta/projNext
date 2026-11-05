# Gemini parallel work lane

The goal is to turn Harsha's existing Google AI Pro allowance into reviewed Next deliverables. Gemini runs in Antigravity or Gemini CLI using the subscribed Google account; the existing Codex coordinator manages architecture, cross-task integration and review.

## Start once per working session

1. Check out this PR branch (or main after merge) in a separate clone/worktree. Open it in Antigravity or Gemini CLI and sign in with the Google account holding AI Pro. Verify the plan and model in the client's UI. Gemini 3.8 Flash is the requested model; availability in one API does not establish access in every client.
2. Keep Antigravity credit overage set to Never for subscription-only work. In Gemini CLI use Google sign-in rather than assuming an API key spends subscription allowance. Provider quotas remain the authority; the queue cannot inspect your subscription balance.
3. Make repository-scoped GitHub credentials available through your credential manager for the progress CLI and normal Git access. Never paste credentials into model prompts or progress notes.
4. Paste the kickoff prompt below. In Gemini CLI, GEMINI.md supplies project instructions. In Antigravity explicitly ask it to read the file; this does not assume that product automatically loads the same context filename.

> Read GEMINI.md and act as the Gemini worker for Next. Use the Gemini 3.8 Flash option available on my subscribed account. Run tools/gemini_queue.py and work through eligible tasks one at a time. Claim each task, use a separate worktree, run meaningful checks, submit a PR with evidence, then pick the next eligible task without asking me which task to choose. Stop at quota exhaustion, a blocker, no eligible work or two pending Gemini reviews. Do not enable paid API fallback or credit overage. Report completed work, PRs, blockers and the next action.

## Live queue

`python3 tools/gemini_queue.py` reads the authoritative coordination branch and prints one assignment packet. It performs no writes and launches no model. The worker must claim through the existing CLI, whose atomic transition resolves races with Codex or people. Do not use an offline snapshot to authorize work.

`planning/next-v2/gemini-queue.json` is the coordinator-maintained priority list. It does not duplicate task status or change the task catalog hash. The queue checks prerequisites, live ownership, review reservations and a global two-PR Gemini review cap. An existing Gemini claim must be inspected/resolved before new tasks are selected.

Initial candidates:

| Task | Useful output | Gate |
|---|---|---|
| NX-006 | Real CI from verified native/backend build commands | Existing baseline accepted; Mac checks need a Mac runner |
| NX-004 | Gemini/Apple capability experiments and dated limitations | Actual account/device access; research alone is not full acceptance |
| NX-002 / NX-003 | Provider experiments and reproducible integration findings | Required provider access; do not invent results |
| NX-023 | Bounded task/project UI conversion | Native repository and import prerequisites accepted |
| NX-031 / NX-033 / NX-034 | Connector setup, integration behavior and tests | Respective APIs/adapters/spikes accepted |

Read task acceptance before claiming. If a prerequisite environment is missing, log the concrete blocker rather than repeatedly burning requests on it. The coordinator can replenish the priority list with other bounded catalog tasks after inspecting current code and capacity. Split oversized packages through the established catalog-reconciliation process.

## Keep the lane supplied

At each coordinator session, inspect Gemini-owned work first: review its pending PRs, resolve blockers and keep two or three dependency-ready candidates queued when possible. Prefer Gemini for work in this queue before assigning equivalent work to a paid API-backed worker. Gemini counts toward the three-worker total in the orchestration policy.

Use one external Gemini worker at a time. It can keep selecting work in an active session; a closed client or sleeping machine does not continue work merely because these files exist. A persistent scheduled runner is not installed by this PR. Resume by reopening the client and using the kickoff prompt; it reads live progress and does not restart accepted work.

The coordinator must not infer a paid-plan balance from token counts. Record actual model, client, test outcomes and review defects. Compare useful accepted work and repair effort, not the percentage of quota consumed. Idle time is appropriate when all useful work is blocked or awaiting review.

## Validation and sources

Queue unit tests cover dependencies, reservations, existing ownership, review backpressure and stale catalogs. An authenticated Gemini run remains a local setup check; these files do not establish account access or start a worker.

Official references checked 2026-11-05:
- https://geminicli.com/docs/resources/quota-and-pricing/ — Google sign-in subscription quota versus API routes.
- https://support.google.com/googleone/answer/14534406?hl=en — Antigravity baseline quota and credit overage settings.
- https://ai.google.dev/gemini-api/docs/models/gemini-3.8-flash — requested model identity; not proof of client entitlement.
