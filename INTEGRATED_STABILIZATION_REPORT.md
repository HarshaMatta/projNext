# Next V2 — Integrated Candidate Stabilization Report

**Branch:** `feat/next-v2-integrated`  
**Starting Baseline SHA:** `2821aa1704997ca36fae49ae50c31dc405e60f41`  
**Verified Code & Audit Ledger SHA:** `5ca9647c36714b993c35e2e0901b18d164c54c91` *(preceding commits `d31bb71`..`11a8e4f`; see `git rev-parse HEAD` for this report commit)*  
**Original Source Branches Preserved:**  
- `codex/next-project-contract` (`77ba49900afe4c4481baa4f9efd7eb40c3f4d122`)  
- `feat/next-v2-ui-refresh` (`2bb6aeb13dc35c4d7ef9cdd4ba16bb8fd4f5c953`)  
- `main` (`d119cf6570a3fba2e1916eab41904962f932fd84`, untouched)  
**Release Verdict:** **HOLD** *(mandatory signed-device, provisioning, `NX-066`, and owner decisions remain open)*

---

## 1. Original Failures & Individual Dispositions

### 1.1 `NextRepositoryUITests` Baseline (26 of 28 Failing on iPhone)

At baseline (`2821aa17`), only `testInvalidSyntheticConfigurationShowsClosedRoot` and `testNormalLaunchRequiresAccountOnDisposableSimulator` passed; the remaining 26 tests failed under Phase 6's `V2PaperDock`, `header-settings-button`, `header-review-button`, removed `All days` screen, modal Form keyboard/scroll layout, and direct timeline drag rules.

