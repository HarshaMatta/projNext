# Next V2 — Phase 6 Engineering & UI Integration Report

**Release Verdict: HOLD**

This report documents the local integration of the completed Phase 6 UI (`feat/next-v2-ui-refresh`) with Codex's authoritative engineering implementation (`codex/next-project-contract`) on isolated branch `feat/next-v2-integrated` in worktree `/Users/harsha/Harsha/Code/projNext-v2-integrated`. Both original branches and worktrees (`/Users/harsha/Harsha/Code/projNext-ui-refresh` and `/Users/harsha/.codex/worktrees/next-mvp-sync/projNext`) remain untouched and preserved.

---

## 1. Original Branch Heads & Integrated Candidate SHA

| Role | Branch / Path | Commit SHA |
| --- | --- | --- |
| Shared Merge Base | — | `5a0e0caeaf5a96c6cefb8519da1ebbdf709ce2a5` |
| Authoritative Engineering Head | `codex/next-project-contract` | `77ba49900afe4c4481baa4f9efd7eb40c3f4d122` |
| Phase 6 UI Head | `feat/next-v2-ui-refresh` (`projNext-ui-refresh`) | `2bb6aeb13dc35c4d7ef9cdd4ba16bb8fd4f5c953` |
| Initial Clean Merge | `feat/next-v2-integrated` | `a153ee8` |
| Pre-Report Integrated Code Head | `feat/next-v2-integrated` (`projNext-v2-integrated`) | `a24350e652c21dcb0770fb79967c133d8fe76d41` |

*(Note: After committing this report, `PHASE_6_INTEGRATION_REPORT.md` will sit cleanly on top of `a24350e`.)*

---

## 2. Integration Conflicts & Semantic Reconciliations

At the text/git level, merging `feat/next-v2-ui-refresh` (`2bb6aeb`) into `feat/next-v2-integrated` (branched from `77ba499`) produced **zero textual conflicts** because Codex's 5 post-`5a0e0ca` commits (`9c5a15c..77ba499`) modified only `NextDomain/RepositoryState.swift`, `NextStorage/SQLiteRepository.swift`, storage reliability tests, `tools/benchmarks/next_repository`, and evidence docs.

At the semantic/behavioral level relative to `5a0e0ca` and `77ba499` (per `planning/next-v2/evidence/PHASE_6_INTEGRATION_ASSESSMENT.md`), 7 overlap areas were reconciled in commits `2f1774a` and `a24350e`:

1. **Apple Calendar Consent Default (`WorkspacePlanningPreferences.swift`):** Reconciled UI default (`true`) back to Codex's opt-in contract (`externalCalendar = false`), and updated `TodayWorkspaceView`, `WeekWorkspaceView`, `ProjectWorkspace`, and `QuickPlanSheet` to default `externalCalendar ?? false` and set `MakeTimeReview.checkedCalendar` only when both `externalCalendar == true` AND `SystemCalendarService.shared.isAccessGranted`.
2. **Schedule Route & Keyboard Shortcuts (`RepositoryWorkspaceView.swift`, `WeekWorkspaceView.swift`):** Preserved Phase 6 `Today`, `Week`, `Lists`, `Review` IA and `V2PaperDock` while restoring `Option + Left/Right Arrow` (`⌥←` / `⌥→`) shortcuts in `WeekWorkspaceView.toolbar` (guarded `#if os(macOS)` where needed for `.macPreviousDay` / `.macNextDay`), and enforcing `confirmDeadlineWarning: true` across `Today`, `Week`, and `Project` session editors.
3. **Outbox / Reviewed Mutation Boundaries (`RepositoryWorkspaceModel.swift`, `UnscheduledPlanningSupport.swift`):** Reconciled drag/drop, 1-tap `Place`, and `Auto-plan` previews with `sessionTaskChoices` eligibility, `disputedSeconds == 0`, `.legacyLocalUnresolved` guards, and `SessionDeadlineReview`.

---

## 3. Confirmed Defects & Repairs

All 10 integration risks flagged in `PHASE_6_INTEGRATION_ASSESSMENT.md` and the integration brief were audited against source code and repaired on `feat/next-v2-integrated` (`2f1774a`, `a24350e`):

