# Antigravity audit reconciliation · 14 December 2026

Source: feature/launch-video checkout, planning/next-v2/LONG_TERM_GOALS.md, SHA-256 6ce934caa026d5dab31eb56044ef086bad386d8bd4d17324cbedc463d39d87b6. The file contains 69 unique numbered findings in section 5. This table includes all of them, including overlapping observations. The original checkout was read without modification.

Owner mvp-project-01a272c5. Review baseline 6939a16 on codex/next-mvp-sync, follow-up code on codex/next-project-contract. Original severities retained. Each row states evidence or the next closure check. Open findings are source observations unless runtime evidence is specified. Local verification does not certify hosted or device behavior. The PRD in #117 takes precedence over recommendations to redesign, delete V1 or add other login methods.

| ID | Priority | Original finding | Assessment | Evidence and remaining check |
| --- | --- | --- | --- | --- |
| FUNC-01 | P0 | Structural edits & non-empty deletes fail in signed-in production | Gated | RepositoryWorkspaceModel.confirmAction permits only narrow deletes. Verify structural dispatch under NX-067. |
| FUNC-02 | P0 | Interactive Schedule / Calendar Grid is missing in V2 | Open | RepositoryWorkspaceView.agendaRows offers direct editing. The global interactive calendar remains missing. |
| FUNC-03 | P0 | Project View (Linear List + Timeline) does not exist | Partial | Project navigation and both views tracked in the Project View checks below. |
| FUNC-04 | P0 | Settings unreachable on iOS & missing Availability / Account / Connections on both platforms | Open | V2 lacks full mobile settings and account controls. Exercise both native roots. |
| FUNC-05 | P0 | Assistant Connection Summaries hardcoded empty in production | Open | RepositoryWorkspaceModel.connectionSummaries hides account summaries. Require live scoped results. |
| FUNC-06 | P0 | Widget deep links & App Intent notifications are completely unwired in V2 | Open | NextApp has no V2 URL dispatcher. Verify widget and intent routes after account switching. |
| FUNC-07 | P1 | Recurring tasks cannot be created, edited, or completed in V2 | Gated | RepositoryWorkspaceModel.toggle guards recurring tasks. NX-068 must verify one successor. |
| FUNC-08 | P1 | System Calendar (`SystemCalendarService.swift`), Local Notifications (`LocalNotificationService.swift`), Live Activities (`CurrentTaskLiveActivityController.swift`), and Handoff (`HandoffController.swift`) are V1-only dead code | Open | MakeTimeViews uses Next bookings only. Verify EventKit, notifications and continuity independently. |
| FUNC-09 | P1 | macOS Menu Bar (`RepositoryMenuBar` in `RepositoryMacCommands.swift:36-75`) is minimal Inbox-only & lacks sync/session visibility | Partial | RepositoryMenuBar supports Inbox capture. Agenda and broader menu actions are missing. |
| FUNC-10 | P1 | Shortcuts / App Intents reject project & recurring tasks and batch updates | Partial | RepositoryProvider.requireInboxTask limits completion. Preserve scope guards until project intent tests pass. |
| FUNC-11 | P1 | `RepositoryTodoWorkspace` lacks Search, Filtering, and Undo | Partial | The legacy Lists surface lacks full search, filters and undo. Test filtered reorder separately. |
| FUNC-12 | P2 | `~23,779` lines of orphaned V1 code & `fatalError` remain compiled into `Next` | Deferred | V1 files remain by design. Verify target reachability before removing any code. |
| DATA-01 | P0 | Upgraded SQLite v8 databases skip Project/WorkSession snapshot backfill | Verified locally | a37544c refreshes coverage on cursor mismatch. The expandedCoverage regression preserves pending bytes. |
| DATA-02 | P0 | `validateReferences()` bricks sync & conflict discard on orphaned references and paginated deletes | Partial | a37544c and f90255e handle split deletion and stale membership. Test nested orphan drafts and reduced coverage separately. |
| DATA-03 | P0 | `TaskUIAction` local structural groups cannot sync and lock entities indefinitely | Gated | TaskUIActions holds guards. Confirm atomic submission and cancellation under NX-067. |
| DATA-04 | P0 | `decideProposal` & `resolveDeadlineConflict` fabricate local confirmed revisions without server sync | Qualified | Signed-in decide and deadline approval queue real decisions. Local synthetic reducers still manufacture results. Keep them outside account paths. |
| DATA-05 | P0 | `SyncEngine.drainOutbox()` omits Project->Task, Parent->Child, and Recurring dependencies | Partial | 5c312d0 orders projects, tickets and sessions. 2f3a99c also holds pending parents. New child capture requires a confirmed parent. Recurrence remains gated. |
| DATA-06 | P0 | Unresolvable `conflict` & `permissionRequired` outbox rows wedge entities forever | Verified locally | f43c183 handles explicit permission retry and discard. Test restored access on a signed pair. |
| DATA-07 | P0 | `GET /v2/changes` misses PITR high-water mark & pruned-floor checks | Verified locally | 2f3a99c returns 410 for both reproduced out-of-range cursors and permits an up-to-date empty feed. |
| DATA-08 | P0 | `submitProposal` duplicate-plan `503` & empty-scope `403` retry failure | Verified locally | Route returned 400 before reaching the reported SQL path. 18b877b verifies source-free replay and rejects a second submission with 409. |
| DATA-09 | P0 | Non-Inbox MCP writes (`mcp_tools.ts`) corrupt `change_events` and emit broken proposals | Partial | caa43a8 routes project writes through TaskMutationEngine. Canonical events and sealed deletion pass locally. Recheck old receipt handling. |
| DATA-10 | P1 | `cache()` & `resetToSnapshot()` never clear `importProvenance` or `draft` on imported records | Open | RepositoryState.cache retains import provenance. Require accepted upload reconciliation before clearing any import overlay. |
| DATA-11 | P1 | Offline `updateSession`, `deleteSession`, `completeRecurringTask` fail on unconfirmed entities | Open | Unconfirmed work session edits remain guarded. Test pre-send replacement without changing sent bytes. |
| DATA-12 | P1 | Task mutations edge bugs in `task_mutations.ts` & `Projections.swift` | Partial | Nonempty deletion is gated. Test staged deletion, legacy session conversion, pending projections and missing acknowledgments. |
| DATA-13 | P1 | Proposal sync durability & crash gaps | Partial | SyncEngine queues decisions, but interruption and refusal after a server commit need targeted evidence. |
| DATA-14 | P1 | Cross-device concurrent double-booking in Make Time | Partial | f0fe0a8 flags remote overlap and blocks conflicting editor saves transactionally. Check simultaneous physical bookings. |
| DATA-15 | P1 | Recurrence & DST edge cases | Gated | PlanningDay handles gaps. Test both DST boundaries with recurrence in NX-068. |
| REL-01 | P0 | `SyncEngine.drainOutbox()` wedges indefinitely on any non-409/403 push error | Partial | 2f3a99c quarantines permanent 400 and 422 rejections and drains unrelated writes. Bound transient retries and stalled runs. |
| REL-02 | P1 | Token refresh failure & `401` never trigger re-authentication | Open | AppRepositoryWorkspaceSession refreshes expiring credentials. Require a forced 401 recovery test with pending data. |
| REL-03 | P1 | O(N) full-database JSON decode/validate/diff on every repository operation | Open | SQLiteRepository loads a full state. Profile large stores and incremental saves. |
| REL-04 | P1 | Swift `try!` and force-unwraps in production runtime paths | Open | Audit force unwraps on malformed records and failure paths. No crash reproduced in the selected suites. |
| REL-05 | P1 | `Instant.date` formatter allocation & `Equatable` vs `<` inconsistency | Open | Instant parses on access and compares raw spellings for equality. Benchmark before changing identity semantics. |
| REL-06 | P1 | Sign-out does not warn about unsynced local outbox writes & `AccountStorageManager` uses uncoordinated `FileManager` | Partial | Account partitions persist drafts after sign-out. Add pending-write warning and verify multiple windows. |
| REL-07 | P1 | Flaky Mac window focus tests under parallel execution & unimplemented sync run timeout | Partial | Serial Mac tests pass. Repeat parallel focus and timeout cases before closure. |
| SEC-01 | P0 | `submitProposal` allows cross-connection / cross-project plan hijacking | Verified locally | The previous endpoint rejected missing scope selectors before reaching the engine. 18b877b checks actor, connection, grants and staged scopes under lock. |
| SEC-02 | P0 | Non-Inbox `mcp_tools.ts` bypasses `field_states.protected` & `project_change` review | Partial | caa43a8 uses shared field protection and project review. Test project-specific owner decisions and source replay. |
| SEC-03 | P0 | Zero rate limiting, snapshot lease caps, or sync run ceilings implemented | Open | Check real account rate, lease and run ceilings under load before public registration. |
| SEC-04 | P1 | Fail-open fallback in `SupabaseOAuthProvider.allowsMcpConnection` | Open | oauth_provider.ts provider fallback requires an explicit registered-connection test. |
| SEC-05 | P1 | `handleGetMe` returns `connectionId` as `clientId` & `PUT /v2/connections/:id/schedule` skips workspace lock | Open | Verify client identity and schedule mutation locking in endpoints.ts. |
| SEC-06 | P1 | Next Connect web portal (`docs/connect/`) exposes reviewer login & lacks frame protection | Partial | Connect reviewer UI begins hidden. Check framing headers, reviewer access and consent retries. |
| SEC-07 | P1 | Legacy `KeychainService` / BYOK code & unreferenced `apple_auth.ts` | Unverified | Distinguish compiled KeychainService from active paths. Inspect release target and dependency graph. |
| PRIV-01 | P0 | No In-App or API Account Deletion + `ON DELETE RESTRICT` DB Lock-In | Open | No verified in-app deletion, suspension, token revocation, recovery or timed purge. Use a disposable account and simulated clock. |
| PRIV-02 | P0 | Missing `PrivacyInfo.xcprivacy` on `origin/main` & `codex/next-make-time` | Open | Same manifest issue as DIST-01. Verify collected data and API declarations against built bundles. |
| PRIV-03 | P1 | Contradictory Privacy & Marketing Claims Across `docs/` | Open | Reconcile V1 marketing and privacy statements against the actual shipped configuration. |
| PRIV-04 | P1 | No Self-Service Data Export (`/v2/export`) & Residual Local SQLite on Sign-Out | Open | Account-scoped CSV and JSON exports need empty and populated tests. Retaining pending data on sign-out is intentional under AD-02. |
| UX-01 | P0 | Main window ignores `AppearanceController` & `LocationTheme` | Open | NextApp applies theme settings only to Settings. Verify main-window and widget behavior. |
| UX-02 | P1 | Split Visual Identity (Warm Paper vs Raw System Lists) | Deferred redesign | PRD preserves current UI. Limit changes to functionality, accessibility and consistency defects. |
| UX-03 | P1 | Developer Internals Exposed in Primary Navigation & Reconciliation UI | Partial | f43c183 suppresses raw gateway messages. Ordinary Outbox still exposes technical request fields. |
| UX-04 | P1 | Navigation & Window Ergonomics | Open | Verify navigation state, keyboard focus and window restoration on compact and desktop sizes. |
| UX-05 | P1 | `MakeTimeSheet` hardcodes `9–12` / `1–5` Presets & `SettingsSheet` contains Beta/Dead Controls | Open | MakeTimeViews still uses presets. Persist hours and remove inapplicable settings controls. |
| UX-06 | P2 | Legacy V1 `ScheduleView` / `MacScheduleView` / `TodoView` have `DateFormatter()` in methods & root `GeometryReader`s | Deferred | Legacy V1 formatter allocation is outside the active workspace. Profile before changing. |
| ONB-01 | P0 | Fresh install greets new users with a red Error Triangle (`"Workspace unavailable"`) | Verified locally | af937b4 presents ordinary signed-out Apple entry. Simulator tests passed on both sizes. |
| ONB-02 | P0 | Zero V2 Onboarding, Walkthrough, or Empty-State Guidance | Open | Skippable first-run workflow and notification choices remain incomplete. |
| ONB-03 | P1 | No Non-Apple / Email Sign-In in Native App (vs Web Portal) | Superseded | AD-01 requires Sign in with Apple. Email sign-in is outside this release contract. |
| INFRA-01 | P0 | Retention purge automation unimplemented & `RUNBOOK.md` SQL invalid | Open | Validate retention SQL and automation on disposable data. Do not run purge against hosted systems. |
| INFRA-02 | P0 | No automated PITR / downloadable backups in hosted pilot | External | Local exact restore passed. Hosted backup availability and recovery objectives remain unverified. |
| INFRA-03 | P1 | Supabase migration/config deployment traps (`supabase/` vs `hosted/migrations`) | Unverified | Local full and forward migration paths work. Compare hosted bundle variants before deployment. |
| INFRA-04 | P1 | Missing startup env check, N+1 / unbounded queries, and no background scheduler/monitoring | Open | Validate startup configuration, query bounds, scheduler and monitoring without personal data. |
| INFRA-05 | P1 | Controlled-domain proxy (`NX-077`) & Connect policies (`NX-083`) verification state | External | Domain verification and published policy review require owner and deployment evidence. |
| DIST-01 | P0 | Missing `PrivacyInfo.xcprivacy` in `Next` and `nextWidget` targets | Open | Verify privacy manifests in app and widget archives. Duplicate of PRIV-02. |
| DIST-02 | P0 | macOS App Group entitlement lacks `$(TeamIdentifierPrefix)` & retains stale V1 entitlements | External | Confirm signed App Group entitlements across both targets. Preserve existing identifiers until upgrade is proved. |
| DIST-03 | P0 | Blank `Account.xcconfig` Supabase variables without Release guard | Open | Check release fail-closed behavior for missing Account.xcconfig values. Never record secrets. |
| DIST-04 | P0 | Missing Distribution Certificates, `ITSAppUsesNonExemptEncryption`, and `nextWidget` App Icons | External | Verify distribution identity, encryption declaration, widget assets and signed upgrade. |
| DIST-05 | P1 | Empty `xcrun simctl list runtimes` & self-hosted macOS CI runner dependency | Partial | Xcode iOS 27.2 runtimes now installed. Simulator tests pass. Self-hosted runner remains separate. |
| DIST-06 | P1 | App Store Connect assets & website (`AppStoreAssets/`, `docs/index.html`) reflect V1 | Open | Compare listing, screenshots and website to the signed build before submission. |
| COMP-01 | P0 | Accidental `visionOS` target enabled without support | Open | project.pbxproj still selects xros and family 7. Limit targets to supported devices. |
| COMP-02 | P1 | Minimum OS targets (`iOS 18.0`, `macOS 15.0`) vs Xcode `recommended` / user base | Unverified | iOS 18 and macOS 15 are configured floors. Test two required generations on the actual candidate. |
| COMP-03 | P1 | Appearance modes (Light/Dark) broken via `AppearanceController` & inconsistent contrast | Partial | Dynamic colors exist. Repeat light and dark override and contrast checks on device. |
| COMP-04 | P1 | Device size adaptation (iPhone SE/Pro Max, iPad split-view, Mac desktop) | Partial | Compact phone and 11-inch iPad simulator flows pass. Split view and accessibility sizes remain open. |
