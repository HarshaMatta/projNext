# NX-066 Make Time integration log

## December 13, 2026

- Verified GitHub main at e0dfe6b, board revision 380 and NX-066 eligibility. Claimed and started as make-time-dec13-01 on codex/next-make-time. The original launch-video checkout stays untouched.
- Integrated the local NX-066 work at 6877a09 into the feature branch as dce8991. Preserve the separate NX-067 and NX-068 drafts until dependencies clear. This log supplements NX-066.md, whose test results apply to the older branch.
- Plan around the person's tickets. Balance importance, deadlines and usable time. Preview changes, keep booked time fixed and require review before writing. Calendar access and automatic batch moves are outside this first pass.

### Day boundaries

- Swift 6.4.2 on macOS. The integrated baseline passed 86 tests. Two new PlanningDayTests first produced four failures, including 17:00–18:00 on an otherwise fully booked day and two free windows during a multi-day booking. Both passed after clipping with half-open intervals and rounding partial busy minutes outward.
- The integrated iOS test build succeeded. CoreSimulator reports installed 1174.9.2 versus required 1174.21.0. The Docker daemon was unavailable. No signed-in acceptance is claimed.

### Today and widgets

- The new macOS test exposed six widget mismatches across Tuesday through Friday. Both workdays and Friday now include the same task once. Two Tuesday sessions appear separately. Widget counts remain per task. The Shortcut keeps unscheduled work enabled by default and offers a switch to omit it.
- Updated the old Shortcut capture test to require the separate session write and a null task deadline. The previous one-write assertion contradicted the NX-066 contract. The macOS AppIntentsTests passed all 30 cases. OpenAPI validation passed 131 schemas, 64 cases, 5 scenarios and 59 policy vectors.

### Day suggestions

- Five new assertions reproduced placing work in the past, overlooking partially booked work, scheduling through a clock gap and ranking a distant low-priority errand ahead of important work. All 93 storage tests passed after the changes.
- For a selected day, reserve imminent deadlines first. Then use priority and break ties by actual cutoff and task order. Round required effort up to a minute. Subtract the union of usable future bookings only. Unknown effort gets one assumed 30-minute suggestion. Each suggestion requires a single continuous opening. Choosing a different duration or manually splitting remains the person's decision.

### Collaborative scheduling

- Schedule now shows titles. Make time takes one local opening and an optional focus choice. It identifies the priority, deadline, effort and any assumed duration. Existing bookings stay fixed. Changing the opening or focus refreshes the proposed order without writing.
- Confirming one block uses the existing session editor. A fresh repository read checks the task, related bookings, overlap, deadline and opening before staging. This does not create a server-wide lock across devices.
- Xcode 27.2 on macOS passed 33 focused tests, including a read-only preview, shortened booking, replan and SQLite reopen, a competing task booking and a stale task change. A test initially compared the entire deadline projection, including the pending sync indicator. It now checks unchanged task IDs and deadline values and explicitly requires the new pending indicator. iOS simulator test targets compiled.

### Effort and task list

- Plain numbers in the editor now mean minutes. Durations like 1h 30m and old values with seconds round-trip without changing the stored unit. The entry parser rejects overflow and malformed values. Group sessions once per task list to avoid rebuilding all projections for each row.
- All 34 focused macOS tests passed. The added test verifies duration parsing, precision and the exact seconds patch emitted by the editor.

### Independent review follow-up

- Reviewer reproduced two defects at 306ad45. A morning booking was ignored when planning the afternoon, and rejecting one impossible DST placement lost later openings. New tests failed on both cases. Effort now uses the actual clock, while placement uses the requested window. The minute grid conservatively omits missing and repeated labels, then considers valid later hours. The preview reports proposed and available minutes.
- All 94 storage and 35 focused Mac tests passed. The broader Mac run at 306ad45 passed 472 tests, with the two live model harnesses excluded. NextCore passed all six tests.

### Shorter blocks and Mac layout

