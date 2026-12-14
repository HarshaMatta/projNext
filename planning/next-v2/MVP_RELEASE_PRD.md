# Next V2 MVP PRD and Production Plan

**Working specification 2.0 · December 14, 2026 · Harsha Matta · iPhone, native Mac and adaptive iPad**

Project View is the final feature before Next freezes MVP scope. A person should be able to open a project, choose the next task, reserve time for it, and see whether the remaining work fits before a target date. The list and timeline show the same tickets and bookings that already appear in Next.

**Start engineering now.** Reconcile the existing branches and reproduce sync and data integrity risks before adding Project View. Keep all current screens intact except for necessary entry points and targeted fixes. January 2027 is the preferred public release window, February the fallback. The release gates take precedence over both.

# MVP release contract

**Audience and distribution.** Next serves people balancing multiple commitments. Update the existing US App Store listing. Support the two most recent major OS generations at release. Prioritize native Mac and iPhone. Adapt existing layouts to iPad widths, touch and multitasking. Apple Watch is the first major post-launch update. Web remains exploratory.

**Cost ceiling.** Free at launch with $0 in new monthly infrastructure spend. No paid services, credit overages or billing work. Check existing distribution membership and any recurring cost separately. Measure storage, compute and authentication usage, estimate sustainable active accounts and reserve capacity for existing users. Enable a waitlist or invite gate before reaching limits. Test that existing users and reviewers retain access when registration closes.

## Account and data lifecycle

- **AD-01** Require Sign in with Apple on first use. Offer short, skippable onboarding with notification choices. Default to Today and allow a different landing screen. Signed-out is a normal state with a clear sign-in action. Display an error only when something actually fails.

- **AD-02** Cloud-first. Supabase holds authoritative confirmed data. After authentication, cache by account and support offline viewing, creation and editing, including booking work. Show pending changes until acknowledged. Preserve them through relaunch and reauthentication. No guest or standalone workspace.

- **AD-03** Offer an optional one-time V1 migration after sign-in. Preview counts and unsupported fields, require confirmation and make retries idempotent. Preserve the source until verified. Declining cannot erase data. Export CSV and JSON with stable identifiers and dates. Test both with empty and populated accounts.

- **AD-04** Ask the user about every true sync conflict, including edits to different fields on the same stale record. Offer readable local and server versions. Preserve the draft while deciding. An unavailable value must be distinct from an empty one. Test sign-out with pending changes and account switching.

- **AD-05** Task and project Trash supports recovery for 30 days. Keep account deletion separate. Start deletion in-app, explain the 30-day recovery window, suspend normal access and integrations, require verified recovery, then purge and confirm at expiry. Test with a simulated clock. Confirm policy and retention obligations before release.

## Tasks and planning

- **TP-01** A ticket belongs to Inbox or one project. Use a single project type. Suggest completion when all tickets are done. Allow the project to stay active. Retain completed tasks in a collapsed, searchable section as the initial default. Search titles, projects, descriptions and tags first. Lightweight natural-language search can follow.

- **TP-02** Support custom recurrence intervals and selected weekdays. Persist an occurrence identity so replay and two-device completion produce only one successor. Preserve overdue dates. Recurring local routines follow the local clock when traveling, timed commitments keep their instant and date-only deadlines keep their calendar date.

- **TP-03** Read authorized external calendar busy time without writing events. If permission is denied or data is stale, show the limit and continue manual planning. Respect weekday windows, optional weekends, protected breaks and date overrides. Never expose private event titles through assistant responses or telemetry.

- **TP-04** Propose a morning plan for three days by default, up to seven. Require approval before booking. Use a deterministic scheduler for the MVP as a working assumption. Suggest an editable duration for unknown effort without committing it. Ask permission for every split. Exclude Backlog unless explicitly selected. No energy scoring.

- **TP-05** If six hours compete for four, offer both a postponement plan and a specific extension of availability. Preview affected tasks. Neither option changes saved dates or hours before approval. Existing flexible work moves only with approval except the narrowly defined missed-session rule in PV-18.

- **TP-06** Today shows upcoming work, overdue tasks and outstanding decisions. Schedule must support an interactive calendar, direct session editing and an accessible alternative to dragging. Reuse existing calendar components where viable. Retain the existing design language throughout.

## Integrations and settings

