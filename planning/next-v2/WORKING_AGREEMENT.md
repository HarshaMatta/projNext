# Working agreement: humans and agents

## One catalog, one live state, separate code branches

`tasks.json` defines task IDs, dependencies, acceptance and logical resource reservations. The `coordination/next-v2` branch stores the authoritative live state and one immutable JSON event per change. Feature branches store implementation, tests and task evidence. Never merge the coordination branch into main or rebase/force-push its history.

The CLI commits state and its event atomically in one Git commit. It attempts a non-force fast-forward update. If another worker wins first, it reads the new state, revalidates ownership/dependencies/resources, and retries. This prevents lost updates among clients following this protocol. Duplicate claims cannot both succeed. Separate tasks can proceed concurrently, although their brief status writes serialize.

Reservations are declared logical scopes, not automatic file locks. Before claiming, check likely shared files and add a reviewed reservation if the catalog omits a collision. Separate branches/worktrees prevent working-directory collisions. All integration still requires normal PR review and conflict resolution.

## Setup and identity

Use Python 3.10+ with standard library only. Check out the planning branch until it merges; thereafter use main. Supply `GH_TOKEN` or `GITHUB_TOKEN` from your credential manager: repository Contents read for reports, Contents write for transitions, and access to the private repository. Use a user credential that supports `GET /user`; GitHub App installation tokens require an identity adapter and are not supported by this first CLI. Do not paste secrets into logs or commands.

Identity is `<authenticated GitHub login>:<agent label>`. Humans can use `--agent human`; give every concurrent agent a unique stable label such as `native-storage-01`. Never share a label between simultaneous workers. A label is attribution, not an access-control boundary. Humans operating several agents remain accountable for those agents. Independent review is a team rule; the CLI only rejects the exact same contributor identity and does not prove human independence.

```bash
python3 tools/next_progress.py status
python3 tools/next_progress.py status --json
python3 tools/next_progress.py log NX-001
```

The report includes all tasks, dependencies, reservations, owners, branch, lease expiry, blockers, evidence and next action. It reads remote state each time; it is not a cached dashboard or a background service. No task is complete merely because its implementation steps are checked off locally.

## Standard work cycle

After NX-000 is accepted, a native worker could run:

```bash
python3 tools/next_progress.py claim NX-001 --agent native-01 --branch work/NX-001-baseline --next "Capture synthetic migration fixtures and record native build baseline"
python3 tools/next_progress.py start NX-001 --agent native-01
python3 tools/next_progress.py note NX-001 --agent native-01 --note "Fixture inventory complete; recurrence cases remain" --next "Add recurrence fixtures and run native baseline"
python3 tools/next_progress.py heartbeat NX-001 --agent native-01
```

Create the named feature branch/worktree yourself; the progress command records it but does not create it. Start only after `claim` succeeds. Claims default to four hours, configurable from 15 minutes to 24 hours. Heartbeat at least hourly and after a significant checkpoint. Progress transitions also renew the lease. Do not renew abandoned work indefinitely.

At each meaningful checkpoint, add a `note` with what changed, what you tested, and the next action. Add `--evidence https://...` for a commit, PR, CI run or durable artifact. Never put access tokens, private customer content or personal vault data in the event log.

Before review, copy `templates/TASK_EVIDENCE.md` to `planning/next-v2/evidence/NX-001.md`, fill it in, check each acceptance item and commit it with the implementation. Use the task ID in the PR title. Record the exact tested SHA; resolve conflicts and rerun relevant checks after integration changes.

```bash
python3 tools/next_progress.py review NX-001 --agent native-01 --evidence https://github.com/HarshaMatta/projNext/pull/123 --next "Reviewer: verify fixture coverage and native build evidence, then merge"
```

The example PR number is a placeholder; use the actual PR. Review submissions retain the original owner and reserve resources until accepted or returned. A reviewer verifies acceptance, reviews code, checks CI and merges through the normal repository workflow before accepting the task:

```bash
python3 tools/next_progress.py accept NX-001 --agent reviewer-01 --note "Acceptance verified and integrated; see merged commit" --evidence https://github.com/HarshaMatta/projNext/commit/ACTUAL_SHA
```

The CLI validates evidence shape, not whether a PR was actually merged or its checks passed. The reviewer must verify those facts. Never enter placeholder URLs. A different agent label alone does not make a rubber-stamp review acceptable.