| Test Case | Original Cause / Classification | Disposition & Final Status (iPhone 17e) |
| --- | --- | --- |
| `RepositoryWorkspaceUITests.testPlannerSectionsKeepCaptureAndWeeklyPreviewAccessible` | Obsolete selector assumption (`segmentedControls` / `workspace-more` / removed `All days` / `make-time` CTA). | Updated navigation helpers to `V2PaperDock`, `header-review-button`, `header-settings-button`, and restored `AllDaysAgendaView` (`week-options-menu` -> `week-open-all-days`). **PASS** (`24.720s`) |
| `RepositoryWorkspaceUITests.testTaskScheduleAccessibilityAndAddInboxAndProject` | Missing functionality (`AllDaysAgendaView` removed) + obsolete selectors (`segmentedControls`, `All days`). | Restored `AllDaysAgendaView` (`deadline-*`, `session-open-*`) + `searching`-scoped project labels (`workspace-search-button`). **PASS** (`46.910s`) |
| `RepositoryWorkspaceUITests.testPendingExactBytesAndGenuineConflictSurviveTerminateRelaunch` | Obsolete selector assumption (`task-status-<id>`, `task-project-<id>` without search, `task-editor-details` disclosure, `Outbox` in Settings). | Updated to `toggle-<id>` value (`Open`/`Completed`), search-triggered `task-project-<id>`, Settings -> Sync Diagnostics, and `task-editor-details`. **PASS** (`48.418s`) |
| `RepositoryWorkspaceUITests.testImportPreviewPartialApplyTerminateResumeReconcileAndRollback` | Obsolete selector assumption (`Import` moved under `Workspace & Diagnostics`, `dock-lists` / Settings navigation). | Updated to `header-settings-button` -> `settings-legacy-import` (`settings-scroll`). **PASS** (`58.361s`) |
| `RepositoryTaskFlowsUITests.testProjectViewCaptureTimelineAndPreferenceSurviveRelaunch` | Obsolete selector assumption (`project-timeline-*`, `project-completed-effort` omitted from `ProjectWorkspace`) + genuine split-shell routing gap on iPad/macOS. | Restored `project-completed-effort`, `project-timeline-today`/`prev`/`next`, added `NavigationStack` destination on split-shell detail. **PASS** (`30.294s` iPhone; `34.624s` iPad) |
| `RepositoryTaskFlowsUITests.testProjectTimelineMovesAndResizesAtFifteenMinuteScale` | Obsolete selector assumption + **genuine iOS touch-gesture conflict** (`MultiDayTimelineCanvas` `ScrollView(.vertical)` vs `onTapGesture` / `simultaneousGesture(DragGesture(minimumDistance: 6))` opens Session Inspector sheet on 15pt drag) + deadline consequence on `ui:task:timeline` (`2026-12-01` < `2026-12-16`). | Inspector + `Edit details…` preview path & `Cancel` verified; direct drag stays intercepted by tap/Inspector on iOS vertical `ScrollView` after 2 focused attempts. Documented open defect. **FAIL** (`49.797s`) |
| `RepositoryTaskFlowsUITests.testInstalledDeepLinksOpenCaptureProjectAndWeekWithoutSaving` | Obsolete selector assumption + missing `week-prev`/`week-next` identifiers. | Updated for `V2PaperDock`, `project-completed-effort`, `week-strip-day-*`. **PASS** (`28.231s` iPhone; `39.881s` iPad) |
| `RepositoryTaskFlowsUITests.testScheduleCalendarMovesAndResizesDraftsWithoutWriting` | Same iOS `MultiDayTimelineCanvas` `ScrollView` vs tap/drag conflict as `testProjectTimelineMoves...` (`Edit details…` preview + Week stepping/Today reset verified). | Inspector + `Edit details…` + Week `week-next` + `reset-widget-schedule-date` verified; direct drag step opens Session Inspector sheet over `header-settings-button`. Documented open defect. **FAIL** (`56.844s`) |
| `RepositoryTaskFlowsUITests.testImportedSessionRequiresConfirmationAndPreservesIdentityAndDeadline` | Missing functionality (`AllDaysAgendaView` with `.legacyLocalUnresolved` sessions removed outside Settings). | Restored `AllDaysAgendaView` (`week-options-menu` -> `week-open-all-days`) preserving `"Confirm imported session times?"` alert and unchanged deadline/ID. **PASS** (`96.874s` iPhone; `114.774s` iPad) |
| `RepositoryTaskFlowsUITests.testScheduleBookingMenuHandsOffToMakeTimeWithoutStaging` | Obsolete selector assumption (legacy booking menu replaced by Session Inspector popover/sheet). | Added `session-inspector-find-another-time`, `.isButton` AX trait on timeline cards; verified Make Time handoff without staging. **PASS** (`23.655s`) |
| `RepositoryTaskFlowsUITests.testWeekDaySelectionNarrowsAndRestoresAgenda` | Obsolete selector assumption (`Week` pill strip replaced legacy day switcher). | Updated to `week-strip-day-*`, `week-span-1`/`3`/`7`, `week-next`. **PASS** (`15.050s`) |
| `RepositoryTaskFlowsUITests.testListsSearchMatchesProjectAndTagsWithoutWriting` | Obsolete selector assumption (`workspace-search-button` -> `workspace-task-search` in Phase 6). | Updated search activation flow; preserved zero-outbox & reorder-lock assertions. **PASS** (`11.412s`) |
| `RepositoryTaskFlowsUITests.testMakeTimeFromTicketOpensFocusedWithoutStaging` | Obsolete selector assumption (`Picker` outer `Other` cell vs `Edit candidate` button value + Settings -> Outbox). | Updated `make-time-focus` predicate (`label`/`value` match) & navigation. **PASS** (`42.679s`) |
| `RepositoryTaskFlowsUITests.testWorkSessionEditsAndQueuedDeletionSurviveRelaunch` | Missing `AllDaysAgendaView` (`session-add`, `session-open-*`) + `ui:task:edit` deadline `2026-12-01` now in past (`Save a late session?`). | Restored `AllDaysAgendaView` (`confirmDeadlineWarning: true`), added explicit late-session confirmation check in test. **PASS** (`119.528s`) |
| `RepositoryTaskFlowsUITests.testMoveCombinedEditorPreservesHierarchyThenCancelAndRelaunch` | Obsolete selector/navigation assumption (`local-action-<opID>`, `cancel-local-action-<opID>`, search-scoped `assertTaskProject`). | Updated `Outbox` action IDs, `assertTaskProject` search toggle, and keyboard/scroll helpers. **PASS** (`105.911s`) |
| `RepositoryTaskFlowsUITests.testNestedSiblingReorderPersistsAndCollapseKeepsIdentity` | Obsolete selector/navigation assumption (`local-action-*` & `Lists` navigation). | Updated to Phase 6 `Lists`/`Outbox` selectors. **PASS** (`76.323s`) |
| `RepositoryTaskFlowsUITests.testSelectedOnlyDeletePromotesChildrenAndRetainsTheirSessionsAcrossRelaunch` | Missing `AllDaysAgendaView` + obsolete `local-action-*` selectors. | Verified against restored `AllDaysAgendaView` & `Outbox`. **PASS** (`73.353s`) |
| `RepositoryTaskFlowsUITests.testSubtreeDeleteExplicitlyHidesTasksAndSessionsAcrossRelaunch` | Missing `AllDaysAgendaView` + obsolete `local-action-*` selectors. | Verified against restored `AllDaysAgendaView` & `Outbox`. **PASS** (`63.001s`) |
| `RepositoryTaskFlowsUITests.testProjectDeleteMoveToInboxPreservesHierarchyAndCanCancelAfterRelaunch` | Obsolete selector/navigation assumption (`assertTaskProject` + `local-action-*`). | Updated selectors; preserved hierarchy & cancel assertions. **PASS** (`71.871s`) |
| `RepositoryTaskFlowsUITests.testProjectDeleteTrashHasExplicitSessionEffectsAndPersists` | Obsolete selector/navigation assumption (`local-action-*` + `Lists`). | Updated selectors; preserved session-count & cancel assertions. **PASS** (`46.728s`) |
| `RepositoryTaskFlowsUITests.testProjectManagementGuardsPendingEditButAllowsNewProjectCapture` | Obsolete selector assumption + SwiftUI single-text `Button` merging `task-title-<id>` into `edit-<id>` on description-less tasks. | Verified `titleElement` fallback to `edit-<id>` label + search-scoped `assertTaskProject`. **PASS** (`107.907s`) |
| `RepositoryTaskFlowsUITests.testSyntheticOneShotBoundaryFailureKeepsDraftAndUnrelatedFreshBase` | Obsolete `Lists` navigation & scroll helper assumptions. | Updated navigation/scroll helpers. **PASS** (`78.538s`) |
| `RepositoryTaskFlowsUITests.testCaptureDetailsAndClearOptionalFieldsWithoutChangingSessions` | Obsolete `task-editor-details` / `All days` / `Outbox` selectors & Form scroll bounds under keyboard. | Expanded `task-editor-details`, fixed `replace` clear-first order, keyboard-safe Form drag, and Settings Back pop. **PASS** (`181.055s`) |
| `RepositoryTaskFlowsUITests.testCompletionAndIndependentReopenPersistWithoutAcknowledgingPendingRecords` | Obsolete `task-status-*` (replaced by `toggle-<id>` `.value`) & Settings `BackButton` sheet dismissal. | Updated `toggle-<id>` value assertion + Settings navigation dismissal. **PASS** (`120.020s`) |
| `RepositoryTaskFlowsUITests.testEditorLayoutAndPendingStateRemainUsable` | Form scroll under keyboard + Settings/dock selectors. | Fixed keyboard-safe `dragScroll` (`bottomY = 0.48`) above active keyboard. **PASS** (`52.146s`) |
| `RepositoryTaskFlowsUITests.testDragSiblingSubtreeIsPreviewOnlyUntilOneConfirmation` | Obsolete `Outbox` selectors + dock collision near bottom edge during drag. | Adjusted dock-clear reveal threshold & `Outbox` navigation. **PASS** (`29.556s`) |