- **IS-01** Launch with ChatGPT. Preserve working connections. Sequence Gemini, Claude and Muse public launches after the MVP. Default assistant access to Inbox. Let users grant project scope and read, create, edit or delete permissions separately per assistant. Confirm destructive changes and enforce revocation across devices.

- **IS-02** Keep core planning independent of AI. Optional bring-your-own-key assistance is conditional on feasibility and review. Future premium AI depends on traction. Neither blocks release. No new provider expenses.

- **IS-03** Expose appearance, working hours, time zone, Apple account, connection permissions, export and deletion on both native platforms. Offer individually configurable deadline, session, morning planning and missed-work notifications during onboarding and later in Settings. Verify denial, rescheduling and cancellation without duplicate alerts.

- **IS-04** Test Home and Lock Screen widgets, Shortcuts, Siri, Live Activities, Mac menu-bar capture and Spotlight on applicable devices. Exercise actual deep links and resulting writes. Hide private cached content after account changes. An unimplemented launch surface needs an explicit scope decision.

- **IS-05** Collect minimal usage and crash data within the free budget. Exclude ticket content, calendar details, tokens and personal identifiers. Document collection and retention. Verify the shipped configuration and disclosures.

# First Codex work order

1. Read AGENTS.md, the V2 delivery hub and working agreement. Follow live coordination rules. Record the exact branch and commit for each finding. Preserve uncommitted work. Use a separate implementation branch. This PRD branch is documentation only.

2. Reconcile main with the supplied local checkpoints c4dedbd for Make Time, dc75227 for structural edits and 4433cfb for recurrence. The original UI branch is a reference. Do not merge branches blindly or delete legacy views. If local commits are missing, record that fact and continue independent baseline checks.

3. Reproduce the highest priority reported sync risks using synthetic fixtures. Start with a project and child ticket captured offline, then a session. Reject the parent, retry, relaunch, and prove unrelated work drains without sending an orphan or looping. Also inspect snapshot recovery after upgrade, paginated deletion and stale cursors. Label findings as reproduced, source-only, blocked by environment, or disproved.

4. Add the smallest failing regression for the first verified issue and fix it within the assigned scope. If the relevant implementation is absent, supply a portable fixture and exact expected results for the Mac worktree. Do not recreate missing local implementations from main. Keep working on independently testable items.

5. Produce a release register covering functionality, integrity, reliability, access control, privacy, UX and accessibility, onboarding, infrastructure and cost, distribution and compatibility. Reconcile Antigravity’s reported 37 findings when the source report is available. Capture evidence, affected SHA, priority, owner, next action and closure criteria. A missing tool is a verification gap.

6. Report commits, test commands, skips, unresolved risks and the next executable step. No merge to main, deployment, production data, paid infrastructure, public beta distribution or redesign. Do not wait for minor choices.

# 1 Product boundaries

A student managing research, coursework and recruiting needs to answer two questions quickly. What work is left on this project? Where can I actually do it without displacing other commitments? A task with no estimate or deadline must still be useful.

| Area | Required for the MVP |
| --- | --- |
| Entry | Open a project from its existing name or project menu. Preserve the current app navigation and quick capture. |
| Linear view | A compact ordered list with title, status, priority, estimate and deadline. Create, edit, complete, reorder, sort and filter. |
| Timeline | Ticket rows against dates, separate session blocks and deadline markers, visible unscheduled work and conflicting commitments. Move and resize with accessible alternatives. |
| Project information | Name, color, optional start and target dates, completed hours and task count, remaining effort, scheduled coverage and unallocated work. |
| Make Time | Scope the existing planner to the project or a selected ticket. Respect all other bookings. Preview and approve changes. |
| Reliability | Local edits, durable offline capture, retry, conflict recovery, consistent Mac and iPhone results. |

**Deferred to V3.** New subtask workflows, blockers, dependencies, dependency-aware scheduling, critical path analysis and milestones. Preserve any existing parent links and imported structures. Do not flatten, duplicate, hide or delete them during migration.

**Excluded.** Notes, project documents, Kanban, team features, custom workflows, additional public assistant launches beyond ChatGPT, a second scheduling engine and changes to the rest of the app’s visual design. Preserve existing stored notes without exposing a new notes surface. A release blocker below means a defect that prevents shipping, separate from the deferred ticket-blocking feature.

# 2 Product decisions and implementation defaults

