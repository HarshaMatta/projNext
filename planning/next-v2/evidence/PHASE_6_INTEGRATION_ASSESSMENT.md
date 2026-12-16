# Phase 6 integration assessment

Read-only inspection of the isolated implementation checkout and Antigravity's active feat/next-v2-ui-refresh worktree. At inspection, both committed heads and their merge base were 5a0e0ca. The UI worktree then contained 16 modified and 12 untracked files. Its working state may change as Antigravity continues.

## File and capability overlap

The performance sprint started at 10ace10. There was no same-path overlap between its committed changes and the UI draft at inspection. Both branches already contained the four original performance sprint commits through 5a0e0ca. Later commits 8573b25, e5ac8ba and 5628642 were on the implementation branch when this report was written. They affect storage, dedicated reliability tests and the benchmark harness.

Compared with the older 4db19f9 baseline, both tracks changed MakeTime.swift, RepositoryWorkspaceModel.swift and RepositoryWorkspaceView.swift. Those are the likely semantic conflict points when the main development branches eventually converge. The current implementation keeps the focused-day Schedule active. The UI worktree routes Today and Week to its new workspace views, so the existing calendar and its accessibility selectors are inherited in source history but can become inactive. The multi-day canvas, Gantt, Unscheduled tray, Quick Plan and local Undo work are unique to Antigravity's working draft.

## Acceptance risks to resolve with the UI owner

| Area | Observed mismatch | Integration criterion |
| --- | --- | --- |
| Project Gantt | ProjectGanttStore keeps task spans and dependencies in workspace-keyed UserDefaults. ProjectWorkspace reads that state alongside repository-backed project planning fields. | Decide how the displayed dates map to the versioned project contract and verify synced fields flow through the repository, outbox and canonical receipts. |
| Preview and Undo | RepositoryWorkspaceModel accepts preview blocks individually, can clear previews after a partial write, and finds an undo ID by the task's last session. Delete undo creates another ID. Edit undo can use the latest revision for old content. | Preserve failed previews, record exact staged IDs and post-edit revisions, and use the existing reviewed operation constraints for any atomic scope. |
| Session drops | TodayWorkspaceView, WeekWorkspaceView and ProjectWorkspace can combine captured timing with a newer revision. A drop can report success before the asynchronous save. | Validate the reviewed session and timing together. Keep conflict and deadline previews and surface write failure without changing the saved interval. |
| Day geometry | MultiDayTimelineCanvas combines elapsed placement with a fixed 24-hour grid and resolves drops in civil minutes. | Exercise 23- and 25-hour days, repeated instants and midnight clipping with the original session identity. |
| Project focus | ProjectWorkspace can select the first open ticket when tapping an empty slot with no deliberate selection. | Require explicit intent for project and ticket focus under PV-16. |
| Calendar scope | The UI worktree defaults Calendar visibility to on and displays event titles in local views. Current Schedule planning uses opted-in busy intervals. | Verify consent and local display behavior. Confirm titles do not enter assistant responses, telemetry or logs. The inspected code provided no evidence of transmission. |
| Active Schedule route | New routing and normalized primary tabs can bypass the tested existing editor, date selectors and history affordances. | Choose one active Schedule route and re-run its installed links, keyboard, cancel, replan and offline/relaunch regression tests. |

## Integration order

Record the reviewed UI commit after Antigravity hands it off. Carry forward the clean storage commits, then reconcile canonical saves, exact undo identities and revisions, daylight-saving geometry, calendar privacy and explicit project focus in the UI owner's branch. Confirm which Schedule route is active and run local regression before signed two-device testing. NX-067, NX-068 and NX-070 remain subject to their existing gates.