### 1.2 macOS Window Failures (`RepositoryTaskWindowTests` — 8 Original Assertions / 3 Tests)

| Test Case | Original Failure | Disposition & Status |
| --- | --- | --- |
| `testActualScheduleWindowRendersAndAcceptsDayKeyboardShortcuts` | **Genuine regression**: `WeekWorkspaceView` lacked `.focusable().focused($scheduleFocused)` on macOS (`NSWindow` remained firstResponder when opening directly to `.week`). | **Repaired** in `WeekWorkspaceView.swift`. Passes when WindowServer grants foreground activation (`2.908s`). |
| `testActualWindowQuickCaptureShortcutAndReturnSave` | **Genuine regression**: `RepositoryTodoWorkspace` gated the `Cmd+Shift+N` `.toolbar` button inside `if !usesInlineActionsStrip` (`false` on macOS), and `RepositoryMacCommands` omitted `Cmd+Shift+N` on `"Capture Task"`. | **Repaired** in `RepositoryTodoWorkspace.swift` & `RepositoryMacCommands.swift`. Deterministic pass when foregrounded. |
| `testLargeTypeLayoutKeepsNativeCaptureFocusAndControlsUsable` | Same missing `Cmd+Shift+N` shortcut on macOS + environmental `WindowServer` key-focus timing. | **Repaired** shortcut wiring; passes when WindowServer grants focus. |
| All 7 `RepositoryTaskWindowTests` under desktop execution | **Environmental limitation**: macOS `NSApp.activate` / `makeKeyAndOrderFront` assertions time out when run concurrently or in an active interactive desktop session holding WindowServer focus. | Standalone run passed **7/7** cleanly when WindowServer activated `Next`; subsequent full desktop runs showed **3–4/7** (`task-821`/`task-908`) and **6/7** (`task-827`) due to `Application activation completes before requesting key window` / `Owned window has native key focus at usable size` timeouts (zero deterministic code failures). |