Use these decisions across the app. Where behavior is still ambiguous, the engineering defaults below are reversible and should be evaluated during the trial.

| Decision | Behavior | Why it matters |
| --- | --- | --- |
| Status | Backlog, To Do, In Progress and Completed. New tasks default to To Do. Starting work is explicit. Reopen returns to To Do. | A scheduled block or elapsed time does not prove that work started. |
| Project dates | Both optional. A target is a planning signal. Starting early is allowed. | Moving a target must never rewrite task deadlines or existing sessions. |
| Effort | Keep original effort distinct from remaining work. Credit the task estimate on completion and allow manual correction. Elapsed time alone never earns credit. | Existing estimates may represent original effort. Preserve their values and explain the interpretation before the trial. |
| Timeline scale | Seven days on Mac. On iPhone start with a readable three-day window and horizontal paging. | Both use the same time model. A long row of tiny blocks is hard to manipulate on a phone. |
| Approval | One proposed block at a time until atomic multi-edit support is proven. | The user always knows which changes persisted. |
| Launch | iPhone, native macOS and an adaptive iPad layout are in scope. A single-platform release requires a separate product decision. | An unverified platform cannot inherit another platform’s test result. |

# 3 A complete user journey

**Fixture A · Hurricane Research.** On Monday, December 14, create a project with a Wednesday target. Enter the following synthetic data. All times use America/New_York. Future bookings are listed relative to Monday at 8 am.

| Ticket | Status | Estimate | Deadline | Booked |
| --- | --- | --- | --- | --- |
| Validate storm tracks | Done | 45 min | Monday | None |
| Generate map | In Progress | 90 min | Tuesday 5 pm | Monday 9–9:30 and Tuesday 10–10:30 |
| Send findings | To Do | 30 min | Wednesday 4 pm | None |
| Review assumptions | To Do | Unknown | None | None |

1. Open Linear. Expect 45 minutes completed (1 of 4 done), 2 hours of known work remaining, 1 hour covered, 1 hour unallocated and 1 unestimated task.

2. Open Timeline. The map occupies one row with two distinct blocks. Tuesday’s deadline is a separate marker. The other open tickets are discoverable without fabricated bars.

3. A lecture now occupies Tuesday 10–11. Move the second map session to Tuesday 2–2:30. Preview the change, confirm, and check that Monday’s block and the Tuesday deadline stayed fixed.

4. Use Make Time for the remaining 30 minutes of map work. Approve a Tuesday 3 pm block. Known unallocated work drops to 30 minutes. The undated ticket remains visible.

5. Complete the map in Linear. Expect 2h 15m completed. Correct the map to 75 minutes and expect 2h total. Reopen and complete again without double credit. Timeline, Today and Schedule must agree. Reopen the app offline, then reconnect on the other device. The map has one identity and no duplicate sessions.

**Why this matters.** A progress bar alone cannot distinguish tasks completed from hours booked. Someone can have time reserved for all known work and still have several unfinished tickets.

# 4 Interaction requirements

## Project entry and summary

**PV-01** Open the project in one action from its existing entry where possible. A menu fallback is acceptable if the current project header already controls expansion. Return to the prior screen with its selection and scroll position intact. Deep links resolve by stable ID, including after a rename.

**PV-02** Default to Linear. Remember the last selected view per project on that device. Switching views preserves scope, ticket selection and active filters. Show when a filter hides work. Summary totals always describe the whole project.

**PV-03** Show the name, color and completed hours with a secondary task count. Keep start, target and time details accessible on demand. Accept either date alone. Reject a target before the start with an inline explanation. An empty project shows “No tasks yet” and one create action. Avoid percentages for zero tasks.

## Linear view

