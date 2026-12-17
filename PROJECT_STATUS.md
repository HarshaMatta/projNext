# Next V2 — Project Status & Handoff Guide

**Repository:** <https://github.com/HarshaMatta/projNext>  
**Authoritative Development Branch:** [`develop`](https://github.com/HarshaMatta/projNext/tree/develop)  
**Verified Stabilization Checkpoint Tag:** [`v2-integrated-baseline-2026-12-17`](https://github.com/HarshaMatta/projNext/releases/tag/v2-integrated-baseline-2026-12-17) (`a7a12cd14ee35f8bc92cf3991ce01a91a606b5fb`)  
**Release Status:** **HOLD** *(not cleared for TestFlight or production)*

---

## 1. What Is Next?

Next is a native macOS, iPhone, and adaptive iPad **structured task and time-blocking workspace** built on a warm Paper design system and synchronized with **Supabase PostgreSQL** (system of record), client-side **SQLite / GRDB** (`NextStorage`), and a durable mutation outbox, plus scoped OAuth/MCP integrations for personal AI assistants. Markdown files remain an optional one-time V1 migration source and export format, not the runtime store.

See [`planning/next-v2/MVP_RELEASE_PRD.md`](planning/next-v2/MVP_RELEASE_PRD.md), [`planning/next-v2/DECISIONS.md`](planning/next-v2/DECISIONS.md), [`PHASE_6_INTEGRATION_REPORT.md`](PHASE_6_INTEGRATION_REPORT.md), and [`INTEGRATED_STABILIZATION_REPORT.md`](INTEGRATED_STABILIZATION_REPORT.md).

---

## 2. Authoritative Branch & Local Checkout

- **Branches:**
  - `main`: preserved V1 / pre-integration baseline (`d119cf6570a3fba2e1916eab41904962f932fd84`, do not merge until release gates pass).
  - `develop`: **authoritative integrated V2 development branch** (created from `v2-integrated-baseline-2026-12-17` with [`planning/next-v2/MVP_RELEASE_PRD.md`](planning/next-v2/MVP_RELEASE_PRD.md) incorporated from PR #117 and this status guide).
  - `feat/next-v2-integrated`: pushed historical integration & stabilization branch (`a7a12cd14ee35f8bc92cf3991ce01a91a606b5fb`).
  - Future engineering work should branch from `develop`.
- **Checkout to Open:**
  - Directory: `/Users/harsha/Harsha/Code/projNext-v2-integrated`
  - Xcode Project: `/Users/harsha/Harsha/Code/projNext-v2-integrated/Next/Next.xcodeproj`

---

## 3. How to Build and Run

- **Xcode (macOS & iPhone/iPad Simulators):**
  - Open `/Users/harsha/Harsha/Code/projNext-v2-integrated/Next/Next.xcodeproj`.
  - Use scheme **`Next`** for the full desktop/iOS application (`macOS` or iOS Simulator), or **`NextRepository`** for V2 repository & UI test runs.
  - Note: Do **not** pass `CODE_SIGNING_ALLOWED=NO` when running `NextRepositoryUITests` on Simulator (it strips Keychain entitlements needed by `testNormalLaunchRequiresAccountOnDisposableSimulator`). Unsigned generic Release builds use `CODE_SIGNING_ALLOWED=NO`.
  - For live Supabase Sign in with Apple on signed builds/devices, populate `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `Next/Account.local.xcconfig` (never commit secrets).
- **Swift Packages & Benchmarks:**
  ```sh
  swift test --package-path Next/NextCore
  swift test --package-path Next/NextStorage
  swift build -c release --package-path tools/benchmarks/next_repository
  ```
- **Contract, Schema, Auth & Preflight Checks:**
  ```sh
  python3 -m venv /tmp/next-v2-validation-venv
  /tmp/next-v2-validation-venv/bin/pip install -r planning/next-v2/contracts/requirements-validation.txt
  /tmp/next-v2-validation-venv/bin/python tools/validate_next_v2_contract.py
  /tmp/next-v2-validation-venv/bin/python tools/check_next_v2_schema.py
  python3 -B tools/check_next_v2_auth.py --mutations --forward-upgrade --domain-sync --native-title-replay
  python3 -B tools/next_signing_preflight.py
  ```

---

## 4. What Has Been Implemented & Verified

### Implemented in Integrated V2 (`develop`)
- **Paper Phase 6 Presentation & Navigation:** `V2PaperDock` (`Today`, `Week`, `Lists`), `Quick Plan` (`⌘K`), `Review` (`ReconciliationInboxView`, currently frozen), `Settings` (`Workspace & Diagnostics`, Sync Diagnostics, Legacy Import, Export), iPad/macOS split-shell `NavigationSplitView` + `NavigationStack` project routing, macOS `⌘⇧N` Quick Capture and `⌥←`/`⌥→` Week shortcuts.
- **Scheduling & Timeline:** Multi-day `MultiDayTimelineCanvas` with overlap lanes, 23h/25h DST elapsed-time geometry, midnight clipping, Session Inspector + `Edit details…` preview path, explicit deadline confirmation (`confirmDeadlineWarning: true`), `AllDaysAgendaView` (via Week overflow menu and Settings) with explicit confirmation for `.legacyLocalUnresolved` sessions, and opt-in EventKit calendar busy overlay.
- **Project Workspace & Gantt:** Linear ticket list, 3-Day/Week Schedule with explicit ticket-picker guard on empty slot tap, `ProjectDatesEditor` (`gantt-project-dates`) for canonical project dates, and per-account/workspace namespaced `ProjectGanttStore`.
- **Canonical Sync & Backend:** Supabase 15 migrations, transactional mutations, incremental sync, OAuth consent/revocation gateway, and SQLite v8 outbox/backfill.

### Latest Verified Results (`5ca9647` / `a7a12cd`, Release Benchmark + Clean-Tree Checks)

| Check | Result | Notes |
| --- | --- | --- |
| `NextCore` (`swift test`) | **6 / 6 PASS** | — |
| `NextStorage` (`swift test`) | **137 PASS, 3 SKIP** | 140 reported; 3 live-Postgres cases covered by `check_next_v2_auth.py`. |
| macOS `NextTests` (serial) | **525 PASS, 4 FAIL, 2 SKIP** | **528/528** non-window tests pass; `2` opt-in live AI harnesses skipped (`NEXT_QA_LIVE`, `NEXT_QA_APPLE_LIVE`); `RepositoryTaskWindowTests` hit desktop WindowServer activation timeouts (`7/7` passed earlier in focused foreground run). |
| iPhone 17e `NextRepositoryTests` | **62 / 62 PASS** | — |
| iPad Pro 13-inch M5 `NextRepositoryTests` | **62 / 62 PASS** | — |
| iPhone 17e `NextRepositoryUITests` | **26 / 28 PASS, 2 FAIL** | `RepositoryWorkspaceUITests` **6/6**; `RepositoryTaskFlowsUITests` **20/22** (2 iOS timeline drag failures, [#120](https://github.com/HarshaMatta/projNext/issues/120)). |
| iPad Pro M5 applicable UI subset | **8 / 10 PASS** (+1 focused fix pass) | Split-shell `testProjectView...` passed after `NavigationStack` fix; `1` `Outbox` scroll lookup failure ([#121](https://github.com/HarshaMatta/projNext/issues/121)). |
| Release builds (macOS & iOS, unsigned) | **PASS** | `CODE_SIGNING_ALLOWED=NO`. |
| Release benchmark (`300/150` & `1000/500`) | **PASS** | Deterministic parity digests `b4f49fe5...` & `e243defc...`. |
| Contract / Schema / Auth checks (clean tree) | **PASS** | 15 migrations, 22 schemas, 228 properties, `restore_exact: true`, `zero_token_logs_verified: true`. |
| Python `tools/tests` | **95 / 97 PASS, 2 FAIL (env)** | 0 skipped (all 8 Docker PostgreSQL tests pass); `S01`/`M06` native closed checks fail while desktop `Next` (PID `22095`) is running (isolated fixtures pass). |
| Signing preflight | **21 PASS, 8 FAIL (expected)** | Missing distribution certs, Mac dev profiles, and Supabase public config. |

### Audit Ledger Counts ([`MVP_AUDIT_RECONCILIATION.md`](planning/next-v2/evidence/MVP_AUDIT_RECONCILIATION.md))
69 total audit IDs preserved with original severities: **19 non-closed P0** (12 `Partial`, 3 `External`, 2 `Gated`, 2 `Open` + 12 `Verified locally` = 31 P0), **33 open/partial/unverified P1** (19 `Partial`, 8 `Open`, 3 `Unverified`, 2 `Gated`, 1 `External` + 1 `Fixed locally`, 1 `Superseded`, 1 `Deferred redesign` = 36 P1), and **2 deferred P2**.

---

## 5. Device-Local vs. Synchronized Persistence

| Data | Scope | Mechanism |
| --- | --- | --- |
| Projects (`title`, `palette`, `notesMarkdown`, `ProjectDates` start/target) | **Synchronized** | `SQLiteRepository` outbox -> Supabase (`#124` note: edit via `ProjectDatesEditor`). |
| Tasks (`title`, `due`, `estimateSeconds`, `tags`, `links`, `TicketPlanning`, `priority`, completion) | **Synchronized** | `SQLiteRepository` outbox -> Supabase. |
| Work sessions (`startAt`, `endAt`, `timeZoneId`, `.legacyLocalUnresolved` confirmed review) | **Synchronized** | `SQLiteRepository` outbox -> Supabase. |
| Workspace layout selection, Gantt `zoom`/`anchorStart`, Calendar opt-in, Theme | **Device-local presentation** | `UserDefaults` / `@AppStorage` (`(subject, workspaceId)` scoped). |
| Gantt task bar `start`/`end` & `dependsOnTaskIds` | **Device-local planning (experimental)** | `ProjectGanttStore` (`UserDefaults` `"next.v2.gantt.<subject>.<workspaceId>"`, `gantt-local-badge`). Deferred from server schema ([#124](https://github.com/HarshaMatta/projNext/issues/124)). |
| External EventKit calendar titles / busy slots | **In-memory only** | Never stored or transmitted (`TP-03`). |

---

## 6. Incomplete, Broken, & Decisions Already Made

### Known Broken / Failing Checks
- **iPhone timeline direct vertical drag ([#120](https://github.com/HarshaMatta/projNext/issues/120)):** 15pt vertical drags inside `MultiDayTimelineCanvas` `ScrollView(.vertical)` open Session Inspector via `onTapGesture`.
- **iPad split-shell Outbox scroll lookup ([#121](https://github.com/HarshaMatta/projNext/issues/121)):** `testTaskScheduleAccessibilityAndAddInboxAndProject` fails scrolling to `projectRequest` in `OutboxDiagnosticsView`.
- **macOS `RepositoryTaskWindowTests` WindowServer sensitivity ([#122](https://github.com/HarshaMatta/projNext/issues/122)):** Requires exclusive foreground activation.
- **Native closed-app S01/M06 ([#123](https://github.com/HarshaMatta/projNext/issues/123)):** Requires desktop `Next` closed during check.

### Incomplete Scope (Tracked on Open Issues)
- Atomic structural actions (`NX-067` / [#97](https://github.com/HarshaMatta/projNext/issues/97)), atomic recurrence & reconnect planner (`NX-068` / [#98](https://github.com/HarshaMatta/projNext/issues/98)), frozen `ReconciliationInboxView` audit & P1/P2 UI cleanup ([#125](https://github.com/HarshaMatta/projNext/issues/125)), two-device signed acceptance (`NX-063`–`NX-066`, `NX-069`, [#126](https://github.com/HarshaMatta/projNext/issues/126)), hosted deletion/retention/backup/security hardening (`NX-070`, `NX-074`, `NX-052`, [#127](https://github.com/HarshaMatta/projNext/issues/127)), and Apple signing/TestFlight (`NX-053`, [#128](https://github.com/HarshaMatta/projNext/issues/128)).

### Decisions Already Made
- **Cloud-first Sign in with Apple (`AD-01`, `AD-02`):** No guest workspace; V1 Markdown is import/export only.
- **Keep Phase 6 visual design + `ReconciliationInboxView` frozen** pending explicit audit.
- **All Days & unresolved sessions:** Restored via Week overflow menu & Settings (`Workspace & Diagnostics`) with explicit confirmation before converting `.legacyLocalUnresolved` times.
- **Timeline edits:** Direct drag/resize with Undo for non-deadline moves; explicit confirmation via `WorkspaceSessionEditor` for deadline overruns and ambiguous times; Session Inspector `Edit details…` preserved.
- **Gantt MVP rule:** Do **not** map Gantt task spans onto `TaskContent.due`; expose `ProjectDatesEditor` for canonical project dates; isolate local `ProjectGanttStore` per `(subject, workspaceId)`.
- **No broad autonomous sprints** before owner product evaluation.

---

## 7. What Requires Harsha & Release Blockers

1. **Provisioning, Signing & Config ([#128](https://github.com/HarshaMatta/projNext/issues/128)):** Install Apple Distribution cert/private key; register this Mac + widget App Group in dev profiles; issue App Store profiles with Sign in with Apple; configure `NEXT_PUBLIC_SUPABASE_URL` & `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `Next/Account.local.xcconfig`.
2. **Product & UX Decisions:** Evaluate integrated UI screenshots; decide iOS timeline drag ergonomics ([#120](https://github.com/HarshaMatta/projNext/issues/120)); decide canonical Gantt task-span schema vs device-local MVP ([#124](https://github.com/HarshaMatta/projNext/issues/124)); unfreeze/audit `ReconciliationInboxView` ([#125](https://github.com/HarshaMatta/projNext/issues/125)).
3. **Signed-Device & Hosted Gates:** Run two-device `NX-066` acceptance ([#96](https://github.com/HarshaMatta/projNext/issues/96), [#126](https://github.com/HarshaMatta/projNext/issues/126)), quit desktop `Next` for `S01`/`M06` ([#123](https://github.com/HarshaMatta/projNext/issues/123)), and close deletion/retention/backup/security checks ([#127](https://github.com/HarshaMatta/projNext/issues/127)).

---

## 8. Milestones & Issue Map

| Milestone | Scope | Linked Open Issues |
| --- | --- | --- |
| **1. [Integrated V2 Baseline](https://github.com/HarshaMatta/projNext/milestone/1)** | Remaining UI/window test defects on consolidated `develop` | [#105](https://github.com/HarshaMatta/projNext/issues/105), [#120](https://github.com/HarshaMatta/projNext/issues/120), [#121](https://github.com/HarshaMatta/projNext/issues/121), [#122](https://github.com/HarshaMatta/projNext/issues/122) |
| **2. [Functional Completeness](https://github.com/HarshaMatta/projNext/milestone/2)** | `NX-067`, `NX-068`, Gantt schema decision, `ReconciliationInboxView` & P1/P2 UI | [#97](https://github.com/HarshaMatta/projNext/issues/97), [#98](https://github.com/HarshaMatta/projNext/issues/98), [#124](https://github.com/HarshaMatta/projNext/issues/124), [#125](https://github.com/HarshaMatta/projNext/issues/125) |
| **3. [Device and Sync Verification](https://github.com/HarshaMatta/projNext/milestone/3)** | Signed two-device sync (`NX-063`–`NX-066`, `NX-069`), closed-app S01/M06, Calendar/Widgets | [#93](https://github.com/HarshaMatta/projNext/issues/93), [#94](https://github.com/HarshaMatta/projNext/issues/94), [#95](https://github.com/HarshaMatta/projNext/issues/95), [#96](https://github.com/HarshaMatta/projNext/issues/96), [#99](https://github.com/HarshaMatta/projNext/issues/99), [#123](https://github.com/HarshaMatta/projNext/issues/123), [#126](https://github.com/HarshaMatta/projNext/issues/126) |
| **4. [Production Readiness](https://github.com/HarshaMatta/projNext/milestone/4)** | Recovery/perf (`NX-070`, `NX-074`), pilot (`NX-052`), deletion/retention/security/OAuth/submissions | [#50](https://github.com/HarshaMatta/projNext/issues/50), [#100](https://github.com/HarshaMatta/projNext/issues/100), [#104](https://github.com/HarshaMatta/projNext/issues/104), [#127](https://github.com/HarshaMatta/projNext/issues/127) |
| **5. [TestFlight](https://github.com/HarshaMatta/projNext/milestone/5)** | Signing, provisioning, Supabase public archive config, App Store assets, release (`NX-053`) | [#51](https://github.com/HarshaMatta/projNext/issues/51), [#128](https://github.com/HarshaMatta/projNext/issues/128) |