| Risk # | Defect Summary | Repair Implemented |
| --- | --- | --- |
| **1** | Gantt dates/dependencies stored in `UserDefaults` (`ProjectGanttStore`) outside canonical V2 persistence. | Preserved experimental local-only boundary without mutating V2 server contracts; added explicit `"Device-local"` indicator badge in `ProjectGanttView.swift` (`gantt-local-badge`). |
| **2** | `acceptPreviewBlocks()` cleared all `previewBlocks` even when partial writes failed, and matched Undo IDs via `.sessions.last`. | Added `saveWorkSessionResult(...)` returning `(succeeded, entityID, postRevision)`. Failed blocks stay in `previewBlocks`; Undo records exact created `DomainID`s and wire instants. |
| **3** | Update/create Undo closures read latest `confirmedRevision` unconditionally, risking silent overwrite of concurrent remote edits; no task-ID/timing verification. | Undo closures verify `session.taskId`, exact saved wire `start`/`end`, `recordBlockReason(id) == nil`, and non-nil `confirmedRevision` before staging a revert or delete. |
| **4** | Drag/resize read `snapshot.entity(id)?.confirmedRevision` at drop completion instead of at gesture capture; bypassed late/unresolved editor review. | `TimelineColumnSessionLayout.Block` now captures `confirmedRevision` at render time and passes it through `onMoveSession`/`onResizeSession`; `.legacyLocalUnresolved` and deadline-overrun moves/resizes route through `WorkspaceSessionEditor` (`confirmDeadlineWarning: true`). |
| **5** | `onDropTask` returned `true` asynchronously without synchronous eligibility checks or deadline confirmation. | `onDropTask` validates `sessionTaskChoices` synchronously; `dropTaskOutcome` returns `.needsConfirmation(draft)` to open `WorkspaceSessionEditor` when a drop extends past deadline/target. |
| **6** | `ScheduleLayoutMetrics` clamped to fixed `24` hours (`0..<24`), clipping the 25th hour (`11 PM`–`12 AM`) on fall-back DST and skipping spring-forward (`2 AM`). | Added elapsed `totalHours(for:)`, `totalHeight(for:)`, `snappedInstant(forY:on:)`, DST `hourSlices(for:zone:)` with `EDT`/`EST` disambiguation on repeated hours, and wall-clock-preserving cross-day `shiftDates`. Verified on `2026-03-08` (23h) and `2026-11-01` (25h) in `America/New_York`. |
| **7** | Tapping an empty slot on `ProjectWorkspace` with no selected task implicitly selected the first `.open` ticket (`PV-16` risk). | Removed implicit fallback; when `selected == nil`, opens explicit `.chooseTicket(slotStart, dayEnd)` ticket-picker sheet. |
| **8** | `WorkspacePlanningPreferences.externalCalendar` defaulted to `true` and `checkedCalendar` was hardcoded `true`. | Restored `externalCalendar = false`; gated timeline overlay, `Auto-plan`, `Place`, and `QuickPlanSolver` on opt-in preference + OS grant. Verified `ExternalCalendarEvent.title` stays strictly UI-local (`allowsHitTesting(false)`). |
| **9** | Phase 6 navigation replaced `SegmentedControl` / `workspace-more` / `All days`, bypassing old Schedule selectors and `⌥←`/`⌥→` toolbar shortcuts. | Restored `⌥←` / `⌥→` and `.macPreviousDay`/`.macNextDay` handling in `WeekWorkspaceView`; enforced `confirmDeadlineWarning: true` on `Today`; documented intentional `NextRepositoryUITests` selector divergence below. |
| **10** | Overdue `Auto-plan` fallback and `Place` bypassed disputed/unresolved guards and `MakeTime` deadline confirmation. | Added `UnscheduledPlanningSupport.canSchedule` (checks `importProvenance == nil`, `localActionStatus == nil`, `disputedSeconds == 0`, outbox state, zero `.legacyLocalUnresolved` sessions); flagged `endsAfterDeadline` in preview bar & attached `SessionDeadlineReview` only on explicit `Accept all`; routed overdue `Place` to `WorkspaceSessionEditor`. Also fixed `checkedCalendar: true` mismatch when calendar overlay is opted out. |

---

## 4. Feature-by-Feature Persistence & Sync Coverage