- Default suggestions keep a task together. Selecting one focus task allows a 15, 30, 45 or 60 minute limit without changing its estimate. The sheet shows remaining effort and a minimum shortfall based only on known estimates in the selected opening.
- The Mac window test initially measured a minimum width of 522.5 points at a requested width of 520. Shortened the availability note and made the entire suggested row selectable. After inspecting the rendered window, kept the Done button visible in the sheet and defaulted early morning openings to 9 am. All 7 MakeTimeTests and 94 storage tests passed.
- The independent reviewer reran both original failure cases and approved the corrections at a8eaa2d. This was a code review of the changes, separate from task acceptance.

### Follow-up against the GitHub reviews

- Both supplied reviews match the prior versions byte for byte. Main remains at e0dfe6b. Reclaimed NX-066 from the expired lease on the same branch. Preserved all work through fbdc4a3.
- Added a Today filter to Schedule using the day and overlap rules already shared by Shortcuts and widgets. All days remains available for reviewing history. Order resolved blocks by time and display human-readable times and titles. Keep exact instants in the editor. Accounts without session coverage get an explanation before attempting to schedule.
- The first inline sort exceeded Swift's type-checking limit. Moved the agenda into the domain layer and tested reversed IDs, an overnight block, midnight, completion, deadlines and retained history. Passed 95 storage tests and 37 focused Mac tests.

### Start with a ticket

- Added Make time to the task menu and context menu for eligible open tasks. It passes the stable task ID into the same planner used by Schedule. The explicit focus can be cleared to compare the day. Existing pending-write and sync guards remain in effect.
- Passed 37 focused macOS tests. Built the NextRepository iOS simulator test bundle with a new UI test for the focused entry and dismissal without changes. Execution remains blocked by the simulator service version.

### Rehearse the review's 15-minute shortfall

- Make Time now lets the person choose the tickets to consider. Excluding work only changes the draft. Existing sessions still occupy time and no deadline or estimate changes.
- Translated the two-day review example into a single opening so the test verifies the arithmetic without claiming automatic multi-day planning. A meeting takes 60 of 150 minutes. The remaining work needs 150 minutes, leaving a 60-minute shortfall. Removing 30 minutes of recruiting and 15 of admin still leaves 15 minutes short. Extending the opening by 30 minutes leaves 15 free. Verified the repository is unchanged throughout.
- The 38 focused macOS tests passed and the iOS test bundle compiled.

## Verification and handoff

The code under test is `d6a95864dfc61f1c810bc81ccbe961e04df1d895` on `codex/next-make-time`. No merge to main, deployment or production data changes. The reviewed range starts from GitHub main `e0dfe6b5e658b8840e46f6ea343a58c445a57a2e`.

| Check | Evidence |
| --- | --- |
| Mac app | 472 of 477 passed together. Five RepositoryTaskWindowTests timed out awaiting app activation. Across two retries four passed at least once. Delete confirmation still timed out in isolation waiting for native key focus before the test interaction. Rerun all five in a dedicated foreground session. All 38 focused tests passed. Prior commit 7289771 passed all 476 then present. Excluded the live BYOK and Apple model harnesses. The run includes the Make Time window and repository, effort, Today, Shortcut, widget and shortfall cases. |
| Swift packages | 95 NextStorage and 6 NextCore tests passed. |
| iOS | NextRepository built for testing on the generic simulator destination. Runtime execution unavailable. Xcode 27.2 requires CoreSimulator 1174.21.0, while 1174.9.2 was installed. |
| Contract | OpenAPI validation passed 131 schemas, 64 positive and negative cases, 5 scenarios and 59 reference policy vectors. |
| Local sync | A clean disposable checkout of `7289771653eca51b30f1b5919f3ce1621006bbc6` passed all 14 groups using PostgreSQL 16.2 on loopback and an external adapter for the Docker harness. The seven domain sync steps included two native Swift SQLite clients. Upgrade preservation and token scan passed. No changes to NextStorage or supabase between that SHA and d6a9586. |
| Independent review | Reviewer approved corrections to DST search and earlier bookings at a8eaa2d. No actionable findings on the Today, task-entry or selection changes through d6a9586. Full NX-066 integration acceptance remains open. |

