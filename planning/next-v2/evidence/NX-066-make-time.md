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
