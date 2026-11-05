# Next agent orchestration

This policy lets an active coding-agent session choose specialist roles and models without repeated user decisions. Custom agents are defined in `.codex/agents/`; those files are the source of truth for model IDs and effort. Jev is not used.

## Starting a session

Ask: **“Act as next_coordinator. Work on the next ready Next V2 task, delegate using the repository roles, and bring me a tested PR.”**

A compatible local Codex client loads project custom agent files. To choose the parent explicitly, launch `codex -m gpt-6.1-sol`, then give that instruction. Selecting the coordinator role in prose does not itself replace the parent model. In hosted clients the coordinator reads role files and uses available delegation tools explicitly. If the host cannot select a model, it must report the actual limitation.

These configurations operate inside an active session. They do not install a persistent scheduler, start agents on merge or enforce billing limits. Local client support, model access and credentials must be verified before dispatch.

## Routing policy

Apply these rules in order; high-risk work takes precedence over a simple-looking task title.

| Work | Role |
|---|---|
| Contracts, auth design, data migration strategy, conflicting requirements, repeated difficult failures | next_architect |
| Swift/SwiftUI, local persistence, recurrence, widgets, App Intents | next_native |
| Server schema, mutation API, authorization implementation, sync protocol, durable runs | next_backend |
| Provider capability experiments, MCP adapters and assistant integrations | next_connector |
| Visual/UI inspection | next_visual |
| Code discovery and dependency mapping | next_explorer |
| Straightforward docs and evidence summaries | next_docs |
| Independent final review | next_reviewer |

The coordinator defaults to Sol. Implementation uses Sol; exploration/docs use Luna; architecture/review use Astra; visual inspection uses Terra. Risky implementations receive architect advice before a worker edits. Unknown scope defaults to Sol exploration, with escalation if required.

## Dispatch protocol

1. Read AGENTS.md, the working agreement, task catalog and remote progress. Reconcile expired claims and review queues before new work. Never infer acceptance from a merged planning PR.
2. Select dependency-ready work within the user's request. If no task is ready, report the concrete prerequisite; do not alter dependencies or fabricate acceptance.
3. Inspect shared files as well as logical resource reservations. Use separate worktrees/branches. Keep at most three concurrent workers and one editing worker per task. Parallelize only independent scopes.
4. Choose a role using the table. Give the worker an assignment packet: task ID, acceptance criteria, base SHA, worktree path, branch, unique actor label, allowed files/resources, contract references, test commands and expected output. For read-only advice identify the owning worker; advisers do not claim the same task.
5. The implementation worker claims successfully before editing, starts the task and heartbeats at least hourly. The coordinator verifies the claim before relying on work. Never have coordinator and worker independently claim the same task.
6. Log role/model selection in the worker's existing progress note, e.g. `role=next_native; requested_model=gpt-6.1-sol; actual_model=unknown; reason=native repository implementation`. Use actual model metadata when exposed; do not infer it from the requested setting. Existing note events require no catalog/schema changes.
7. Require committed changes, checked acceptance evidence, exact tested SHA, results and limitations. The worker submits review through the existing CLI.
8. Dispatch a fresh reviewer with the exact commit, diff, criteria and test evidence. Reviewer returns findings; it does not edit the patch. Return defects to the owner using the documented request-changes/reclaim workflow.
9. Present the tested PR. Accept only after independent acceptance and authorized integration, using a reviewer identity and integrated commit evidence. Report done, in review, blocked and next action accurately.

## Escalation and stopping rules

Workers make at most two materially different repair attempts on the same failure. On the second failure, preserve evidence and ask the coordinator for architect diagnosis. Do not rerun identical failures indefinitely.

Escalate immediately for conflicting contracts, potential data loss, authorization ambiguity, or a task whose required context cannot be established. Architect advice is bounded to one investigation; if unresolved, log a blocker and ask the user the concrete product/environment question.

When changing an implementation owner, stop the old worker, preserve/push work, record a handoff and release its claim before the replacement claims. Do not let two agents edit the same worktree during escalation.

A session defaults to one implementation package plus its review unless the user requests a larger batch. Respect any explicit spend/time budget. At most three workers and two repair attempts limit work but are not a dollar cap. If usage metadata is unavailable, report cost as unknown.

If a model is unavailable: use Sol for Luna/Terra work when suitable, with a logged reason; use the current model for coordination if capable. For Astra-required high-risk review or decisions, report the unavailable capability and leave that gate pending rather than silently downgrade. Do not ask for model preferences on normal successful routes.

## Assignment and result format

Assignment:
- Task ID / role / unique actor label
- Requested model and reasoning effort
- Goal and acceptance criteria
- Base commit / branch / worktree
- Allowed scope and reserved resources
- Relevant contracts and source links
- Verification commands and expected evidence

Result:
- Task ID / role / requested and actual model (or unknown)
- Outcome: ready for review / blocked / needs escalation
- Commit and changed files
- Acceptance evidence and test results
- Findings, limitations and next action

## Validation and maintenance

Validate TOML parsing and required agent fields before changing role files. Test real model availability and a disposable delegated read-only task in the target client before relying on orchestration. This PR does not claim a live multi-model execution test.

Update a role's model/effort centrally when availability changes; task definitions should refer to roles rather than pinning model IDs. Maintain explicit scope and review independence even when one human operates all agents.

Official configuration reference checked 2026-11-04: https://learn.chatgpt.com/docs/agent-configuration/subagents

## Gemini subscription contributor

See [GEMINI_WORKER.md](GEMINI_WORKER.md) for the external Gemini work lane. Refresh `tools/gemini_queue.py` from live progress, prioritize review of its outputs and replenish bounded candidates. The Gemini session may process multiple independent tasks sequentially until quota, blockers, no ready work or the two-review cap stops it. This is the explicit batch exception to the default one-package session above. Actual launch/authentication occurs in the user's Antigravity or Gemini CLI client.