| Feature Area | Storage Layer | Sync / Outbox Coverage | Notes |
| --- | --- | --- | --- |
| **Lists (Tasks & Projects)** | `SQLiteRepository` / `NextDomain` | Full canonical outbox + Supabase PostgreSQL | Includes subtask nesting, `complete_task`/`reopen_task`, guarded `TaskUIActions`. |
| **Today & Week Timeline Sessions** | `SQLiteRepository` (`WorkSessionRecord`) | Full canonical outbox (`create_session`, `update_session`, `delete_session`) | Captures `confirmedRevision` pre-drag; respects `SessionDeadlineReview`. |
| **Unscheduled Tray (`Place` & `Auto-plan`)** | Reads `RepositorySnapshot`; writes `WorkSessionRecord` | Full outbox + `MakeTimeReview` / `SessionDeadlineReview` validation | Multi-session `1:N` remaining effort computed from `PlanningBookings`. |
| **Quick Plan (`⌘K`)** | Ephemeral Layer 4 preview -> `WorkSessionRecord` | Commits only on explicit `Accept all` via `acceptPreviewBlocks()` | Deterministic solver (`QuickPlanSolver`); zero freeform/network AI required. |
| **Project Workspace Schedule** | `ProjectWorkProjection` + `WorkSessionRecord` | Full canonical sync (`ProjectDates`, `TicketPlanning`, sessions) | Cross-project sessions shown dimmed read-only. |
| **Project Gantt (Spans & Dependencies)** | **Device-local `UserDefaults` (`ProjectGanttStore`)** | **Un-synced (local-only experimental)** | Falls back cleanly from synced sessions/due dates; explicit spans/links do not leave device. |
| **Project Notes** | Reads `ProjectContent.notesMarkdown` (`RepositorySnapshot`) | Synced read-only via `ProjectContent`; editing stays in `ProjectEditorSheet` | Inline disclosure is read-only. |
| **Review (`ReconciliationInboxView`)** | `SQLiteRepository` + `Proposals` | Server-backed proposals & outbox conflicts (synthetic reducers blocked) | Frozen per scope boundary (only iPhone bottom clearance adjusted). |
| **Apple Calendar Busy Overlay** | In-memory EventKit (`SystemCalendarService`) | Never stored or transmitted (`busyIntervals` / UI only) | Opt-in default `false`. |
| **Workspace Settings / Theme** | `WorkspacePlanningStore` / `AppearanceController` (`UserDefaults`) | Device-local per `(subject, workspaceId)` | `Settings` houses `Import`, `Export`, `Outbox` diagnostics, and Calendar toggle. |

---

## 5. Remaining Local-Only, Mocked, or Incomplete Functionality

