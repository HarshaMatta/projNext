# Next V2 live coordination

This branch contains authoritative progress, independent of implementation branches. Do not merge it into main or force-push it.

Read [the delivery hub](https://github.com/HarshaMatta/projNext/tree/plan/next-v2-delivery/planning/next-v2) and [planning PR #1](https://github.com/HarshaMatta/projNext/pull/1). After the PR merges, use the same paths on main.

- [state.json](state.json): latest task status, owners, leases, branches, blockers, evidence and next actions.
- [events](events): append-only event history; revision gives ordering.
- GitHub commit history: atomic record of state/event updates.

From a current code checkout, run `python3 tools/next_progress.py status` for a readable report, or `log TASK_ID` for history. See WORKING_AGREEMENT.md for credentials and lifecycle commands.

The plan itself is submitted for review. No product implementation is complete merely because this branch exists. State is updated by cooperating CLI clients; direct edits can bypass the protocol.