### Try the workflow

1. From an eligible open task, choose **Make time**. Review the opening and select a shorter block if appropriate. Cancel. The outbox must be unchanged.
2. From **Schedule → Make time**, include multiple tasks. Leave a task out and check that its existing booking remains occupied. Save one proposed block. The remaining plan should update.
3. Give the same task a second session and an independent deadline. Move one session, reopen, and check that the other session and deadline did not move. Compare Today, the Shortcut with unscheduled work disabled and the widget.
4. On two signed-in test devices, repeat the create, edit, time-zone change, removal and relaunch flow. Verify convergence and replay after interruption. Use synthetic accounts only.

### Boundaries

- The first version compares tickets in a single chosen opening against Next bookings. It cannot guarantee a feasible week, read external meetings or automatically move existing commitments. It does not infer completed effort from elapsed time. Concurrent devices can still book the same hour.
- New tasks awaiting sync and imported records remain subject to the existing session eligibility checks. The broad Shortcut includes unscheduled tasks by default.
- Next gate is execution on a compatible iOS simulator and the signed-in two-device test, then independent integration review. The broader navigation redesign, weekly replanning and seven-day personal trial remain unverified. NX-067 and NX-068 remain dependency gated.

## Seven-day milestone · December 13

Reclaimed NX-066 at revision 390. All five Mac native window tests passed together at ae18780, including delete confirmation. Xcode first launch check now succeeds. No simulator runtime or device was registered with simctl. Physical-device and independent integration acceptance remain open.

### First-principles review of the active workspace

The job is deciding what fits and recovering after change. Capture should still require only a title. Use a task for the obligation, a due value for the cutoff and sessions for accepted time. An estimate is optional. A second ticket model, persisted plan copies or a new remote planner would each introduce another version of the same commitment to reconcile. Keep the preview disposable and local. Never count a past session as evidence of progress. Carrying a separate remaining-effort ledger needs evidence from actual use.

Keep the existing list and session editor. Put Today and Week within one action and move sync/import/repair tools out of primary navigation without hiding pending changes. Avoid a second calendar grid until the agenda trial demonstrates a need. Preserve existing assistant access without adding integrations. Reuse the local queue for confirmed tasks. Blindly staging dependent writes for unconfirmed offline parents can strand a session if parent sync fails. Prefer a clearly labelled preview there.

Rejected automatic reshuffling and multi-write approval without an atomic contract. Have the person nominate movable work. Everything else stays fixed. The trial should measure time to a credible plan, interruption repair and lost commitments. The evidence base includes the supplied reviews, accessible history, current user direction and an independent inspection of the V2 workspace. It is not an exhaustive transcript archive.

### Scheduling engine

The same solver now unions per-day availability before subtracting bookings, prioritizes cutoffs through the selected horizon, and optionally allocates known effort across gaps. Unknown work gets one continuous starter. Avoid fragments under 15 minutes unless finishing. All 97 NextStorage tests passed, including the case where tomorrow's research needs capacity today.

### Make Time across days

Added editable openings and daily and seven-day presets with lunch left free. Count only future capacity. Check cumulative demand at each cutoff, keep split suggestions individually identifiable, and validate within the selected free gap. Passed 39 focused Mac tests including an early 15-minute deficit despite three later hours and overlapping inputs.

### Review a change of plans

Find another time keeps the old opening unavailable and offers alternatives for one explicitly chosen confirmed session. Save preserves duration and identity with one update, checks deadline and competing bookings, and leaves sibling sessions alone. The new test first compared pending indicators too. It now verifies both unchanged deadline values and the expected pending marker. Independent review prompted fixes for work due before the first opening, split-row explanations, expired evening presets and finishing at a spring clock jump. Passed 40 focused Mac and 98 storage tests. Next address the race between a fresh read and a competing local transaction.

### Local concurrency