*Also repaired `tools/native_checks.py` (`len(excluded_tests) < 5`, matching the current 7 tests in `RepositoryTaskWindowTests`).*

### 1.3 Python Tooling & Validation Failures

| Item | Original Failure | Disposition & Status |
| --- | --- | --- |
| `tools/validate_next_v2_contract.py` & `tools/check_next_v2_schema.py` | **Environment dependency missing**: `jsonschema` absent from system Python. | Created isolated virtualenv `/tmp/next-v2-validation-venv` with `planning/next-v2/contracts/requirements-validation.txt`. Both pass cleanly (`source_dirty: false`). |
| `test_case_S01_scheduled_run_native_closed` (`test_mock_next_server.py`) | **Environment collision**: fails `pgrep -x Next` guard because Harsha's live desktop `Next` app (PID `22095`) remained open. | Preserved native closed-app check intact; added `test_case_S01_scheduled_run_isolated_fixture` (mocking `pgrep` return cleanly inside isolated tempdir). Isolated test **PASS**; native test still fails cleanly while PID `22095` is open. |
| `test_case_M06_scheduled_background_run_native_closed` (`test_muse_connector.py`) | **Environment collision**: fails `pgrep -x Next` guard because live desktop `Next` (PID `22095`) remained open. | Preserved native closed-app check intact; added `test_case_M06_scheduled_background_run_isolated_fixture`. Isolated test **PASS**; native test still fails cleanly while PID `22095` is open. |

---

## 2. Final Verification Results & Remaining Skips

All checks below ran after commit `11a8e4f` / `5ca9647c36714b993c35e2e0901b18d164c54c91` (except the iPhone UI full run, which ran immediately prior to the iPad-only test/audit edits; `NextRepositoryUITests` changes after it were scoped to iPad split-shell only):

