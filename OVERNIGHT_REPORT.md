# Next overnight report · 14 December 2026

## Executive summary

**Hold release.** [PR #117](https://github.com/HarshaMatta/projNext/pull/117) and the complete [MVP specification](https://github.com/HarshaMatta/projNext/blob/6726d58d0d929a83e1702c7575cc81ec7581f980/planning/next-v2/MVP_RELEASE_PRD.md) govern this run. The first SQLite regression exposed two separate failures. The repository blocked a ticket in a queued project. After allowing capture in isolation, rejection still sent the ticket and session. Both conflict and permission cases now pass locally, including relaunch, an unrelated errand and byte-identical retry.

## Work log and checklist

- [x] Read all 290 lines at 6726d58. Verified main and PR head again after the session interruption.
- [x] Inspected all 34 worktree entries, including nine missing temporary paths. Left prior branches, modified files, index contents and receipts in place. Isolated NX-066 in codex/next-mvp-sync with owner mvp-sync-01a272c5. The prior claim expired at board revision 393.
- [x] Reproduced AD-02 and R1 failures with synthetic records. Ran four focused regression functions after the fixes.
- [ ] Verify two SQLite clients with the PostgreSQL gateway, native regression, compatibility, and restore.
- [ ] Resolve independent review findings. Publish draft PR with commit evidence and record handoff.
- [ ] Complete signed device acceptance, structural work, recurrence, and Project View under the dependency gates.

## Preserved branches and commits

| Branch | Commit | Finding |
| --- | --- | --- |
| origin/main | e0dfe6b5e658b8840e46f6ea343a58c445a57a2e | Verified GitHub base. |
| codex/next-make-time | c4dedbd3e3d729f74af5ebf2fa984760ac3bdf63 | Contains main plus 34 commits, including 947f8f2 and 6877a09. Its modified NX-003 receipt stayed behind. This is the implementation base. |
| codex/nx066-finish-project-session-sync | 6877a09597d224d493385e9200005f0e309f38f0 | Earlier local evidence. Untracked Supabase temporary files stayed in place. |
| codex/nx068-recurrence-planner | 4433cfbdb45a3aefd2f7b7613064804b0b2b075c | Includes structural draft dc752273aeea09366fcbde2458ed48b07dcffac0. Eight commits diverged at d36fb7e against 46 on Make Time. Retained separately for NX-067/068. |
| feature/launch-video | d480c83a306ac1ba92dcbbe4358abfc61f2b046d | UI reference with staged, unstaged and untracked work. Preserved all 90 status entries. |

## Implementation evidence

All new commits below are on codex/next-mvp-sync. Native builds use macOS 27.2.1 arm64, Xcode 27.2 (27B52), Swift 6.4.2, Debug 1.0 (1). Logs use the local prefix /private/tmp/mvp117-. Only synthetic data was used.

| Commit | Test or change | Result |
| --- | --- | --- |
| c4dedbd | Unsigned Next scheme Mac build | Passed. |
| 2142fa6423560a43d0f89a6aecbf508b81b01133 | swift test --package-path Next/NextStorage --filter offlineProjectHolds | Reproduced pendingMutationRequiresReconciliation twice. The intermediate capture-only patch also sent both dependents. |
| 5c312d049911b9bf30bd8c0c0c1302405c8245de | Repeated offlineProjectHolds | Both cases passed. New-task picker allows a queued project. Existing guarded moves stay disabled. User retries in the existing Outbox. Mac tests interrupted after 466 passing cases. |
| 6f30348ff713c95b16f4d3bb5220493a1f68c220 | Three recovery regressions | Reproduced wrong cursor scope on upgrade, missingReference on split deletion and acceptance of repeated cursors or sequences. |
| a37544c1df2a6dffae9ec457d5eea68b49810424 | swift test --package-path Next/NextStorage --filter 'expandedCoverage\|deletionSplit\|repeatedChangePosition\|offlineProjectHolds' | All four functions passed. The tests cover an interrupted delete, incomplete snapshot, repeated request position and unchanged pending bytes. |

## Open gates and next steps

NX-066 requires a signed two-device run. NX-067 waits for acceptance, NX-068 waits for NX-067 and NX-070 waits for NX-068 and NX-069. The original 37-item Antigravity report was not identified in the V2 planning files. Do not infer closure from a missing source. No public distribution, merge or deployment is authorized.