Reviewed bookings now validate the read model inside the same SQLite write transaction as the mutation and outbox entry. In-memory writes use actor isolation. A concurrent test opens two SQLite connections and approves different tasks in the same gap. Exactly one session and one outbox entry were committed. All 41 focused Mac tests passed. Independent devices still lack distributed locking.

### Daily navigation

Lists stays the initial quick capture surface. Today and a rolling Week share the agenda, overdue items and capture. Week opens a seven-day preview. All days, sync, repair and import are in More. Group task children once instead of scanning the list at every level. Passed the 11 planner and 5 native window cases in one run. The iOS test build passed with updated navigation helpers and a capture/weekly preview case. No simulator runtime is installed.

### Offline capture and recovery

A new locally pending task can receive a block before sync when the account already has session coverage. With task-only coverage Make Time remains read-only. Confirmed an existing bug with a failing replay test. A rejected create could send a dependent session anyway. Dispatch now holds dependents and continues independent work. Discarding a conflicted creation detaches its sessions for separate review, including when a server task has the same ID. Reopen tests verify preservation of exact queued bytes. Updated agenda zone labels and validated encoded move times, including fractional durations.

Passed 100 storage tests, 42 focused Mac tests and the generic iOS simulator test build. The earlier broader run passed 481 tests before the final conflict and time precision adjustments.

### Last available hour

A focused ticket can take priority by explicit choice. The draft now names approaching deadlines outside the selection and shows how much room would remain if all proposed blocks were accepted. The application-versus-research regression passed with both one and two hours, including an unchanged repository. Passed 43 focused Mac cases.

Clean disposable PostgreSQL 16.2 verification at db86773 passed all 14 groups using the loopback adapter and native clients, including mutation, domain sync, interruption replay, populated upgrade and log token checks. The process stopped and the temporary database was removed.

## Handoff continuation (Gemini · December 13, 2026)

Continued from Codex's working state on `codex/next-make-time` (`b290879` plus uncommitted progressive task-editor / `DatePicker` changes). Preserved all existing work and committed progress incrementally without touching `main`, deployment, or production data.

### Incremental commits added

| Commit | Summary |
|---|---|
| `75a9c72` | Committed Codex's verified uncommitted changes: progressive details toggle and local `DatePicker` deadline handling in `TaskEditorSheet` + `TaskEditorValues.deadlineDate(in:)` / `setDeadline(_:kind:in:)`, with `MakeTimeTests.testLocalDeadlinePickerPreservesCivilDatesAndExplicitInstants` and `RepositoryTaskFlowsUITests` updates. |
| `f1dda06` | Architectural simplification and precision fix: added `Instant.init(date:fractionalSeconds:)` and `Instant.now(fractionalSeconds:)` in `WireValues.swift` to remove repeated `ISO8601DateFormatter()` allocations across `NextDomain`, `SyncEngine`, `RepositoryWorkspaceModel`, and `CreateTaskIntent`; added `SessionMove.adjustedInterval(from:duration:)` and 1.5ms wire tolerance in `MakeTimeReview.validate` so `DatePicker` sub-millisecond noise preserves exact move durations (`testAdjustedMoveWithSubMillisecondPickerNoisePreservesDuration`). |
| `af6940e` | Intelligent replanning: updated `SchedulingConstraintSolverV2.proposeSchedule` with per-day EDF slack feasibility (`urgentTasksOnDay`) so distant low-priority deadlines with future slack do not displace higher-priority work early; added `MakeTimePlan.ReplanSuggestion` (`bottleneckSuggestions`) to surface lower-urgency confirmed sessions that can yield to blocked deadline work; added move deadline-crowding warnings (`Choice.warning` + post-deadline non-crowding candidate slots inside the same gap) via a shared `deadlineWarnings` helper. |
| `2d6bbb0` | UI/UX refinement & simplification: extracted `MakeTimeSheet`, `WorkspaceSessionEditor`, `WorkspaceSessionDraft`, and `WorkspaceSessionSheet` into `MakeTimeViews.swift`; defaulted `"Find another time"` openings across 3–7 days; clamped expired same-day hours and cross-midnight `"Add opening"` additions; rendered bottleneck move suggestions and crowding warnings in `MakeTimeSheet`; made Overdue, Today, and Week deadline rows actionable (`Make time`, `Edit`, unbooked-effort captions, and `"Ended earlier"` indicators) while preserving all existing accessibility identifiers. |
| `4f37390` | Seven-day trial readiness: added `isSyncing`, `lastSyncedAt`, rich `SyncCycleStatus` surface (offline, conflict, permission required), `"Sync now"` toolbar action, and bottom sync status bar in `AppRepositoryWorkspaceRoot.swift`; added `NSWindow` render coverage for the Today/Week agenda and replanning sheet. |