| ID | Interaction | Acceptance condition |
| --- | --- | --- |
| PV-04 | Quick creation | Title and Return creates one task in this project. Trim whitespace, reject an empty title and prevent duplicate submits. Project, status and order have sensible defaults. All other fields are optional. |
| PV-05 | Inline editing | Edit title, status, priority, estimate and deadline. Return commits, Escape cancels. On iPhone use a compact editor when the field would crowd the row. Preserve edits through a recoverable failure. |
| PV-06 | Field rules | Show Urgent, High, Medium, Low and None. Map P1–P4 and unset in that order without rewriting historical data. Accept positive efforts such as 45m or 1h 30m. Reject invalid or negative values. Clearing effort means unknown. Preserve date-only and timed deadlines distinctly. |
| PV-07 | Ordering | Manual order is the default. Drag or use Move Up and Move Down. Disable manual reorder under a sort or filter, with an action to restore manual order. Sorting alone never writes new positions. |
| PV-08 | Sort and filter | Sort by deadline, priority, estimate or status. Missing values last. Preserve stable order for ties. Filter by status, priority and unscheduled work. Clear filters in one action. |
| PV-09 | Completion | Checking a task updates hours and counts across all surfaces. Collapse completed tasks under Completed by default. Retain historical blocks. If future sessions exist, show their impact and offer explicit removal through the existing reviewed operation. Until removed they still occupy time. |
| PV-10 | Reassignment and deletion | Reuse existing reviewed actions. Preview linked sessions and any existing descendants. Offer archive, move or 30-day Trash for project contents. If the operation cannot be performed safely, preserve the task and explain what is unavailable. |

## Timeline view

**PV-11 · Geometry.** Give each ticket one labeled row. Keep ticket names visible during horizontal navigation. Draw each session from its actual start to its end. Render timed deadlines at their instant and date-only deadlines on their calendar day. Show the project target once on the date axis. A task with only a deadline gets a marker, never an invented duration.

**PV-12 · Reading the schedule.** Return to today in one action. Page across previous and next dates. Distinguish unscheduled, partially booked and fully covered work. Indicate overlaps with other commitments using a busy band or warning. Show the reason on selection. Respect privacy when displaying calendar information. If only Next bookings are available, label that limitation.

**PV-13 · Editing time.** Drag the body to move a block without changing duration. Drag an edge to resize within a valid interval. Offer the same operation through an explicit date and time editor, keyboard and VoiceOver. Use a 15-minute drag increment by default. Preserve exact existing times unless explicitly changed. Reject a zero or negative duration.

**PV-14 · Conflicts.** Preview the affected interval and any deadline risk. Reject overlaps with fixed bookings and offer an available slot. Allow a late booking only after an explicit warning. Keep its deadline unchanged. If a remote change invalidates the preview, retain the draft and request a new decision. Cancel makes zero writes.

**PV-15 · Unscheduled work.** Selecting an unscheduled row offers Add session and Make Time. Multiple accepted sessions never create multiple tickets. A session spanning midnight may appear in both days but keeps one ID. Existing overlaps remain visible for repair.

## Make Time

**PV-16** Candidate tasks come from the selected project or explicit focus. Determine focus from user intent, never from row count. Consider fixed blocks across every project, including hidden and filtered ones. Respect the user’s availability and time zone. Show proposed times before configuration controls.

**PV-17** Lead with a concrete recommendation, its reason and any remaining deficit. A higher-priority map can wait when an application closes tonight and the map still fits tomorrow. A task due next week can still matter today if later capacity is insufficient. Separate a proven shortfall from “No suitable block found.”

**PV-18** Allow shortening, changing or rejecting a proposal. Ask each time before splitting a ticket. A move preserves the session ID. For partial work ask how much remains and offer a new slot. For a confirmed missed flexible block, automatically move it into verified free time within availability when no other booking changes. Keep locked blocks fixed. If completion is unknown, another booking must move or the deadline would be missed, ask before changing anything. Show the result and offer undo. Never infer completion from elapsed time.

# 5 Calculation rules

Use a single calculation for the project summary, timeline and Make Time preview. Compute against an injected clock, calendar, display zone and repository snapshot. Never add time by counting rendered cells.

| Quantity | Rule |
| --- | --- |
| Progress | Sum corrected completed minutes or the estimate at completion, once per completed ticket. Unestimated completions show separately until corrected. Reopen removes the credit. Show elapsed hours and minutes, with count secondary. Never label these as tracked time. |
| Remaining | Sum positive remaining estimates of unfinished tickets. Count unknown estimates separately. Completed work contributes zero. |
| Booked | Union the future portions of each ticket’s accepted sessions. Exclude proposals, deleted sessions and elapsed time. Show late or excess bookings separately. |
| Covered | For each known ticket, cap usable booked minutes at its remaining estimate. Apply the earlier of the ticket cutoff and the project target for planning. Label which limit is involved. A soft project target never becomes a ticket deadline. |
| Unallocated | Sum each known ticket’s remaining minutes minus its covered minutes. Extra time on one ticket cannot cover another. |
| Capacity | Intersect offered availability with the planning range, exclude the past, then subtract the union of busy intervals across projects. A shared hour must never be counted twice. |
| Risk | At each cutoff compare known unallocated work due by then with available time before it. Report the largest positive cumulative gap as a minimum shortage. Show overdue work separately. |