To return work, use `request_changes` with `--note` and `--evidence`; it resets the task to planned and releases ownership so someone can claim the correction. The event history and previous evidence remain.

## Block, pause and hand off

```bash
python3 tools/next_progress.py block NX-001 --agent native-01 --note "Need access to a Mac build runner" --next "Coordinator assigns a runner; fixtures are on the recorded branch"
python3 tools/next_progress.py release NX-001 --agent native-01 --next "Continue from the last committed fixture set; native baseline still needs a Mac"
```

A blocked task keeps its reservation until the lease expires or it is released. Use `start` after resolving the blocker. Release explicitly if another person should continue. Commit recoverable work and include a handoff before stopping. Progress events do not back up uncommitted working files.

On an expired claim, inspect the event log, recorded branch and open PR first. Contact the prior worker where possible; do not assume its unmerged code is disposable. Stop the old worker before reusing its worktree. A new claim can take over an expired task if dependencies/resources permit. The old worker's writes will fail because its lease/identity no longer owns the task. Copy or cherry-pick useful work intentionally and record what was preserved.

## States and evidence

| State | Meaning | Exit |
|---|---|---|
| planned | No live owner | Claim after dependencies accepted and resources free |
| claimed | Owner has a temporary lease | Start, block, release, or submit review |
| in_progress | Implementation underway | Checkpoint, block, release, review |
| blocked | Owner is waiting on a recorded obstacle | Start when resolved, release, or expire |
| in_review | Evidence submitted; scope still reserved | Separate reviewer accepts or requests changes |
| done | Acceptance checked and integrated | Follow-up correction is a new task, not erased history |

A task may expire without its status changing. `CLAIM EXPIRED` is shown explicitly. `done` is a count of work packages, not a percentage of estimated effort. The original checkboxes in TASKS.md remain the acceptance specification; the per-task evidence file carries checked results, and shared state carries actual completion.

## Coordinator routine

At the start of each work session:

1. Read `status`; resolve expired claims and review queues before creating overlapping work.
2. Assign dependency-ready work by lane. Keep one owner per task. Split a package before assigning multiple independent implementers to it.
3. Review blockers and provider capability evidence. Never bypass dependencies to make a status report look better.
4. At merge time, check task evidence against the integrated SHA and accept only the verified scope.
5. At phase gates, update decisions, capability matrix and release risks. Log changes with durable links.

Reviewers must not claim the same task simply to review it; `accept`/`request_changes` operate directly on in-review work. For a reviewed task with no available reviewer, assign one rather than releasing its reservation by editing JSON.

## Catalog changes and recovery

The catalog hash deliberately prevents clients using different definitions from changing state. For this first version, catalog reconciliation is a maintainer operation, not an automatic CLI command:

1. Pause new progress writes and finish/stop in-flight clients; announce the maintenance window.
2. Review and merge the catalog/checklist change. Keep existing IDs and accepted history; add IDs for new scope. Do not delete or repurpose existing IDs. Check that new dependencies do not invalidate completed work or form a cycle.
3. Read the latest coordination head and state. Preserve every existing task record and event ID. Add new tasks using `initial_state(new_catalog)` defaults; update `catalog_sha256` with `catalog_digest(new_catalog)`.
4. Increment revision and append an immutable `catalog_reconciled` event containing old/new hashes, catalog commit, actor, timestamp and rationale. Commit state+event on the read head and fast-forward without force. On rejection, re-read and recompute; do not overwrite intervening writes.
5. Verify status from a checkout with the new catalog, then resume writers. Old checkouts will fail closed until updated.

These steps require a maintainer comfortable with Git data operations; request that maintainer rather than changing the hash to silence an error. An automated migration command is a follow-up improvement.

If a request times out, inspect status/log before retrying a new command. Within one invocation an event UUID makes response-loss retries idempotent. Across separate invocations new UUIDs are generated; a repeated claim may correctly fail because the first succeeded. The log is the source of evidence.

On corruption or accidental ref edits, stop writers, identify the last valid commit, preserve all intervening evidence, and repair with a new forward commit reviewed by a maintainer. Never silently rewrite history. Direct branch edits can bypass the protocol; branch protections and repository permissions are complementary controls. CLI unit tests simulate contention and response loss; an authenticated two-client remote smoke test is part of NX-000 acceptance before broad team use.