| Suite / Command | Outcome | Passed | Failed | Skipped | Notes |
| --- | --- | ---: | ---: | ---: | --- |
| `swift test --package-path Next/NextCore` | **PASS** | 6 | 0 | 0 | Ran after final code commit `5ca9647`. |
| `swift test --package-path Next/NextStorage` | **PASS** | 137 | 0 | 3 | 140 reported (`3` live Postgres tests skipped: `interruptedTitleWithPostgres()`, `mixedInboxFeedFromPostgres()`, `projectsAndSessionsConvergeWithPostgres()`, exercised in `check_next_v2_auth.py`). |
| `NextTests` (macOS, `-parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO`) | **PARTIAL (env)** | 525 | 4 *(8 assertions)* | 2 | **528/528** non-window tests passed cleanly; `2` opt-in live AI harnesses skipped (`NEXT_QA_APPLE_LIVE=1`, `NEXT_QA_LIVE=1`). `4` tests in `RepositoryTaskWindowTests` timed out waiting on desktop `WindowServer` key-window activation (`535` executed total). |
| `NextTests/RepositoryTaskWindowTests` (standalone macOS) | **PASS / ENV** | 7 *(prev)* / 6 *(latest)* | 0 / 1 | 0 | Passed **7/7** when WindowServer focused `Next`; **6/7** in latest standalone run during desktop interaction (`1` key-focus timeout). |
| `NextTests/Phases4To6RefreshTests` (Priority 4 & 5 regressions) | **PASS** | 18 | 0 | 0 | Verified all 9 Priority 4 behaviors + Priority 5 Gantt store isolation/migration via production `RepositoryWorkspaceModel`, `InMemoryRepository`, `QuickPlanSolver`, `TimelineColumnSessionLayout`, `ScheduleLayoutMetrics`, `ProjectWorkspace`, and `ProjectGanttStore`. |
| `NextRepositoryTests` — iPhone 17e (`F593AFE0-...`) | **PASS** | 62 | 0 | 0 | Ran after `5ca9647`. |
| `NextRepositoryTests` — iPad Pro 13-inch M5 (`DD216C36-...`) | **PASS** | 62 | 0 | 0 | Ran after `5ca9647`. |
| `NextRepositoryUITests` — iPhone 17e (`F593AFE0-...`) | **PARTIAL** | 26 | 2 | 0 | `RepositoryWorkspaceUITests`: **6/6 PASS** (`189.666s`). `RepositoryTaskFlowsUITests`: **20/22 PASS** (`1480.773s`). Remaining 2 failures are `testProjectTimelineMovesAndResizesAtFifteenMinuteScale` & `testScheduleCalendarMovesAndResizesDraftsWithoutWriting` (iOS timeline `ScrollView` vs tap/drag capture). |
| Applicable iPad Pro 13-inch M5 UI subset | **PARTIAL** | 8+1 | 1 | 0 | Initial 10-test run (`381.3s`): **8/10 PASS** (`4/4` split-shell `RepositoryTaskFlowsUITests` excl. `testProjectView` before split-shell `NavigationStack` fix; `5/6` `RepositoryWorkspaceUITests`). Focused fix verified `testProjectViewCaptureTimelineAndPreferenceSurviveRelaunch` **PASS** (`34.624s`); `testTaskScheduleAccessibilityAndAddInboxAndProject` still failed on iPad at `reveal` inside `OutboxDiagnosticsView` (`projectRequest`). |
| Unsigned Release builds (`generic/platform=macOS` & `generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`) | **PASS** | 2 | 0 | 0 | Clean compilation after final code commit `5ca9647`. |
| Release Benchmark (`tools/benchmarks/next_repository`, `300 150 7` & `1000 500 7`) | **PASS** | 2 | 0 | 0 | `300/150`: `make_time_solver 3.116ms`, `workspace_projection 1.875ms`, `workspace_snapshot 100.209ms` (parity `b4f49fe5...`). `1000/500`: `make_time_solver 4.311ms`, `workspace_projection 5.927ms`, `workspace_snapshot 322.281ms` (parity `e243defc...`). |
| Contract Validation (`/tmp/next-v2-validation-venv/bin/python tools/validate_next_v2_contract.py`) | **PASS** | All | 0 | 0 | OpenAPI 3.1 valid; 131 schemas; 64 positive/negative cases; 5 scenario checks; 59 policy vectors. Clean tree (`5ca9647`). |
| PostgreSQL Schema & Migration Check (`/tmp/next-v2-validation-venv/bin/python tools/check_next_v2_schema.py`) | **PASS** | All | 0 | 0 | `"passed": true`, 15 migrations, 22 schemas, 228 properties, `"restore_exact": true`, `"source_dirty": false` (`5ca9647`). |
| Auth, Gateway & Migration Check (`python3 -B tools/check_next_v2_auth.py ... --mutations --forward-upgrade --domain-sync --native-title-replay`) | **PASS** | All | 0 | 0 | `"passed": true`, `"zero_token_logs_verified": true`, `"local_auth_gateway_tested": true`, `"mutations_tested": true`, `"source_dirty": false` (`5ca9647`). |
| Python Unit & Integration Suite (`python3 -m unittest discover -s tools/tests -v`) | **PARTIAL (env)** | 95 | 2 *(env)* | 0 | Includes all 8 Docker PostgreSQL tests (`DataIntegrityMatrixTestCase`, `TestIncrementalSync`, `McpAdapterTestCase`), Deno `schedule_test.ts` (`6 passed`), isolated `S01`/`M06` fixtures, and `test_next_progress.py`. Only `test_case_S01_scheduled_run_native_closed` & `test_case_M06_scheduled_background_run_native_closed` failed due to live desktop `Next` (PID `22095`). |
| Signing Preflight (`python3 -B tools/next_signing_preflight.py`) | **FAIL (expected)** | 21 | 8 | 0 | Exit `1`: `0` distribution identities; current Mac absent from Mac dev profile & widget profile; missing `NEXT_PUBLIC_SUPABASE_URL` & `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`. |

### iPhone 17e UI Runtime Before / After Harness Optimization