**Overlaps.** Count a shared minute at most once. When two tickets claim the same minute, exclude that disputed portion from coverage for both until the user resolves it. Show a conflict and avoid claiming an exact shortage while allocation is disputed. An unknown estimate can reserve time but contributes no invented work total.

**Boundaries.** Use start-inclusive, end-exclusive intervals. Date-only cutoffs use the next local midnight. Timed deadlines retain their instant. Clip before rounding, discard empty intersections, and test both daylight-saving transitions. Keep an undated backlog separate from deadline risk. Without a complete availability horizon, qualify conclusions with “within the hours you shared.”

**Fixture B · Deadline risk.** At 9 am a ticket needs 75 minutes by 10 am. Only 9–10 and 1–4 are free. Show at least 15 minutes short before 10. Adding five hours of undated backlog must leave that warning unchanged. Two separate 30-minute openings cannot take a single 60-minute block without split permission.

# 6 Engineering and migration

## Starting evidence

The reviewed [GitHub baseline](https://github.com/HarshaMatta/projNext/commit/e0dfe6b5e658b8840e46f6ea343a58c445a57a2e) defines open and completed task states. [Project content](https://github.com/HarshaMatta/projNext/blob/e0dfe6b/Next/NextStorage/Sources/NextDomain/Models.swift) includes title, notes and palette. The [storage map](https://github.com/HarshaMatta/projNext/blob/e0dfe6b/supabase/STORAGE_MAPPING.md) and strict record decoding make compatibility a first-order decision. Confirm the effective contract at the local head before changing it.

The supplied handoff reports local work through c4dedbd, including correctness changes at 947f8f2. The remote branch search did not return codex/next-make-time. Treat those outcomes as local evidence. Preserve the worktree, inspect staged and unstaged changes, identify the exact source SHA and record which commits are present before starting a feature branch.

The [coordination board](https://github.com/HarshaMatta/projNext/blob/coordination/next-v2/coordination/next-v2/state.json) at the previously reviewed revision 393 shows NX-066 in progress and NX-067, NX-068 and NX-070 planned. The [catalog](https://github.com/HarshaMatta/projNext/blob/main/planning/next-v2/tasks.json) places structural operations after project sync, recurrence after structural operations, and release profiling after NX-068 and NX-069. Reconcile the board with actual code and evidence. Do not count a merged change or a planned item as proof of runtime behavior.

## Implementation boundaries

- **Read path.** Add one project projection over existing task, project and session identities. Build an index by task ID once per snapshot. Both views consume it. Keep filters, scroll position, selection and unsaved previews local to the window.

- **Write path.** Use the repository’s typed mutations and reviewed actions. Check revisions and local overlap inside the same write transaction. A local transaction cannot prevent another device taking the same slot. Detect conflicts after sync and ask the user to resolve every conflicting edit. Show both versions and preserve unsent work. No automatic field merge or silent last-write-wins.

- **Schema.** Inspect the actual contract for project dates and explicit work state. If absent, propose optional typed dates and a backward-compatible four-state workflow and separate credited minutes. Preserve legacy open and completed states. Avoid storing dates in project notes or inferring status from a booking. Version strict payloads or negotiate capability before new fields reach old clients.

- **Upgrade.** Test old databases and fresh installs with null dates, old priorities, completed tasks and imported structures. Verify IDs, counts, dates and existing notes before and after. Roll out compatible readers before enabling writes. An older client must preserve newer fields or refuse unsafe edits clearly.

- **Offline.** Persist a newly captured task and its session with stable IDs. Send the task before its dependent session. If the parent is rejected, hold the child locally, show a repair action and continue unrelated writes. Retry idempotently. Reopening the app cannot lose the draft.

- **Privacy.** Preserve account isolation and existing connector scopes. Moving an Inbox ticket into a private project must remove access for Inbox-only assistants. Sign-out clears visible data, widgets and derived caches. Keep task titles and notes out of telemetry.

# 7 Production sequence

Follow the [repository working agreement](https://github.com/HarshaMatta/projNext/blob/main/planning/next-v2/WORKING_AGREEMENT.md). The following work packages are proposed sequencing, not assignments on the live board. Product decisions belong to Harsha. Engineering owns implementation and evidence. A separate reviewer verifies integration.

| Package | Work and dependencies | Evidence required to exit |
| --- | --- | --- |
| A · Baseline | Reconcile remote, local branch and ownership. Inventory uncommitted work. Build the current app. Start the release audit now. | Exact SHA, reproducible commands, test exclusions, existing failures and screenshots. |
| B · Contract | Resolve status, effort semantics and dates. Verify sync capability and plan the upgrade. | Signed-off field mapping, old and new record tests, migration and rollback rehearsal. |
| C · Shared calculations | Implement project projection, coverage, risk and deterministic fixtures after B. | Fixtures A and B plus overlap, empty, unknown, late and time-zone cases. |
| D · Linear | Add project entry, creation, editing, order and filters. Reuse existing controls. | PV-01 through PV-10 on both platforms. Prove structural writes or keep the release blocked. |
| E · Timeline | Reuse the schedule’s time calculations. Add task lanes, navigation, markers, accessible moves and resizing. | PV-11 through PV-15. Record one move and one resize through both input methods. |
| F · Make Time | Connect scoped planning to existing bookings, approvals and replanning. | PV-16 through PV-18, cancellation with no writes, stale preview rejection and cross-project conflicts. |
| G · Integrate and freeze | Complete the vertical workflow on the signed build. Freeze new features once both views work. | Independent review, project sync acceptance, full regression report and accepted scope exceptions. |
| H · Release | Personal trial, external beta, fixes and release candidate review. | Reproducible candidate and explicit ship or hold decision. |

**Scope control.** After freeze, accept fixes for correctness, reliability, accessibility, review compliance and essential usability. Put feature ideas in a post-launch list. If schedule pressure requires a cut, first drop optional convenience features such as remembered filters or extra zoom levels. Removing either view, offline integrity or approval requires a fresh scope decision.

# 8 Release blocker register

The first two entries reflect concrete gaps in the supplied evidence. The remaining entries are checks to perform. An unverified check is not a confirmed defect. Assign a named owner, next action, reproduction, affected build, severity and evidence link to every open item.

| Gate | Current evidence | What closes it |
| --- | --- | --- |
| R1 · Project and session sync | NX-066 remains in progress. Local test results alone cannot prove signed-in convergence. | Two signed-in test devices agree after offline edits, interrupted replay, a zone change, cursor reset, deletion and relaunch. |
| R2 · Native coverage | The handoff reports iOS compilation and Mac tests. No current signed candidate runtime evidence was supplied. | Execute critical flows on a physical iPhone and Mac. Repeat on the oldest supported OS and a compact display. Record exclusions. |
| R3 · Data integrity | Audit required for the new fields, ordering and competing moves. | Migrated and fresh databases agree. No lost edits, duplicate sessions, silent overwrites or orphaned records. |
| R4 · Scope and privacy | Verify account switches, revoked assistants, cross-account links, logs and deletion. | Negative tests pass. Privacy disclosures match actual app and third-party behavior. |
| R5 · Everyday use | Confirm fresh install, Apple sign-in and subsequent offline entry, first capture, planning, completion and recovery. | A new tester can complete the core journey using only the app. No inaccessible primary action. |
| R6 · Performance | No measurements for the final timeline yet. | Benchmark a normal and large store, repeated edits and scroll. Record cold launch, input latency, memory growth and hangs on named devices. |
| R7 · Operations | Recovery rehearsal needs fresh evidence. A prior handoff recorded Docker unavailable. | Restore a disposable backup, test replay, measure data gap and restore time. Verify monitoring, support route and rollback owner. |
| R8 · Distribution | Review both platform targets and their production configuration. | Signed archives install. Verify entitlements, production endpoint, upgrade path, store metadata, support links and reviewer access. |

**Severity policy.** P0 stops distribution for data loss, privacy exposure, unrecoverable corruption or a broken core flow with no safe recovery. P1 is a required MVP behavior or serious reliability issue and blocks public release until fixed or formally removed from scope. P2 covers nonessential improvements. P3 covers deferred product work. Reproducible crashes and sync failures take priority over feature polish.

# 9 Verification and rollout

## Scenarios to run on the candidate

| Scenario | Pass condition |
| --- | --- |
| Capture with no network, book a block, force quit and reopen | Both records survive. Reconnect produces exactly one of each. |
| Two devices move the same block | A stale write is rejected or reviewed. Both settle on one session ID and one accepted interval. |
| Two devices book the same empty hour | A collision is surfaced and repairable. Capacity never counts the hour twice. |
| Move a task with active filters | No hidden sibling is accidentally reordered. Clearing filters restores the intended manual sequence. |
| Move or resize one of two sessions | Sibling session, completion state and deadline retain their values after sync and relaunch. |
| Old build opens a newer project | A safe read or explicit upgrade path preserves fields. No silent defaults overwrite the project. |
| No tasks, all complete, unknown estimates, a task with no deadline | Each state is understandable. No invented due dates, effort, urgency or division by zero. |
| Spring gap, repeated autumn hour, overnight work and travel | Instants retain identity. Civil dates remain stable. No invalid or duplicated slot. |
| Keyboard, VoiceOver, large text, light and dark | Every action has a label, visible focus, adequate contrast and an alternative to dragging. |
| Existing app regression | Today, Schedule, To-do, widgets, Shortcuts, import and supported assistant flows still work. No general UI redesign. |

Run domain and storage suites, native unit and UI tests, integration and disaster recovery checks on the same candidate revision. Separate build success from runtime success. Record exact SHA, build number, OS, device, fixture version, command, outcome and skips. Retrying a flaky failure is evidence to investigate it. A green retry alone does not close it.

## Seven day personal trial

Before the trial, record three ordinary mornings using the current planning workflow. Use synthetic data until integrity checks pass. During the trial keep an independent record of hard deadlines so a prototype failure cannot cause a missed commitment.

- **Days 1 and 2.** Capture ordinary tasks, set up a research project and plan a morning. Time from opening Next to accepting a credible plan.

- **Days 3 and 4.** Add a competing deadline, interrupt a session and move work between devices. Time from noticing the interruption to an accepted replacement.

- **Days 5 and 6.** Work offline, reconnect and compare devices. Complete and reopen tickets. Record any time another app was needed and why.

- **Day 7.** Reconcile commitments against the independent record. Compare forgotten tasks, surprises and time spent planning against baseline.

**Proposed targets.** Median morning planning under three minutes. Median routine rescheduling under 30 seconds. Zero lost deadlines, zero duplicate blocks and fewer forgotten commitments than baseline, or zero if the baseline was zero. Record sample counts and actual timings. A quiet week with no disruptions needs a staged interruption before drawing a conclusion.

## TestFlight and submission

1. **Internal build.** Verify release signing, distribution profiles, bundle IDs, app groups, environment selection, clean installation and upgrade. Recheck [Apple’s current submission requirements](https://developer.apple.com/news/upcoming-requirements/) at archive time.

2. **Public TestFlight.** Go directly to a public link after internal safety checks and the personal trial. No separate closed cohort. Cap enrollment against measured free-tier capacity, initially up to 50 as a suggested ceiling. Complete applicable beta review. Record device, build, failed steps and recovery.

3. **Privacy and review.** Check the [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) and [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/). Verify in-app deletion if account creation is supported. Supply working reviewer access and live services for account-dependent flows. Review SDK disclosures, permission purpose strings and applicable privacy manifests.

4. **Release candidate.** Verify screenshots and claims against the actual build. Remove test-only routes and unsupported promises. Record known limitations and a recovery contact. Re-run affected checks after every candidate change.

5. **Launch and recovery.** Start with a monitored release. Watch crashes, failed saves, unresolved conflicts and duplicate retries without recording private content. If integrity fails, pause distribution where possible, disable affected writes through a tested control if available, preserve local pending work and ship a verified fix. Rehearse this path before launch.

## Final decision

**Ship** when both views and the complete project journey pass, every applicable release gate has evidence, there are no unresolved P0 or P1 defects, and Harsha and an independent reviewer accept the candidate. **Hold** if any gate lacks evidence, a destructive operation cannot recover, or the trial exposes a recurring failure in the main workflow. No public date is committed.

**Codex kickoff.** Start package A now. Read the work order near the top. Preserve local work, identify the first reproducible defect and write a failing test before a targeted fix. Never treat a missing branch as evidence the feature was never built.

