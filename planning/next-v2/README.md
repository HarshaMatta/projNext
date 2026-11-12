# Next V2 delivery hub

**Direction:** a structured task workspace that receives updates from personal AI assistants. Markdown is a legacy import format, not the V2 source of truth.

Start with [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md), then [WORKING_AGREEMENT.md](WORKING_AGREEMENT.md). [TASKS.md](TASKS.md) contains implementation checklists. [tasks.json](tasks.json) is the machine-readable scope and dependency catalog.

## Live progress

The authoritative progress state is on the separate [`coordination/next-v2` branch](https://github.com/HarshaMatta/projNext/tree/coordination/next-v2/coordination/next-v2). It is independent of feature branches and contains `state.json` and immutable event files. GitHub commit history records every transition. No product task is marked done merely because a plan exists.

```bash
python3 tools/next_progress.py status
python3 tools/next_progress.py status --json
python3 tools/next_progress.py log NX-000
```

Commands require a GitHub token in `GH_TOKEN` or `GITHUB_TOKEN` with access to this private repository; writes require Contents write permission. Use a fine-grained repository-scoped token. Never put tokens in commands, files, screenshots, or event text. A person or agent uses their operator's authorized credential, with a distinct `--agent` label for attribution.

The live report shows completion, reviews, blockers, dependency-ready tasks, expired claims, owners, evidence, and next actions. Counts are task counts, **not estimates of effort or percent of product value delivered**. Platform support claims require recorded experiments.

## First run

1. Review the planning PR and NX-000 evidence. A reviewer can mark NX-000 done after accepting the plan.
2. Claim a dependency-ready task before editing. Use separate worktrees/branches for concurrent work.
3. Log progress and heartbeat while working. Submit evidence and a PR before review.
4. A different contributor identity closes a task only after checking its acceptance checklist and integration evidence.

See [WORKING_AGREEMENT.md](WORKING_AGREEMENT.md) for exact commands and takeover rules. These are repository coordination tools, not a background scheduler or an agent launcher.

## Document roles

| File | Purpose |
|---|---|
| IMPLEMENTATION_PLAN.md | Goals, architecture, phases, release gates |
| TASKS.md | Check-off criteria and implementation steps per task |
| tasks.json | Stable IDs, dependencies, resource reservations, acceptance criteria |
| WORKING_AGREEMENT.md | Human/agent collaboration and progress protocol |
| DECISIONS.md | Accepted direction and unresolved architectural choices |
| CAPABILITY_MATRIX.md | Evidence requirements for each assistant integration |
| templates/ | Per-task acceptance record and handoff format |

Historical root plans describe the V1 Markdown implementation. For V2, this hub takes precedence. Historical documents are retained for migration context, not used as current release evidence.

The [Inbox pilot promise](INBOX_PILOT.md) defines supported-action criteria and the evidence required for each native and assistant entry point.