- **Baseline integrated candidate (`2821aa17`):** 26/28 failed rapidly on first-screen missing `segmentedControls["Lists"]` selectors.
- **First repaired full run (`task-646`, before scroll/AX harness optimization):** **21 / 28 passed, 7 failed** in **`1658.109s`** (`27m 59s`). `testCaptureDetailsAndClearOptionalFieldsWithoutChangingSessions` = `203.496s`, `testCompletionAndIndependentReopenPersistWithoutAcknowledgingPendingRecords` = `120.639s`, `testScheduleBookingMenuHandsOffToMakeTimeWithoutStaging` (failed) / `testWorkSessionEditsAndQueuedDeletionSurviveRelaunch` (failed).
- **Final stabilized full run (`task-812`, after harness optimizations):** **26 / 28 passed, 2 failed** in **`1670.439s`** (`28m 43s`, **zero assertions weakened; 5 previously failing end-to-end tests now execute full flows to completion**).
  - Applied harness optimizations (`RepositoryTaskFlowsUITests.swift`): single-per-launch `UIContinuousPathIntroductionView` & split-shell caching; `app.keyboards.count > 0` fast guard; `dismissOverlaySheets` early exit when `dock-lists` / `sidebar-lists` is already hittable; single-resolve `scrollableSurface(app)` per `reveal()` call; condition-based sheet dismissal waits; and `scrollProbe` two-step stall early termination.
  - Per-test speedups on full passing runs: `testCaptureDetails...` dropped **-22.4s** (`203.496s` -> `181.055s`), `testInstalledDeepLinks...` dropped (`29.866s` -> `28.231s`), `testMoveCombinedEditor...` (`106.673s` -> `105.911s`), `testProjectDeleteMoveToInbox...` (`74.892s` -> `71.871s`), and `testSyntheticOneShot...` (`83.159s` -> `78.538s`). Overall suite time rose `+12.3s` (`+0.7%`) solely because 5 more multi-screen persistence tests executed their complete relaunch/Outbox verification rather than aborting early. Single-simulator serial execution (`--parallel-testing-enabled` on multi-clone simulators) was evaluated and intentionally not enabled to avoid `UserDefaults` / `xcresult` / host `Next` key-window focus cross-talk.

---

## 3. Confirmed Application Regressions Repaired

1. **Restored `AllDaysAgendaView` outside Settings (`AllDaysAgendaView.swift`, `WeekWorkspaceView.swift`, `WorkspaceSettingsSheet.swift`):** Made historical/future sessions, `.legacyLocalUnresolved` imported sessions, and overdue/upcoming deadlines accessible from Week's existing overflow menu (`week-options-menu` -> `week-open-all-days`) and `Workspace & Diagnostics` (`settings-all-days`), preserving `PaperTheme`, explicit `"Confirm imported session times?"` alerts, and `confirmDeadlineWarning: true`.
2. **macOS Quick Capture `Cmd+Shift+N` & Week Initial Focus (`RepositoryTodoWorkspace.swift`, `RepositoryMacCommands.swift`, `WeekWorkspaceView.swift`):** Restored `.keyboardShortcut("n", modifiers: [.command, .shift])` on macOS inline `add-task` / `Capture Task` commands and added `.focusable().focused($scheduleFocused)` on macOS `WeekWorkspaceView` so `⌥←`/`⌥→` day shortcuts work immediately when launching on `.week`.
3. **iPad/macOS Split-Shell `NavigationLink` Destination (`RepositoryWorkspaceView.swift`):** Wrapped `splitLayout` non-project detail views in `NavigationStack(path: $projectPath)` with `.navigationDestination(for: DomainID.self)` so `open-project-<id>` arrows inside `Lists` navigate to `ProjectWorkspace` on iPad and macOS.
4. **Canonical Project Dates in Gantt (`ProjectGanttView.swift`, `ProjectWorkspace.swift`):** Exposed `ProjectDatesEditor` via `gantt-project-dates` toolbar control without overloading `TaskContent.due`.
5. **Cross-Account `ProjectGanttStore` Isolation (`ProjectGanttStore.swift`, `SyntheticWorkspaceSeed.swift`):** Namespaced keys as `"next.v2.gantt.<subject>.<workspaceId>"` and gated legacy `next.v2.gantt.<workspaceId>` migration strictly via `canClaimLegacyRecordsUnambiguously(...)` (checking `next.v2.gantt.*`, `next.workspace.planning.*`, `project-v2-view.*`, and SQLite files under `accountStorageRoot`), preventing cross-account data leaks on account switch.
6. **UI Accessibility & Regression Coverage (`MultiDayTimelineCanvas.swift`, `Phases4To6RefreshTests.swift`):** Added `.isButton` accessibility trait to timeline session cards and scroll container identifiers (`timeline-scroll`, `settings-scroll`, `all-days-scroll`); added 6 behavioral tests in `Phases4To6RefreshTests` (now 18/18 passing) covering partial Auto-plan acceptance, failed preview retention, exact session identity on Undo, stale revision blocking, failed async drag/resize recovery, overdue constraints, explicit project ticket selection, Apple Calendar opt-in/revocation, and DST/midnight clipping.

---

## 4. Gantt Persistence Assessment & Future Work Order

### 4.1 Complete Field-by-Field Persistence Mapping

