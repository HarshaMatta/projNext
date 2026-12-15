# Next overnight report · 14 December 2026

## Executive summary

**Hold release.** [PR #117](https://github.com/HarshaMatta/projNext/pull/117) and the complete [MVP specification](https://github.com/HarshaMatta/projNext/blob/6726d58d0d929a83e1702c7575cc81ec7581f980/planning/next-v2/MVP_RELEASE_PRD.md) govern this run. The first SQLite regression exposed two separate failures. The repository blocked a ticket in a queued project. After allowing capture in isolation, rejection still sent the ticket and session. Both conflict and permission cases now pass locally, including relaunch, an unrelated errand and byte-identical retry.

**Outcome.** The First Codex Work Order is implemented in [draft #118](https://github.com/HarshaMatta/projNext/pull/118). Local and simulator evidence supports the offline repairs. There is no signed release candidate. The versioned Project View contract and the first Linear and Timeline implementations are in review. The signed device and hosted tests remain open. The separate UI checkout was preserved. Harsha approved immediate deletion and a separate 30-day recovery option. The backend lifecycle, verified recovery, purge and completion notice are still open. [Apple account guidance](https://developer.apple.com/design/human-interface-guidelines/managing-accounts).

## TestFlight review · 15 December

- Reviewed #118 and #119 together at f47dc83 against #117. Reproduced queued child reference failure after both snapshot omission and parent tombstone, terminal 404 blocking sync and a refresh error hidden by numeric status. Independent review caught the route mismatch case during repair.
- 8c95a809e4ab18d6d60d1cb22fe6625f94719185 keeps original bytes for review after parent loss, distinguishes missing resources from unavailable endpoints, and includes pending owner decisions in the sign-out warning. During repair 504 Mac tests and 62 iPhone simulator repository cases passed. Final focused Mac run passed six tests. Storage reported 130 tests with two transport skips.
- [Linear](planning/next-v2/evidence/NX-066-Linear.png) and [Timeline](planning/next-v2/evidence/NX-066-Timeline.png) are unedited iPhone 17e simulator captures from both passing Project View UI tests at f47dc83. The Timeline block is historical. Future coverage is zero.
- Development-signed iOS compilation passed. The paired physical phone was offline. Local Mac provisioning profiles for both targets excluded the current Mac. Refresh those profiles and reconnect the phone before running the signed two-device script below. No TestFlight upload or distribution archive.
- AD-05 requires a catalog addition and shared backend authorization and operations reservations held by NX-077. Recorded the request on NX-066. NX-067 and NX-068 still require independent acceptance in order.

## Follow-up on codex/next-project-contract

- [x] Reconciled all 69 source IDs, including the requested findings, against the implementation. See [the detailed ledger](planning/next-v2/evidence/MVP_AUDIT_RECONCILIATION.md).
- [x] 323b029 added the database reproductions. The original route rejected all proposal submissions with 400. 18b877b verifies ownership and replays source-free proposals with current grant checks. Both invalid cursors returned 200 before 2f3a99c. Both now require a snapshot. The Swift 400 and 422 regressions failed before the fix and passed after it.
- [x] caa43a8 replaced noncanonical project writes in the MCP adapter. Two new assertions reproduced incomplete change events and unsealed deletion proposals. The initial type check and a switched-scope replay failed during repair. The full 14-group disposable gateway run passed at caa43a8d114de0cfd27f15fa297cfe463305bec6. Review flagged older receipt compatibility for follow-up.
- [x] At 280a916b40a741cbd35ead7886ca3fe4610f16e0 the disposable PostgreSQL gateway run passed, including the fixture that replays an exact pre-upgrade project receipt without reapplying its write.
- [x] 8d7f8e7 requires a retained task row before older connector receipts can return metadata. The new retained-versus-purged assertion and the disposable PostgreSQL gateway run passed.
- [x] Project View content version 1 sends typed dates, ticket work state, remaining effort and completion credit on the existing entity identities. Account sync negotiates this separately from the acknowledgment format. Old clients receive their existing record fields. Receipt and history tests confirm that a later correction cannot rewrite an earlier event.
- [x] [Draft PR #119](https://github.com/HarshaMatta/projNext/pull/119) is stacked on #118. Exact source 5b92cad6316cad01e4c4e37a3b043310abc5c8a5 built on Mac and passed the disposable gateway with a populated upgrade, two native SQLite clients and a historical-credit backfill. Independent static review found no remaining P0 or P1 issue at that SHA. Integration acceptance remains open.
- [x] Added Project View entry from the project list, a stable ID link, quick capture, sorting and filters, guarded task/date changes, Linear and Timeline, and project-scoped Make Time. Existing task, session and reviewed action editors serve both views.
- [x] Added deterministic checks for the Hurricane Research totals, the 15-minute deadline shortage, cross-ticket overlap, spring and autumn transitions, prior receipt compatibility and version acknowledgment.
- [x] The first full Mac run with both views passed 495 tests. The first iPhone run passed 61 repository tests and failed the new UI test because a parent identifier masked the Today button. The second run reused a synthetic preference from another fixture. Both issues were corrected. The iPhone 17e test passed on the third run, including durable quick capture and the retained Timeline preference after relaunch.
- [x] Added app and widget privacy manifests based on the bundled sources and Apple's documented reasons, and local workspace export for JSON and CSV. Empty and populated export checks passed with stable identifiers, date-only deadlines, offsets and a pending offline session. A linked-account privacy inventory and signed archive verification are open.
- [x] Reproduced imported-session conversion failing with 503. The repair changes the timing kind and clears obsolete wall-clock columns in the same update. The regression checks that the session keeps its ID and parent. Deletion and restore leave the imported timing in place.
- [x] Exact c5467e7d9fe7a959375e8e08364ecfcb54787d99 passed the PostgreSQL gateway and dump/restore suites, 495 Mac tests excluding two live model methods, and two iPad UI tests. The iPhone 17e earlier passed 61 repository tests and the new focused Project View test after the accessibility fixes. The app, widget, domain package and GRDB privacy resources are present in the built simulator bundles. Signed archives and store privacy disclosures remain open.
- [x] Independent UI review exposed unusably small Timeline resize handles, stale target reviews and overlapping blocks drawn in the same lane. The focused date scale now supports 15-minute edits, conflict lanes expose overlapping sessions, and manual saves recheck the reviewed cutoff. A focused iPhone run verified moving and resizing one hour-long session by 15 minutes and canceling both previews.
- [x] AD-01 and IS-03 now have skippable guidance and four independently opt-in reminder categories under More. The scheduler checks platform permission, replaces changed times at stable IDs, avoids duplicate requests and clears its own pending or delivered alerts at sign-out. The local tests cover account partitioning, denial, rescheduling, deletion, completion and the repeated autumn hour. Real permission prompts and delivery on signed devices remain unverified.
- [x] REL-01 regression reproduced a repeated HTTP 503 preventing all pending work from draining. The repair defers the offending item with persisted backoff, continues independent writes, keeps dependent work held, and replays the original bytes after restart. Expired receipts stay available for review.
- [x] The normal route still enters the repository workspace with saved appearance settings. The original source assertion failed the first run solely because of formatting and now passes with the same check.
- [x] DIST-03 now fails an attempted Release archive before packaging an empty, malformed or private Supabase configuration. Two configuration tests passed, and the unsigned blank-config archive stopped at the expected build phase. The privacy copy now separates earlier Markdown versions from the account-based app. The app manifest includes the email field documented by the pilot policy. [Apple privacy details](https://developer.apple.com/app-store/app-privacy-details/).
- [x] At 250fea385304dc4285b55fceafa189d31b448b1d all six draft checks and 498 Mac tests passed. The iPhone 17e passed all 61 repository cases and both new Project View UI tests. Two live AI methods remain excluded. The gateway's test groups passed on this rerun but the harness rejected the result because the parallel Muse fixture suite rewrote a tracked receipt. Test runs now leave the original receipt alone unless evidence recording is explicitly requested.
- [x] Independent review identified that notification I/O was awaited before old-engine cancellation. Sign-out now invalidates the authenticated engine first. The iPhone regression suspended notification cleanup and verified the ordering. A separate regression confirms expired canonical receipts are held for review while an unrelated write drains.
- [x] Reconnected existing widget links and the Quick Add and week-preview Intents to the account workspace. Links validate their date or project ID and use the current workspace only. Capture and planning open an editor or preview. A legacy AI shortcut reports its current availability.
- [x] Added native Settings for local working hours, protected break, working days, date exceptions, planning time zone and optional Calendar busy time. Calendar access exposes occupied instants only. Opt-in and permission are separate. A changed or overlapping calendar blocks a stale save. The focused Mac tests exercised denied or changed availability with synthetic results. Real Apple permission prompts and calendar refresh remain unverified. [Apple EventKit guidance](https://developer.apple.com/documentation/EventKit/accessing-the-event-store).
- [x] Exact 824dd53ad4ff4e656e531fafbda24c1253876c6d passed 501 Mac tests, 62 iPhone repository tests, two Project View UI tests and the clean PostgreSQL suite with native replay and populated upgrade. Python discovery passed 90 tests when rerun separately with the native test host closed. The concurrent first run had two closed-app precondition failures because the Mac test host was running.
- [x] Week now offers day selection, seven-day paging and Today. Lists and Project View search title, project, description and tags. Search leaves ordering disabled and never writes changes. Both new iPhone interactions passed.
- [x] Make Time offers a ticket to postpone and an available extension when a known shortage warrants them. Both choices update the preview only. A six-hour fixture with four offered hours proves a two-hour shortage and a specific extension that resolves it without writing any record.
- [x] Scoped MCP test now verifies that an existing protected title in a granted project follows the same proposal, replay and owner approval path as Inbox. The PostgreSQL run verifies one canonical event and unchanged original project scope.
- [x] Installed iPhone simulator links opened capture, the project identified by ID and a selected Week date. Capture canceled without saving. Signed widgets and Siri remain unverified.
- [x] Sync now renews credentials once after a 401 and reuses the original queued bytes. A second rejection leaves the queue intact. Reauthentication rejects a different subject before requesting its workspace. Local Mac and storage regressions exercised both paths.
- [x] A Release-mode synthetic projection of 3,000 tasks, 3,000 sessions and 150 pending sessions improved from 25.521 s median to 0.047 s across five runs, with the same projected counts and coverage. Full SQLite persistence and signed-device performance remain open.
- [x] Exact 6b7dcd0d082fbdf267e0c36eb0b43e2855433652 passed 504 Mac tests, 62 iPhone repository tests plus the installed-link UI test, and the disposable PostgreSQL gateway with populated forward upgrade, historical credit and native replay. NextStorage ran 127 cases with two transport cases skipped in the standalone runner. The PostgreSQL gateway exercised those paths independently. The first Python discovery was incomplete because the pinned PostgreSQL image was becoming available while it ran. The first full rerun exposed an obsolete assertion for the widened protected-title fixture. The wrapper now requires the expanded Inbox and granted-project step to pass. The full suite passed all 90 tests at c455df7ad96dd300093903b79ea79b92f3b1b614. GitHub reproduced the stale assertion at 6b7dcd0. The other five checks passed at that source. Two live model methods and physical-device verification remain unavailable. The independent review could not run because the workspace rejected the agent requests for lack of credits.
- [ ] Prove saved drag/resize after cross-device relaunch and deep links after rename. Immediate account deletion and the separate 30-day recovery option, real notifications, hosted provider verification and signed archives remain open. NX-067 and NX-068 remain gated.

## Work log and checklist

- [x] Read all 290 lines at 6726d58. Verified main and PR head again after the session interruption.
- [x] Inspected all 34 worktree entries, including nine missing temporary paths. Left prior branches, modified files, index contents and receipts in place. Isolated NX-066 in codex/next-mvp-sync with owner mvp-sync-01a272c5. The prior claim expired at board revision 393.
- [x] Reproduced AD-02 and R1 failures with synthetic records. Ran four focused regression functions after the fixes.
- [x] Verified two SQLite clients through a disposable PostgreSQL gateway, migrated a populated test schema and restored a synthetic backup.
- [ ] Complete native, compatibility and signed-device regression. See the release register.
- [x] Published [draft PR #118](https://github.com/HarshaMatta/projNext/pull/118) against main. Seven GitHub checks passed on 63b3c09aef45e237dd35ec77052b3b51268ca631.
- [x] Rechecked rejection, retry, discard and direct session saves after the second review. Integration acceptance remains open.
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

## Review and regression log

- **c03b78430632baa2dd75b876740b33a84f2fcc2a** passed all 14 local gateway groups on PostgreSQL 16.15. The test server injected one project permission denial. The exact request sequence was project, unrelated errand, identical project retry, ticket, session. A second SQLite client saw the errand alone before retry and all four records afterward. The same run exercised a lost session response, stale revisions, independent task dates, time zone changes, deletion, cursor expiry, signed test identities and revoked access. Live Apple and provider services were excluded.
- **c03b784** also passed the offline PostgreSQL dump/restore comparison and the contract validator with 131 schemas, 64 cases, 5 scenarios and 59 policy vectors. System Python lacked jsonschema. The existing isolated validator environment worked. The Mac rerun passed 480 tests with the two historical AI suite exclusions. The generic iOS build for testing passed.
- **545993a88fe452e1c2e3903ce2f42741f58648b0** reproduced the independent reviewer's P1. Deleting a project while a second device held a title edit stalled both snapshot and incremental sync with missingReference.
- **f90255eff606946c142323ca2a26e531dba4c783** passed both deletion paths, including SQLite reopen and explicit reapplication. The canonical membership is visible while the exact local change remains in the Outbox for a decision. A project ID collision test also passed. Discarding the project keeps its tasks and sessions available for review without sending them.
- **5cad603c18de6730f67e94586e3af91fa866c26c** reproduced incorrect signed-out failure messages at startup and sign-out. A Monday morning planner regression got one opening instead of six across three days. Both focused tests passed after the fixes. An expanded Mac run then exposed a pre-existing test that sampled a background mutation after a fixed 250 ms. It failed once under concurrent simulator startup. Further checks follow below.

- **af937b41ead05deeec63c5c5b8381db14ee7c838** implements normal signed-out entry and cancellation, a device landing preference under More, Today by default, and a three-day morning preview above the editable hours. Splitting defaults off. The iPhone 16e simulator passed the 60 repository tests, including account retirement, credential removal failure, widget isolation, project capture and migration. The iPad Air 11-inch simulator passed ordinary signed-out entry and focused Make Time with no writes.
- **9ca072e4d223eea74fa2cfc0b9b734312a4756c3** replaces the fixed sleeps with checks for exactly one and then two writes and verifies both canonical tokens. Five consecutive repetitions passed. The expanded Mac run passed 493 tests, excluding only the two live model harness methods. NextStorage passed 107 tests with generated feed fixtures. The PostgreSQL harness separately ran both live Swift replays on loopback and all 14 groups passed. NextCore passed 6 tests on the same package sources. Independent static review of c4dedbd through 9ca072e found no remaining blocking code findings. This does not grant integration acceptance.

### Second review and native checks

- R1, R2, R5 · iOS 27.2 runtime installed with Xcode. Disposable iPhone 16e and iPad Air 11-inch M4 simulators use synthetic fixtures. Three of four initial iPhone UI checks passed, including relaunch after session edit and deletion. Creating a project worked but the relaunch check searched by ambiguous project text. **c5b2e6b63ec482ae5c7c191849346080ddb517db** passed with an assertion on the reopened ticket ID, title and project field.
- R2 · On iPad, the partial import, terminate, resume, reconcile and roll back journey passed. So did invalid launch and exact request preservation through a conflict and two relaunches. An additional schedule test failed when it searched for static text after the row became an interactive button. It passed on the simulator when it checked the interactive buttons and their actual time zone and unresolved-time labels.
- AD-02/04, R1 · **4ee94281ac53a571cfb9aed3a2beef6f54ad085f** reproduced five failures. Denied creates and edits lost their warning on the next poll. Explicit retries and discard failed with invalidTransition. The first fix passed four focused storage functions. The native stale-review test passed on iPad after extracting the Outbox row to fix a Swift type-check failure.
- IS-01 · Read-only review of NX-065 found prior scoped Inbox and local isolated test evidence. Two authorized hosted identities, separate grants, revocation, proposal replay and a real closed-app trigger remain unverified. No hosted requests were made by the test harness.

### Final implementation and review

- **f43c183d63e9047420b7266887848fa65bc27aa5** fixes permission recovery. Retry keeps the mutation ID, revision and request bytes. Discard requires confirmation and only affects the local draft. A previously committed record could still reappear on pull. The next foreground poll continues to surface unresolved writes. Synthetic HTTP 403 and 409 responses reproduced diagnostic leakage. The transport now filters arbitrary gateway messages and codes. The reviewer cleared these changes. All 110 storage tests and the 14-group gateway harness passed. Automatic approval review stopped the first gateway rerun after the workspace ran out of credits. When access returned I verified the unchanged heads, inspected the expired claim and reclaimed NX-066.
- **e385a999cb1653b19ffe71d82901d36e27d02b47** reproduced a TP-06 and PV-14 defect in the existing editor. Both a new booking and a resize overlapping by one second were accepted after another writer took the slot.
- **f0fe0a8c5ac85582e9d8d54ff9aa2b575f607351** checks manual bookings in the staging transaction. Adjacent sessions remain valid. The agenda flags existing collisions and the editor warns before a late save. Changing only the display zone preserves fractional instants. All 24 focused Mac tests passed. The independent reviewer cleared this delta. The overlap warning covers Next sessions. External calendars and the project timeline remain open.
- **Draft scope** includes the 34 previously local Make Time commits and the overnight changes. Review the latter with `git diff c4dedbd..f0fe0a8`. The separate structural, recurrence and UI branches were preserved. No merge, deployment, hosted data change or paid infrastructure.

### Reproduction on f0fe0a8

The following checks use synthetic stores and loopback services. Select a fresh output directory for each database run. Test logs are local and excluded from commits.

```sh
python3 -B tools/check_next_v2_auth.py --mutations --domain-sync --forward-upgrade --native-title-replay --output-dir /private/tmp/mvp117-pg4
/private/tmp/mt-venv/bin/python -B tools/check_next_v2_schema.py --output-dir /private/tmp/mvp117-schema2
/private/tmp/mt-venv/bin/python -B tools/validate_next_v2_contract.py
env NEXT_MIXED_FEED=/private/tmp/mvp117-pg4/mixed-inbox-feed.json NEXT_TITLE_SNAPSHOT=/private/tmp/mvp117-pg4/approved-inbox-snapshot.json swift test --package-path Next/NextStorage
swift test --package-path Next/NextCore
xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'platform=macOS' -derivedDataPath /private/tmp/mvp117-baseline CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO -only-testing:NextTests -skip-testing:NextTests/AIOutputValidationHarnessTests/testMacBYOKFiveRunHarness -skip-testing:NextTests/AIOutputValidationHarnessTests/testAppleFoundationModelsFiveRunHarness test
xcodebuild -project Next/Next.xcodeproj -scheme NextRepository -destination 'platform=iOS Simulator,id=6DA3DB49-338B-49D0-93B4-15DB431A87F0' -derivedDataPath /private/tmp/mvp117-ios -parallel-testing-enabled NO -only-testing:NextRepositoryTests -only-testing:NextRepositoryUITests/RepositoryTaskFlowsUITests/testWorkSessionEditsAndQueuedDeletionSurviveRelaunch -only-testing:NextRepositoryUITests/RepositoryWorkspaceUITests/testPendingExactBytesAndGenuineConflictSurviveTerminateRelaunch test
xcodebuild test-without-building -xctestrun /private/tmp/mvp117-ios/Build/Products/NextRepository_iphonesimulator27.2-arm64-x86_64.xctestrun -destination 'platform=iOS Simulator,id=BB86A118-3B10-4B62-9825-1C1DB01DF8BA' -parallel-testing-enabled NO -only-testing:NextRepositoryUITests/RepositoryWorkspaceUITests/testNormalLaunchRequiresAccountOnDisposableSimulator -only-testing:NextRepositoryUITests/RepositoryWorkspaceUITests/testPlannerSectionsKeepCaptureAndWeeklyPreviewAccessible -only-testing:NextRepositoryUITests/RepositoryTaskFlowsUITests/testMakeTimeFromTicketOpensFocusedWithoutStaging -only-testing:NextRepositoryUITests/RepositoryWorkspaceUITests/testTaskScheduleAccessibilityAndAddInboxAndProject
```

- Clean source at f0fe0a8 passed 14 disposable PostgreSQL groups with two SQLite clients, an exact schema dump/restore, contract checks (131 schemas, 64 examples, 5 scenarios, 59 policy vectors), NextCore (6), and NextStorage (110). Two environment-gated Swift tests were skipped by the standalone package invocation and executed through the PostgreSQL harness. No live OAuth or provider call.

- **Native results at f0fe0a8** · 495 Mac tests passed with the two live model methods explicitly excluded. The iPhone simulator passed 61 repository tests and two UI tests covering session changes, deletion, two relaunches, exact pending bytes and a genuine revision conflict. The iPad simulator passed four UI tests covering signed-out launch, focused Make Time, weekly preview and schedule accessibility with Inbox and project capture. These are focused UI selections. The remaining UI suite, real Apple login and physical devices are unverified.
- Local evidence files include /private/tmp/mvp117-mac5.log, /private/tmp/mvp117-storage4.log, /private/tmp/mvp117-phone3.xcresult, /private/tmp/mvp117-pad3.xcresult, /private/tmp/mvp117-pg4/report.json and /private/tmp/mvp117-schema2/report.json. The xcresult bundles contain the synthetic test attachments.

## Release register

Engineering owner **mvp-sync-01a272c5** owns the following investigation and handoff. Product acceptance belongs to Harsha and a separate reviewer. Unless otherwise noted, the source baseline is c4dedbd on codex/next-make-time. A missing test is a gap in evidence. P0 and P1 items block public release until the recorded closure criteria are met.

| Gate and severity | Evidence and state | Next check and closure |
| --- | --- | --- |
| R1 · P0 offline integrity · AD-02/04 | Reproduced on 2142fa6 and 545993a. Local fixes and two-client evidence above. | Repeat conflict, retry, interrupted replay, deletion and zone change on signed Mac and iPhone. Require one identity, no orphan and no lost edit after relaunch. |
| R2 · P1 native coverage · IS-04 | Mac tests and iOS build passed at c03b784. Signing and physical devices unverified. | Verify two supported OS generations, compact phone, iPad multitasking, widgets, menu capture, Spotlight, Siri, Shortcuts and Live Activities. Exercise deep links and writes. |
| R3 · P1 compatibility · TP-01/02, PV-01–18 | Draft #119 includes versioned owner sync, project dates, work state, remaining effort, completion credit, Linear and Timeline. Populated upgrade, legacy shape and native replay passed on disposable data. | Verify signed cross-device edits, disablement and retained data on rollback. Integrate structural edits and recurrence after NX-066 acceptance. Verify missed flexible work rescheduling and undo after recurrence. |
| R4 · P0 privacy gate · AD-04/05, IS-01/05 | Source review at f90255e found account partitions and widget retirement. Local gateway tests passed. Per-assistant grant controls, deletion and verified recovery have no demonstrated native route. No production inspection. | Test switched accounts, Inbox-to-private moves, revocation, cross-account links, consent, private logs, 30-day Trash, deletion recovery and purge with a simulated clock. Compare analytics and disclosures. |
| R5 · P1 usability · AD-01/03, TP-03–06, IS-03 | Settings covers appearance, availability, time zone, Calendar, local reminders and export. The scheduler reads busy intervals only. Sign-out preserves queued work and warns when changes are pending. | Demonstrate signed sign-in, real V1 migration, platform permissions, notifications and interrupted cross-device edits. Check light/dark, keyboard, VoiceOver and large text on each platform. |
| R6 · P1 reliability | Synthetic large-store projection median improved from 25.521 s to 0.047 s. Candidate persistence, memory and signed-device performance remain unverified. | Measure cold launch, typing, scrolling, repeated edits, memory and stalls on normal and large stores. Resolve reproducible stalls. |
| R7 · P1 operations and cost | c03b784 restored exact synthetic state on local PostgreSQL. Hosted recovery, capacity, registration controls, monitoring and support unverified. | Rehearse disposable recovery with measured gap and duration. Measure existing free capacity. Prove registration closes before limits and existing accounts and reviewers retain access. Keep new spend at $0. |
| R8 · P1 distribution | Debug 1.0 (1) only. No signed archives or personal trial. | Verify profiles, endpoints, entitlements, upgrades, reviewer access, metadata and support. Record three baseline mornings and the seven-day trial. Require candidate review before distribution. |

### Antigravity findings

The linked Next V2 visual usability review in the Stage 1A handoff has nine prioritized rows. It does not identify itself as the full 37-item report. The full audit has since been located and is tracked separately. Findings below use its original severity.

| Priority | Observed issue | Disposition and closure |
| --- | --- | --- |
| P0 | Theme inversion and invisible controls | 947f8f2 changed dynamic colors. Repeat light and dark visual checks on the candidate. |
| P0 | False null in server comparison | 947f8f2 plus MakeTimeTests verifies a value, explicit null and unavailable. Repeat through Outbox. |
| P0 | Unrelated backlog inflated deadline risk | 947f8f2 plus MakeTimeTests separates backlog, overdue and unknown effort. Check focused and aggregate numbers against fixture B. |
| P0 | Availability pushed suggestions below the fold | af937b4 moved proposals above editable availability. Check narrow widths and large text on the signed candidate. |
| P1 | V1 Settings in V2 | Confirm hours, zone, account, permissions and data actions on Mac and iOS. |
| P1 | Inconsistent Today and Week actions | Verify direct completion and accessible task and deadline details without duplicate credit. |
| P1 | Noisy reconciliation and structural previews | Verify readable comparisons, deduplication, cancel and preserved drafts. |
| P2 | Editor affordances and copy | Check chevrons, singular opening, palette names, keyboard and button contrast. |
| P3 | Visual redesign and capacity bar | Deferred. Preserve existing navigation and visual identity. |

### Product decisions and compatibility

The package B review recommends keeping legacy status, estimates and spent seconds intact. Version explicit workflow state, original versus remaining effort, completion credit and optional civil project dates. Readers must negotiate fields for snapshots, changes, conflicts and receipts, and bind cursors and leases to the contract. Roll back by disabling new writes while retaining expanded records. Never downgrade a database over newer writes.

Harsha approved the historical completion rule. Use the existing estimate for historical completed tickets unless corrected. Preserve manual credit and remaining effort across reopen. An open ticket contributes zero credit. Independent implementation review remains required.

## Handoff and remaining decisions

1. **R1 and R2** · Use an authorized disposable account with a signed Mac and physical iPhone. Create a project offline, capture a ticket, add two sessions and terminate. Reconnect with one interrupted send. Verify exactly one project, one ticket and two session IDs. Move one session, change only its display zone and delete the other. Check both clients after relaunch and cursor replacement, including the untouched deadline and Shortcuts inputs. Repeat with permission revoked and restored.
2. **NX-065 and R4** · Use two isolated hosted test identities with distinct grants. Check Inbox visibility after a private move, revocation, proposal replay and a closed-app ChatGPT trigger. Repeat after sign-out and an account switch. Retain synthetic evidence separately from hosted results.
3. **Account deletion** · The owner approved immediate deletion and separate 30-day recovery. Obtain a reviewed work package covering authorization, suspension, verified recovery, Apple revocation, purge, restore safeguards and completion notice. The live NX-077 reservation overlaps the auth and operations resources. Record synthetic before, at and after expiry results before in-app release.
4. **P1 scope** · Verify the implemented Settings, Calendar, onboarding, export and Project View on supported devices. Complete real V1 migration, reviewed structural dispatch, recurrence, missed-session handling and remaining distribution surfaces in dependency order. Run the personal trial on a signed candidate.

## Open gates and next steps

NX-066 requires a signed two-device run. NX-067 waits for acceptance, NX-068 waits for NX-067 and NX-070 waits for NX-068 and NX-069. The audit has since been located in the feature checkout. See the reconciliation above. No public distribution, merge or deployment is authorized.