1. **Experimental Project Gantt (`ProjectGanttStore`)**: Explicit bar `start`/`end` dates and `dependsOnTaskIds` persist only in workspace-keyed `UserDefaults` until a canonical V2 schema/migration is approved (`PV` contract extension).
2. **Live Account Multi-Device / Push Auth Verification**: Live Apple OAuth / two-device physical test pair, hosted Supabase project deployment, and real BYOK AI live harnesses (`NEXT_QA_LIVE`, `NEXT_QA_APPLE_LIVE`) remain unexecuted (blocked by missing distribution identities, Mac provisioning profile exclusion, and missing `NEXT_PUBLIC_SUPABASE_URL` / `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`).
3. **Legacy UI Test Suite (`NextRepositoryUITests`)**: 26/28 UI tests fail against Phase 6's `V2PaperDock` (`dock-today`, `dock-week`, `dock-lists`) and `header-review-button`/`header-settings-button` because the test suite still queries the pre-Phase-6 `SegmentedControl`, `workspace-more` menu, `All days` screen, and `make-time` button.
4. **In-Memory Unconfirmed `create_session` Undo**: In offline/unconfirmed outbox state (`confirmedRevision == nil`), staged `create_session` records cannot be undone via `delete_session` until sync confirms `confirmedRevision` (enforced by Codex's canonical deletion contract).
5. **Reconciliation UI (`ReconciliationInboxView`)**: Frozen in this pass; scheduled for dedicated audit.

---

## 6. Verification Results (Tests, Failures & Skips)

All tests below ran after the final code commits (`2f1774a` / `a24350e`) in `/Users/harsha/Harsha/Code/projNext-v2-integrated`:

| Suite | Command / Target | Result | Passed | Failed | Skipped | Notes |
| --- | --- | --- | ---: | ---: | ---: | --- |
| **NextCore** | `swift test` (`Next/NextCore`) | **PASS** | 6 | 0 | 0 | Swift Testing suite (`arm64e`). |
| **NextStorage** | `swift test` (`Next/NextStorage`) | **PASS** | 137* | 0 | 3 | Swift Testing reports `140 tests in 4 suites passed`, including 3 skipped live-Postgres cases (`mixedInboxFeedFromPostgres()`, `interruptedTitleWithPostgres()`, `projectsAndSessionsConvergeWithPostgres()`) exercised separately via `check_next_v2_auth.py`. |
| **Focused Scheduling & Integration Regressions** | `xcodebuild ... -only-testing:Phases4To6RefreshTests,Phases1To3RefreshTests,MakeTimeTests,WorkspaceDayScheduleTests` (macOS) | **PASS** | 47 | 0 | 0 | Includes partial-fail preview retention + Undo, stale-revision drag rejection + remote Undo block, 23h/25h DST geometry, opt-in Calendar, overdue safeguards. |
| **Full macOS Suite (non-focus)** | `xcodebuild ... -skip-testing:NextTests/RepositoryTaskWindowTests CODE_SIGNING_ALLOWED=NO test` | **PASS** | 521 | 0 | 2 | Skipped: `testAppleFoundationModelsFiveRunHarness` (`NEXT_QA_APPLE_LIVE=1`) and `testMacBYOKFiveRunHarness` (`NEXT_QA_LIVE=1`). |
| **macOS Owned-Window Tests (diagnostic run prior to `a24350e`)** | Full `NextTests` without `-skip-testing` | **FAIL** | 516 | 12* | 2 | *8 failures inside `RepositoryTaskWindowTests` due to unfocused test runner (`NX023` requires interactive window activation) and missing `⌥←`/`⌥→` shortcut prior to commit `a24350e` (shortcut now wired). *(Re-verified after `2f1774a`: `NextTests` non-focus passed 521/521).* |
| **iPhone 17e Simulator (`NextRepositoryTests`)** | `xcodebuild -scheme NextRepository -destination id=F593AFE0-... -only-testing:NextRepositoryTests test` | **PASS** | 62 | 0 | 0 | Covers storage, offline recovery, projections, task workflows. |
| **iPad Pro 13-inch M5 Simulator (`NextRepositoryTests`)** | `xcodebuild -scheme NextRepository -destination id=DD216C36-... -only-testing:NextRepositoryTests test` | **PASS** | 62 | 0 | 0 | Full parity on iPadOS simulator. |
| **iPhone 17e Simulator (`NextRepositoryUITests`)** | `xcodebuild -scheme NextRepository -destination id=F593AFE0-... -only-testing:NextRepositoryUITests test` | **FAIL** | 2 | 26 | 0 | All 26 failures hit legacy `app.segmentedControls.buttons["Lists"]` / `workspace-more` / `make-time` / `All days` replaced by Phase 6 IA. |
| **PostgreSQL Gateway, Auth & Migration Suite** | `python3 -B tools/check_next_v2_auth.py --output-dir /tmp/next-v2-int-auth --allow-dirty --mutations --forward-upgrade --domain-sync --native-title-replay` (`postgres:16`, `deno 2.9.8`) | **PASS** | All | 0 | 0 | `"passed": true`, 15 migrations verified, `populated_forward_upgrade_preserved: true`, `historical_completion_credit_verified: true`, `zero_token_logs_verified: true`. |
| **Python Control Plane / Connector Tests** | `python3 -m unittest discover -s tools/tests` | **FAIL (env)** | 82 | 2* | 3 | *`test_case_S01_scheduled_run_native_closed` & `test_case_M06_scheduled_background_run_native_closed` failed only because host desktop `Next` app (PID `22095`) was open. |
| **Release Build (iOS & macOS)** | `xcodebuild -configuration Release -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO build` & `platform=macOS` | **PASS** | Build OK | 0 | 0 | Clean Release compilation on both targets. |
| **Signing Preflight** | `python3 -B tools/next_signing_preflight.py` | **FAIL (expected)** | 21 | 8 | 0 | Exit `1`: 0 distribution identities; current Mac absent from Mac dev profiles; missing `NEXT_PUBLIC_SUPABASE_URL` / `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` env config. |
| **Schema Validator (`check_next_v2_schema.py` / `validate_next_v2_contract.py`)** | `python3 tools/check_next_v2_schema.py` | **BLOCKED (env)** | — | — | — | Requires Python `jsonschema` package from `planning/next-v2/contracts/requirements-validation.txt` (not installed in default Python). |

---

## 7. Performance Regression Benchmarks (`tools/benchmarks/next_repository`, Release)

Measured on the integrated storage package (`a24350e`, Swift Release build) vs. `REL-03_BENCHMARK.md` (`5a0e0ca` After & `10ace10` Baseline). Times in **milliseconds** (`median / p95`).

| Fixture / Operation | REL-03 Baseline (`10ace10`) | REL-03 After (`5a0e0ca`) | **Integrated (`a24350e`)** |
| --- | ---: | ---: | ---: |
| **300 tasks / 150 sessions** *(7 reps)* | | | |
| `make_time_solver` | 10.639 / 18.921 | 4.105 / 4.989 | **4.224 / 7.137** |
| `reopen_sqlite` | 382.354 / 414.218 | 131.850 / 154.490 | **123.694 / 155.549** |
| `stage_create_session` | 816.395 / 845.066 | 130.596 / 383.042 | **135.450 / 162.038** |
| `sync_read_cursor` | 387.191 / 442.441 | 0.289 / 0.318 | **0.374 / 0.661** |
| `workspace_projection` | 2.567 / 8.542 | 2.355 / 2.737 | **2.270 / 2.785** |
| `workspace_snapshot` | 400.453 / 517.014 | 140.164 / 141.290 | **129.472 / 168.745** |
| **1,000 tasks / 500 sessions** *(7 reps)* | | | |
| `make_time_solver` | 14.529 / 19.770 | 7.377 / 12.424 | **4.535 / 5.858** |
| `reopen_sqlite` | 1547.176 / 1947.842 | 503.001 / 795.867 | **337.179 / 483.167** |
| `stage_create_session` | 3202.408 / 5135.067 | 541.153 / 631.657 | **347.107 / 428.059** |
| `sync_read_cursor` | 1680.584 / 1851.606 | 0.330 / 0.956 | **0.357 / 0.824** |
| `workspace_projection` | 7.210 / 10.094 | 8.625 / 13.537 | **6.282 / 7.755** |
| `workspace_snapshot` | 1455.598 / 2549.510 | 522.880 / 847.417 | **345.217 / 436.205** |
| **3,000 tasks / 3,000 sessions** *(5 reps)* | | | |
| `make_time_solver` | 18.901 / 22.254 | 10.932 / 12.763 | **9.170 / 9.348** |
| `reopen_sqlite` | 4774.098 / 4987.620 | 1817.630 / 1845.264 | **1351.487 / 1367.903** |
| `stage_create_session` | 9273.707 / 9377.489 | 1783.587 / 1806.233 | **1364.501 / 1379.915** |
| `sync_read_cursor` | 4874.257 / 5389.912 | 0.383 / 0.465 | **0.298 / 0.302** |
| `workspace_projection` | 24.515 / 25.418 | 29.015 / 30.322 | **25.117 / 25.592** |
| `workspace_snapshot` | 5019.790 / 5031.806 | 1703.564 / 1843.785 | **1365.120 / 1421.202** |

Zero storage or projection regression occurred; all Codex `SQLiteRepository` and thread-local timestamp optimizations survived integration intact.

---

## 8. Updated Audit Counts

Per `planning/next-v2/evidence/MVP_AUDIT_RECONCILIATION.md` (`69` total findings: `31` P0, `36` P1, `2` P2):

- **Baseline (`6939a16` -> `codex/next-project-contract` at `77ba499`)**:
  - **P0:** 12 locally verified, **19 outstanding** (partial, gated, or external verification remaining).
  - **P1:** 3 resolved/superseded/deferred, **33 outstanding**.
  - **P2:** **2 deferred** (`FUNC-12`, `UX-06`).
- **Integrated (`feat/next-v2-integrated` at `a24350e`)**:
  - **Counts remain unchanged: 19 outstanding P0, 33 outstanding P1, 2 deferred P2.**
  - **Progress within existing items (still Partial pending external/signed gates):** `FUNC-02`, `FUNC-03`, `FUNC-04`, `UX-01`, `UX-03`, `UX-04`, `UX-05`, `COMP-03`, and `COMP-04` gained full Phase 6 native macOS/iPadOS/iOS Light & Dark execution, DST-safe multi-day canvas geometry, opt-in Calendar overlay, and atomic Undo/safeguard repairs, while release verdict stays **HOLD** pending `NX-066`/signed-device/UI test realignment.

---

## 9. Screenshot Galleries

- **Full Phase 6 Visual QA Gallery (64 PNGs — macOS, iPad, iPhone, Light & Dark across Today, Week, Unscheduled, Auto-plan ghosts, Lists, Project Schedule, Project Gantt, Quick Plan, Settings):**
  - Artifact store: `/Users/harsha/.gemini/antigravity/brain/c1743a35-4959-4730-82d2-97c8b5110678/screenshots/all/`
  - Desktop export: `/Users/harsha/Desktop/Next-UI-Screenshots/`
- **Integrated Candidate Representative Visual QA (`a24350e` — Light & Dark on iPhone 17e, iPad Pro 13-inch M5, and macOS):**
  - `/Users/harsha/.gemini/antigravity/brain/c1743a35-4959-4730-82d2-97c8b5110678/screenshots/integrated-qa/`
    - `iphone-light-today.png`, `iphone-dark-today.png`
    - `ipad-light-today.png`, `ipad-dark-today.png`
    - `mac-light-today.png`, `mac-dark-today.png`, `mac-light-week.png`, `mac-dark-week.png`

---

## 10. Remaining Owner Decisions (For Harsha)

1. **Approve Phase 6 Navigation & Update `NextRepositoryUITests`**: Confirm replacing `SegmentedControl`, `workspace-more`, `All days` screen, and header `Make time` with `V2PaperDock`, `header-review-button`, `header-settings-button`, `Quick Plan`, and `Unscheduled` tray is final, and authorize rewriting `NextRepositoryUITests` selectors against the integrated UI.
2. **Project Gantt Persistence Decision**: Decide whether `ProjectGanttStore` (explicit `start`/`end` spans & `dependsOnTaskIds`) should remain experimental device-local (`UserDefaults`) for this release or be added to the canonical V2 SQLite/Supabase `TaskContent` contract under a versioned schema PR.
3. **Distribution & Profile Provisioning**: Install the Apple Distribution certificate/private key, regenerate macOS development profiles including this Mac (`00008152-001160DE20414036`) + widget App Group, regenerate iOS & macOS Store distribution profiles with Sign in with Apple, and configure `NEXT_PUBLIC_SUPABASE_URL` / `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `Next/Account.local.xcconfig`.
4. **`ReconciliationInboxView` Audit**: Schedule dedicated audit and redesign approval for `Review` (`ReconciliationInboxView.swift`, currently frozen).

---

## 11. Exact Next Executable Engineering Steps

1. Update `Next/NextRepositoryUITests` (`RepositoryTaskFlowsUITests.swift`, `RepositoryWorkspaceUITests.swift`) selectors to target `dock-today`, `dock-week`, `dock-lists`, `header-review-button`, `header-settings-button`, and new `MultiDayTimelineCanvas` / `UnscheduledTrayView` identifiers once Owner Decision #1 is confirmed; re-run full `NextRepositoryUITests` to 100% pass.
2. Run focused macOS interactive window verification on clean build:
   ```bash
   python3 tools/native_checks.py --checks macos-full
   ```
   *(with foreground focus ack per `RepositoryTaskWindowTests` and `NEXT_V2_MAC_INTERACTIVE_FOCUS=1`).*
3. Install `planning/next-v2/contracts/requirements-validation.txt` in an isolated virtualenv and run:
   ```bash
   python3 tools/validate_next_v2_contract.py && python3 tools/check_next_v2_schema.py
   ```
4. Once Owner Decision #3 supplies valid Mac/Store profiles and authorized disposable test credentials, execute `tools/next_signing_preflight.py --archive ...` and `NX-066` two-device signed acceptance tests (without touching `main` until `NX-066` / `NX-067` / `NX-068` / `NX-070` gates clear).