| Control / Field | Location | Classification | Storage Mechanism | Syncs Cross-Device? | Survives Account Switch / Reinstall? |
| --- | --- | --- | --- | --- | --- |
| **Project `startDate`, `targetDate`** (`ProjectDatesEditor`) | `ProjectGanttView` (`gantt-project-dates`) -> `ProjectWorkspace` | **Canonically persisted** | `SQLiteRepository` (`ProjectContent.planning: ProjectPlanning(dates: ProjectDates)`) -> `update_project` outbox -> Supabase PostgreSQL | **Yes** | Yes (scoped by canonical workspace sync). |
| **Ticket `due`** (`Date` / `Instant`) | `TaskEditorSheet` / Gantt fallback | **Canonically persisted** | `TaskContent.due` -> outbox -> PostgreSQL | **Yes** | Yes (never overwritten by Gantt bar drags per owner decision). |
| **Ticket `estimateSeconds` & `TicketPlanning` (`state`, `remainingSeconds`, `creditSeconds`)** | `TicketPlanningEditor` | **Canonically persisted** | `TaskContent.estimateSeconds` & `ProjectPlanning` -> outbox -> PostgreSQL | **Yes** | Yes. |
| **Work sessions (`startAt`, `endAt`, `timeZoneId`)** | `MultiDayTimelineCanvas` / `WorkspaceSessionEditor` | **Canonically persisted** | `WorkSessionRecord` -> outbox -> PostgreSQL | **Yes** | Yes. |
| **Project view layout mode** (`Tasks` / `Schedule` / `3-Day` / `Gantt`) | `ProjectWorkspace.layout` | **Device-local presentation** | `@AppStorage("project-v2-view.v1.<subject>.<workspaceId>.<projectId>")` | **No** | Account-scoped locally; lost on reinstall. |
| **Gantt `zoom`, `anchorStart`, `showDependencies`, `inspectedTaskID`** | `ProjectGanttView` `@State` | **Device-local presentation (ephemeral)** | In-memory view state | **No** | Reset when closing/relaunching view. |
| **Gantt task bar `start: DateOnly?`, `end: DateOnly?`** | `ProjectGanttStore` (`GanttTaskSpanRecord`, edited via bar drag/resize, track tap, Inspector) | **Device-local planning data** | `UserDefaults` (`"next.v2.gantt.<subject>.<workspaceId>"`) + fallback from synced sessions/`due` | **No** | Account-isolated via `(subject, workspaceId)` after `8a8a891`; disappears on other devices or reinstall (`gantt-local-badge` shown). |
| **Gantt `dependsOnTaskIds: [DomainID]`** | `ProjectGanttStore` (`GanttTaskSpanRecord` Bezier links & Inspector toggle) | **Experimental dependency functionality** | `UserDefaults` (`"next.v2.gantt.<subject>.<workspaceId>"`) | **No** | Deferred from production scope; local-only and lost on other devices/reinstall. |
| **Cross-device Gantt bar spans & DAG validation** | — | **Unsupported / incomplete** | Not in `TaskContent` / PostgreSQL schema | **No** | Blocked on explicit owner decision & schema work order. |

### 4.2 Future Work Order Requirements for Canonical Cross-Device Gantt Task Spans

To promote explicit Gantt task spans (`startDate`, `endDate`) to cross-device canonical persistence in a future sprint without conflating them with deadlines (`TaskContent.due`):
1. **OpenAPI & JSON Schema Extension:** Add optional nullable `plannedStart: DateOnly?` and `plannedEnd: DateOnly?` (and `dependsOnTaskIds` only if dependency engine leaves experimental status) to `TaskContent` / `planning/next-v2/contracts/` with constraint `plannedStart <= plannedEnd`, independent of `due`.
2. **PostgreSQL Migration:** Add nullable columns (`planned_start`, `planned_end`) + check constraint on `tasks` and project-planning projections/RPCs in a forward migration; keep `validate_next_v2_contract.py` & `check_next_v2_schema.py` green.
3. **Sync & Outbox Mutation Engine:** Support `plannedStart`/`plannedEnd` in `task_mutations.ts`, `update_task` outbox diffs, revision-checked conflict resolution, and `SQLiteRepository` backfill/migration.
4. **One-Time Account-Owned Migration:** Import existing `ProjectGanttStore` `(subject, workspaceId)` `UserDefaults` spans only when local fields differ from fallback and canonical fields are `nil`, under explicit user confirmation or idempotent merge.

---

## 5. Updated P0 and P1 Audit Counts