### Verification at `4f37390`

| Check | Result | Notes |
|---|---|---|
| `NextCore` (`swift test`) | Passed (6/6) | Mac target `arm64e-apple-macos14.0`. |
| `NextStorage` (`swift test`) | Passed (101/101) | Includes new `PlanningDayTests.distantLowPriorityDeadlineDoesNotDisplacePriorityWhenLaterDaysHaveSlack`; 2 live Postgres integration tests skipped (Docker/Postgres not running). |
| `NextTests` (`xcodebuild` macOS, Debug, `CODE_SIGNING_ALLOWED=NO`) | Passed (477/477) | Excluded `AIOutputValidationHarnessTests` and `NextModelProviderTests`; includes all 19 `MakeTimeTests` and all 5 `RepositoryTaskWindowTests`. |
| `Next` (`generic/platform=iOS Simulator`, `build-for-testing`) | Passed | Clean derived-data build verified `Next`, `nextWidgetExtension`, and `NextTests` compilation. |
| `NextRepository` (`generic/platform=iOS Simulator`, `build-for-testing`) | Passed | Clean derived-data build verified compilation of `Next`, `NextStorage`, `NextCore`, `NextRepositoryTests`, and `NextRepositoryUITests`. |
| `tools/tests` (`python3 -m unittest`, checked at `75a9c72`) | 76 passed, 1 error, 5 skipped | `test_disaster_recovery_rehearsal_records_rto_and_gap` failed because Docker daemon socket is unavailable; `tools/` and `supabase/` are unchanged since `75a9c72`. |

### Environment gaps & next steps for Codex / seven-day trial

- **Unavailable in this session:**
  - `xcrun simctl list runtimes` is empty, so iOS Simulator runtime execution of `NextRepositoryTests` and `NextRepositoryUITests` remains unrun.
  - Docker daemon is unavailable, so local Postgres 16.2 / disaster-recovery tests did not re-run.
  - `GH_TOKEN` / `GITHUB_TOKEN` was not set in the environment, so `python3 tools/next_progress.py status` could not query or update `coordination/next-v2`.
- **Recommended next steps before / during the seven-day personal usage trial:**
  1. Run `python3 tools/next_progress.py status` (with `GH_TOKEN`) to refresh lease/heartbeat on `NX-066`.
  2. Install/select an iOS Simulator runtime and run `NextRepository` tests (`testMakeTimeFromTicketOpensFocusedWithoutStaging`, `testWorkSessionEditsAndQueuedDeletionSurviveRelaunch`, `testCaptureDetailsAndClearOptionalFieldsWithoutChangingSessions`, `testPlannerSectionsKeepCaptureAndWeeklyPreviewAccessible`).
  3. Run a signed-in two-device trial check with synthetic accounts (verify `Sync now`, offline capture + block, bottleneck move, and `Outbox` conflict recovery), then submit `NX-066` for independent integration review.
  4. During the 7-day personal trial, track: (a) whether `MakeTime` 9–12 / 1–5 presets vs custom evening hours fit daily planning speed, (b) whether bottleneck move suggestions need multi-block preview or custom priority overrides, and (c) whether `Today` / `Week` unbooked-effort indicators accurately guide realistic commitments.