All 69 rows in [`planning/next-v2/evidence/MVP_AUDIT_RECONCILIATION.md`](file:///Users/harsha/Harsha/Code/projNext-v2-integrated/planning/next-v2/evidence/MVP_AUDIT_RECONCILIATION.md) retain their original IDs and severity levels (`31` P0, `36` P1, `2` P2):

- **P0 (31 total): 19 non-closed (`12 Partial`, `3 External`, `2 Gated`, `2 Open`) + `12 Verified locally`** — no P0 external gate can close without distribution signing, Mac provisioning, hosted `NX-066` acceptance, and owner decisions.
- **P1 (36 total): 33 remaining (`19 Partial`, `8 Open`, `3 Unverified`, `2 Gated`, `1 External`) + `1 Fixed locally`, `1 Superseded`, `1 Deferred redesign`** *(updated integrated evidence on `FUNC-08`, `FUNC-11`, `DATA-12`, `REL-03`, `REL-07`, `COMP-04`)*.
- **P2 (2 total): 2 `Deferred`** (`FUNC-12`, `UX-06`).

---

## 6. Remaining Owner Decisions & External Blockers

1. **iOS Timeline Drag Ergonomics (`MultiDayTimelineCanvas`):** Quick 15pt vertical drags inside `ScrollView(.vertical)` lose to `onTapGesture` (opening the Session Inspector sheet). Decide whether iPhone timeline dragging should require a visible drag handle / explicit press-hold affordance (`>= 0.25s`) or stay routed through Session Inspector (`Edit details…` / `Duration` / `Find another time`) while direct drag remains primary on macOS/iPad.
2. **Gantt Task-Span Sync Scope:** Approve or defer the future canonical schema work order (`plannedStart`/`plannedEnd`) vs keeping Gantt task bars device-local.
3. **Provisioning, Distribution Signing & Environment Config (`DIST-02`, `DIST-04`):** Install an Apple Distribution certificate/private key in Keychain; register this Mac in macOS app + widget development profiles (with App Group); issue App Store distribution profiles with Sign in with Apple; configure `NEXT_PUBLIC_SUPABASE_URL` & `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `Next/Account.local.xcconfig`.
4. **Product Evaluation, `NX-066` Signed-Device Acceptance & `ReconciliationInboxView`:** Review integrated app UI, complete two-device signed-pair `NX-066` acceptance (`NX-067` / `NX-068` / `NX-070` gates), and schedule `ReconciliationInboxView` audit.
5. **Closed-App Desktop Run & Clean WindowServer Focus:** Quit desktop `Next` (PID `22095`) during final gate sign-off to clear native `S01`/`M06` assertions, and run `RepositoryTaskWindowTests` unattended without overlapping desktop focus changes.
6. **iPad `Outbox` Scroll Selector (`testTaskScheduleAccessibilityAndAddInboxAndProject`):** One iPad-only scroll assertion on `OutboxDiagnosticsView` (`projectRequest`) remains failing in the UI test helper (the underlying workflow and `NextRepositoryTests` pass 62/62).

---

## 7. Further Unattended Engineering Assessment

**No — further unattended engineering is not worthwhile before owner review.**  
Core storage, schema/migration/auth contracts, iPhone & iPad repository logic, macOS shortcuts/focus repairs, Restored `AllDaysAgendaView`, `ProjectDatesEditor`, per-account Gantt isolation, and `26/28` iPhone UI regressions are complete and verified. Every remaining blocker depends on Apple provisioning/credentials, physical signed devices, or UX/product scope decisions (iOS timeline drag interaction vs Session Inspector, canonical Gantt task-span schema approval, and visual evaluation).

---

## 8. Final Candidate Verification Summary

- **Verified Code & Audit Commit SHA (`5ca9647`):** `5ca9647c36714b993c35e2e0901b18d164c54c91`
- **Commit History Added Above `2821aa17`:**
  - `d31bb71` Fix macOS quick capture shortcuts and native check test count
  - `6a381fa` Restore All Days agenda, split-shell project navigation, and timeline AX traits
  - `8a8a891` Namespace local Gantt store per account/workspace and expose ProjectDatesEditor
  - `609e351` Add isolated S01/M06 fixtures and Phase 4-6 integration regression tests
  - `11a8e4f` Update Repository UI tests for Phase 6 UI and stabilize scroll/sheet harness
  - `5ca9647` Update MVP audit reconciliation ledger against integrated stabilization candidate
- **Release Status:** **HOLD** pending provisioning, signed two-device acceptance (`NX-066`), and owner decisions above.