### Stage 1A (P0 Correctness Fixes at `947f8f2`) & Stage 1B Interactive Prototypes

1. **Stage 1A (`947f8f2`) — P0 Fixes Implemented & Verified:**
   - **Theme & Contrast (`PaperTheme.swift`, `TaskPresentationViews.swift`, `RepositoryTodoWorkspace.swift`):** Replaced uncached/global-only token colors with cached `static let` dynamic `NSColor(name: nil)` (macOS) and `UIColor` (iOS) providers reading the local `NSAppearance` / `UITraitCollection`, while restoring explicit foreground ink contrast on Dark `Lists` buttons and disclosure controls. Updated `MacShortcutSizingTests` helper `renderedWindowBitmap` so `ScrollView` proposal rows render in a real `NSWindow` rather than empty `ImageRenderer` output. Added `AppearanceControllerTests.testPaperThemeDynamicColorsFollowLocalAppearanceWithoutGlobalOverride`.
   - **Conflict Server Value Decoding (`RepositoryWorkspaceModel.swift`, `RepositoryWorkspaceView.swift`):** Added `ConflictServerFieldValue` (`.value(JSONValue)` vs `.unavailable`) and `conflictServerValues(for:fields:)` decoding the unwrapped inner `TaskRecord` / `ProjectRecord` / `WorkSessionRecord` instead of the `DomainRecord` enum wrapper, distinguishing explicit `.null` server values from `.unavailable` fields. Added `MakeTimeTests.testConflictServerValuesUnwrapsRecordAndDistinguishesNullFromUnavailable`.
   - **Capacity Focus & Metrics Separation (`MakeTime.swift`, `MakeTimeViews.swift`):** Added explicit `focused: Bool = false` on `MakeTimePlan` rather than inferring user focus from `tasks.count == 1`; kept `shortfall`, `overdueCount`, `backlogMinutes`, and `unknownEstimateCount` conceptually separate with grammatical singular/plural formatting. Added `MakeTimeTests.testUnfocusedBacklogAndOverdueStaySeparateFromDeadlineShortfall` and updated explicit-focus tests to pass `focused: true`.
   - **Verification at `947f8f2`:**
     - `NextCore` (`swift test`): Passed (`6/6`).
     - `NextStorage` (`swift test`): Passed (`101 tests in 4 suites passed`, with 3 Postgres tests skipped because Docker/Postgres is not running).
     - `NextTests` (`xcodebuild` macOS, Debug, `CODE_SIGNING_ALLOWED=NO`, `-parallel-testing-enabled NO`, skipping `AIOutputValidationHarnessTests` and `NextModelProviderTests`): Passed (`480/480`).
     - `NextRepository` (`build-for-testing`) and `Next` (`build`) for `generic/platform=iOS Simulator`: Both succeeded.
     - Visually re-verified rendered screenshots of Light/Dark `Lists`, `MakeTime` populated, and conflict field decoding (`null` vs value vs `unavailable`).

2. **Stage 1B — Interactive Design Comparison Prototypes (Paused Before Stage 2 Review):**
   - Created self-contained interactive comparison file `/Users/harsha/.gemini/antigravity/brain/37fd965c-36a0-40ac-9c2a-04fb5316ba47/next-v2-design-prototypes.html` comparing three genuinely distinct directions using identical live sample data:
     - **1. Editorial Paper** (Things 3 × Kinfolk tactile briefing)
     - **2. Chronos Studio** (Fantastical × Apple Calendar split timeline)
     - **3. Focus Ledger** (Linear × Apple Reminders keyboard-first workbench)
   - Verified all 3 directions × all 7 end-to-end workflows (capture, organize project, plan day in Make Time, multi-day Week grid scheduling, interruption + auto-shift, reschedule unfinished work, task completion across views) × both Light & Dark appearances × macOS and representative iPhone layouts (JS headless verification + headless Chrome screenshot inspection).
   - **Awaiting user selection of visual direction before beginning Stage 2 SwiftUI redesign.**
