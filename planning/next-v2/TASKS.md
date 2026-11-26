# Next V2 implementation checklists

These checkboxes define acceptance. They are not live status. Record checked criteria in a per-task evidence file and use the coordination CLI for current status. Each task starts planned except the plan itself, which starts in review.

Estimated durations are intentionally omitted until the baseline and provider spikes establish constraints. Parallelize across independent lanes; do not treat task counts as effort estimates.

## NX-000 — Approve delivery plan and coordination system

Phase: **P0** · Lane: **integration**
Dependencies: none
Reserved resources: planning-contract

Implementation steps:

1. Review scope, state machine, and coordinator tests
2. Approve architecture decisions or record amendments
3. Merge the planning PR and record the resulting main SHA

Acceptance checklist:

- [ ] Plan and collaboration commands are reviewed
- [ ] Coordination tests pass
- [ ] Planning PR merged; reviewer records main commit evidence

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-001 — Capture V1 baseline and migration fixtures

Phase: **P0** · Lane: **native**
Dependencies: NX-000
Reserved resources: native-baseline

Implementation steps:

1. Inventory current feature entry points and identify direct vault writes
2. Create synthetic vault fixtures including duplicates, Unicode, recurrence, nested tasks, malformed metadata and multiple projects
3. Record build commands and existing failures on a Mac

Acceptance checklist:

- [ ] No personal vault contents in fixtures
- [ ] iOS and macOS baseline results include exact commit/toolchain
- [ ] Mapping covers tasks, projects, notes and scheduling fields

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-002 — Verify ChatGPT connector and automation capabilities

Phase: **P0** · Lane: **connectors**
Dependencies: NX-000
Reserved resources: chatgpt-spike

Implementation steps:

1. Use a disposable Next-compatible test endpoint
2. Test interactive reads/writes, recurring chat execution, permission persistence and context boundaries
3. Record exact account/plan/surface and dated results

Acceptance checklist:

- [ ] Interactive create/update receipts captured
- [ ] Scheduled run tested with native Next closed
- [ ] Approval-blocked and inaccessible-context cases documented
- [ ] No claim of account-wide chat access without direct evidence

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-003 — Verify Meta Muse connector route

Phase: **P0** · Lane: **connectors**
Dependencies: NX-000
Reserved resources: muse-spike

Implementation steps:

1. Review developer submission requirements
2. Request testing access where necessary and use synthetic tracker data
3. Test persistent ordinary-write permission and a background run

Acceptance checklist:

- [ ] Consumer Muse distinguished from Muse Code
- [ ] Connector review/access status recorded
- [ ] Scheduled run either evidenced or explicitly blocked
- [ ] No invented API for invoking personal chats

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-004 — Verify Gemini and Apple capability boundaries

Phase: **P0** · Lane: **connectors**
Dependencies: NX-000
Reserved resources: gemini-spike, apple-spike

Implementation steps:

1. Test Gemini custom MCP write confirmation and scheduled behavior
2. Prototype a time-triggered Shortcut using explicit source data and a test App Intent
3. Test locked-device and unavailable-model outcomes

Acceptance checklist:

- [ ] Gemini manual-confirmation behavior recorded
- [ ] Apple inputs and device requirements listed
- [ ] Each claimed mode has dated receipts or remains unverified
- [ ] Account/OS/region limitations documented

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-005 — Freeze domain, API and sync contracts

Phase: **P0** · Lane: **architecture**
Dependencies: NX-000, NX-001
Reserved resources: domain-contract, api-contract, sync-contract

Implementation steps:

1. Write ADRs for authority, database, auth and native persistence choices
2. Specify task/session/project/source/change/proposal/connection records
3. Define versions, cursors, request keys, errors, dates, recurrence and deletion semantics

Acceptance checklist:

- [ ] OpenAPI or equivalent contract checked in
- [ ] Contract examples cover duplicate requests and stale edits
- [ ] Task deadline separate from work sessions
- [ ] Server authority and offline conflict policy accepted

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-006 — Establish native, backend and contract CI

Phase: **P0** · Lane: **quality**
Dependencies: NX-000, NX-001
Reserved resources: ci-config

Implementation steps:

1. Add macOS and simulator jobs using supported pinned toolchains
2. Add backend/contract checks after stack choice with deterministic fixtures
3. Keep provider experiments separate from normal CI

Acceptance checklist:

- [ ] Fresh checkout build instructions verified
- [ ] Actual production code tested, not test-only stand-ins
- [ ] Secret-free unit jobs and explicit integration-test requirements
- [ ] Required-check configuration instructions recorded

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-010 — Implement relational schema and migrations

Phase: **P1** · Lane: **backend**
Dependencies: NX-005
Reserved resources: backend-schema

Implementation steps:

1. Implement accounts/projects/tasks/work_sessions/source_refs/change_events/proposals/connections/sync_runs
2. Add foreign keys, per-account uniqueness and version counters
3. Add forward migrations and backup/restore rehearsal

Acceptance checklist:

- [ ] Schema matches frozen contract
- [ ] Cross-account references rejected
- [ ] Migration and restore tests pass
- [ ] Dates and recurrence round-trip without string-format dependence

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-011 — Implement identity and connection authorization

Phase: **P1** · Lane: **backend**
Dependencies: NX-005
Reserved resources: backend-auth

Implementation steps:

1. Implement account sign-in and scoped connector authorization
2. Support token expiration/revocation and per-project scopes
3. Derive tenant identity on server; exclude tokens from logs

Acceptance checklist:

- [ ] Two-user isolation tests pass
- [ ] Revoked/expired credentials cannot read or write
- [ ] OAuth flow tested against first host
- [ ] User-supplied account IDs cannot cross authorization boundary

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-012 — Implement transactional task mutation service

Phase: **P1** · Lane: **backend**
Dependencies: NX-010, NX-011
Reserved resources: backend-task-service

Implementation steps:

1. Implement batch create and explicit-field updates
2. Atomically store mutations, idempotency receipts and change events
3. Reject stale expected versions; enforce recurrence and completion invariants

Acceptance checklist:

- [ ] Repeated identical request returns same receipt and IDs
- [ ] Same request key with different payload rejected
- [ ] Partial batch failures leave no partial commit
- [ ] Concurrent version race yields one success and one conflict

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-013 — Implement incremental sync and offline protocol

Phase: **P1** · Lane: **backend**
Dependencies: NX-012
Reserved resources: backend-sync

Implementation steps:

1. Implement ordered per-account change cursor and tombstones
2. Specify paging/high-water mark and expired-cursor resync
3. Support client operation IDs, acknowledgments and retry receipts

Acceptance checklist:

- [ ] Pagination loses no changes during concurrent writes
- [ ] Offline creates retain identity after acknowledgment
- [ ] Delete-versus-update conflict defined and tested
- [ ] Resync cannot resurrect deleted tasks

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-014 — Implement provenance, proposals and sync-run receipts

Phase: **P1** · Lane: **backend**
Dependencies: NX-012
Reserved resources: backend-proposals

Implementation steps:

1. Store source identifiers and user-visible change history
2. Separate proposals from accepted tasks
3. Track success/no-change/partial/blocked/error runs

Acceptance checklist:

- [ ] Sources never grant authority outside connection scope
- [ ] Absence from summary never means delete
- [ ] Undo uses version checks and preserves later edits
- [ ] Last successful run distinguished from last attempt

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-020 — Introduce native repository boundary and local database

Phase: **P2** · Lane: **native**
Dependencies: NX-005
Reserved resources: native-repository

Implementation steps:

1. Define repository protocols independent of Markdown
2. Implement local task/project/session persistence and schema versions
3. Provide in-memory repository for actual domain tests

Acceptance checklist:

- [ ] UI does not depend on line numbers or line hashes
- [ ] Local restart preserves tasks and pending operations
- [ ] Local migration tests pass
- [ ] Synthetic repository supports schedule and task projections

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-021 — Build one-time vault importer

Phase: **P2** · Lane: **migration**
Dependencies: NX-001, NX-020
Reserved resources: native-importer

Implementation steps:

1. Map V1 fields and preserve opaque notes/unknown metadata in import report
2. Resolve duplicate IDs with deterministic per-import mapping
3. Implement preview, resumable import session and rollback of imported records

Acceptance checklist:

- [ ] Source files remain untouched
- [ ] Counts and metadata reconciliation verified on fixtures
- [ ] Rerun does not duplicate imported records
- [ ] Malformed records reported individually; original data retained

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-022 — Connect native outbox and incremental sync

Phase: **P2** · Lane: **native**
Dependencies: NX-013, NX-020
Reserved resources: native-sync

Implementation steps:

1. Persist local operations before optimistic UI updates
2. Implement retry/backoff, version conflict handling and per-account cursors
3. Handle logout/account switching without mixing caches

Acceptance checklist:

- [ ] Edits survive app termination before upload
- [ ] Offline edits reconcile deterministically
- [ ] Account switching leaks no prior account tasks
- [ ] Server failures remain visible with recoverable outbox entries

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-023 — Migrate task and project UI operations

Phase: **P2** · Lane: **native**
Dependencies: NX-020, NX-021
Reserved resources: native-task-ui

Implementation steps:

1. Route capture/edit/move/reorder/delete through repository
2. Replace persistence-specific model fields at UI boundary
3. Retain accessibility, keyboard navigation and hierarchy

Acceptance checklist:

- [ ] Task workflows persist across relaunch
- [ ] No V2 task UI path writes Markdown
- [ ] Reordering uses stable explicit order
- [ ] Optimistic failure reverses only affected operation

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-024 — Migrate scheduling and recurrence

Phase: **P2** · Lane: **native**
Dependencies: NX-005, NX-020, NX-012
Reserved resources: native-schedule

Implementation steps:

1. Model separate work sessions and task deadlines
2. Adapt solver, availability and conflict validation
3. Share recurring-completion rules across UI, API and intents

Acceptance checklist:

- [ ] One task supports multiple sessions
- [ ] Moving a session never changes deadline
- [ ] Recurring completion creates exactly one next occurrence
- [ ] DST, timezone, overdue and midnight scenarios tested

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-025 — Migrate widgets, intents and projections

Phase: **P2** · Lane: **native**
Dependencies: NX-022, NX-023, NX-024
Reserved resources: native-integrations

Implementation steps:

1. Replace vault-reading intents and snapshots with repository interfaces
2. Correct set-completed versus toggle semantics
3. Register only supported widgets and test shipped targets

Acceptance checklist:

- [ ] Widget state refreshes after connector and intent edits
- [ ] Intent completion shares recurrence behavior
- [ ] Read/write permissions work from extension contexts
- [ ] Unsupported integrations are labeled, not advertised as complete

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-026 — Remove Markdown runtime dependencies

Phase: **P2** · Lane: **native**
Dependencies: NX-021, NX-023, NX-024, NX-025
Reserved resources: native-vault-removal

Implementation steps:

1. Remove task-write engines and bookmark-only onboarding from V2 paths
2. Retain importer in isolated legacy module
3. Update user documentation and persistence tests

Acceptance checklist:

- [ ] Static scan finds no V2 task writes to .md
- [ ] New install works without selecting a folder
- [ ] Existing-user import and rollback rehearsal passes
- [ ] V1 archive preserved in git; no user files deleted

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-030 — Build hosted MCP adapter

Phase: **P3** · Lane: **connectors**
Dependencies: NX-011, NX-012, NX-014
Reserved resources: mcp-core

Implementation steps:

1. Expose list_tasks/get_changes/create_tasks/update_task/record_sync_result
2. Implement host-compatible OAuth and truthful read/write annotations
3. Return stable receipts and structured conflict errors

Acceptance checklist:

- [ ] MCP Inspector contract checks pass
- [ ] Adapter uses shared service, not direct database bypass
- [ ] Two-user tool isolation and revocation tested
- [ ] Batch size/time limits and schema validation enforced

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-031 — Ship ChatGPT interactive connector

Phase: **P3** · Lane: **connectors**
Dependencies: NX-002, NX-030
Reserved resources: chatgpt-connector

Implementation steps:

1. Connect Next in eligible account environment
2. Test capture, update, completion and read-after-write
3. Provide setup instructions and fallback for unavailable accounts

Acceptance checklist:

- [ ] Real tool receipts map to tasks in native Next
- [ ] Repeated conversation request deduplicates
- [ ] Approval and scope behavior documented
- [ ] No success message before persisted receipt

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-032 — Ship Muse connector integration

Phase: **P3** · Lane: **connectors**
Dependencies: NX-003, NX-030
Reserved resources: muse-connector

Implementation steps:

1. Prepare review submission and test account
2. Implement requirements discovered in spike
3. Connect tracker-based task updates with explicit source IDs

Acceptance checklist:

- [ ] Review status and distribution limits visible
- [ ] Interactive updates verified against backend
- [ ] Permission revocation and repeat requests tested
- [ ] Blocked review keeps task blocked, never marked done

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-033 — Ship Gemini confirmation-aware integration

Phase: **P3** · Lane: **connectors**
Dependencies: NX-004, NX-030
Reserved resources: gemini-connector

Implementation steps:

1. Connect hosted MCP endpoint
2. Implement setup and explicit confirmation-aware UX
3. Test scheduled proposal behavior without hiding writes as reads

Acceptance checklist:

- [ ] Confirmed writes reach native app
- [ ] Declined writes make no changes
- [ ] No unattended-autofill promise without new evidence
- [ ] Eligibility restrictions appear in setup

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-034 — Ship Apple Shortcuts integration

Phase: **P3** · Lane: **native**
Dependencies: NX-004, NX-025
Reserved resources: apple-connector

Implementation steps:

1. Expose batch update and change-read App Intents
2. Provide shortcut recipe with explicit inputs and model output validation
3. Test foreground, time-triggered and locked-device execution

Acceptance checklist:

- [ ] Malformed model results rejected safely
- [ ] Three daily triggers either tested or limitations documented
- [ ] No assumed access to global Siri/chat history
- [ ] Device/model permission failures have clear recovery

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-040 — Build run scheduling and connector health UX

Phase: **P4** · Lane: **backend**
Dependencies: NX-014, NX-030
Reserved resources: backend-runs

Implementation steps:

1. Represent cadence, timezone, next attempt and last successful result
2. Distinguish host-managed schedules from Next-managed jobs
3. Implement retry/timeout state and stale-connection alerts

Acceptance checklist:

- [ ] Three local-time daily slots survive DST policy
- [ ] Failed run is not reported as no changes
- [ ] Host-managed schedules never falsely shown as installed
- [ ] Run IDs correlate connector receipts and app display

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-041 — Validate ChatGPT scheduled and event-triggered updates

Phase: **P4** · Lane: **connectors**
Dependencies: NX-031, NX-040
Reserved resources: chatgpt-automation

Implementation steps:

1. Test scheduled chat with Next closed across multiple runs
2. Test permissions after refresh/re-authentication
3. Prototype subscribed review_requested event only on supported surfaces

Acceptance checklist:

- [ ] At least 9 scheduled attempts have recorded outcomes
- [ ] Context coverage and approval behavior explicit
- [ ] Event retry does not duplicate changes
- [ ] Unsupported mode disabled without blocking interactive mode

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-042 — Validate Muse scheduled tracker updates

Phase: **P4** · Lane: **connectors**
Dependencies: NX-032, NX-040
Reserved resources: muse-automation

Implementation steps:

1. Authorize ordinary writes in approved scope
2. Schedule tracker reconciliation and run while app closed
3. Test credential revocation and incomplete source coverage

Acceptance checklist:

- [ ] At least 9 attempts logged with receipts or failures
- [ ] Tracker IDs map to stable Next IDs
- [ ] No unsupported consumer API assumptions
- [ ] Unattended claim requires observed approval-free runs

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-043 — Implement reconciliation and user correction

Phase: **P4** · Lane: **product**
Dependencies: NX-014, NX-022, NX-040
Reserved resources: native-review-ui

Implementation steps:

1. Build change summary, source links and conflict inbox
2. Offer per-connection auto-add versus proposal preference
3. Keep user edits authoritative unless explicitly changed with current version

Acceptance checklist:

- [ ] Conflicting deadlines remain visible for resolution
- [ ] Undo preserves newer changes
- [ ] User sees source and last successful sync
- [ ] Deletion and completion never inferred from omission

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-050 — Exercise data integrity and security integration matrix

Phase: **P5** · Lane: **quality**
Dependencies: NX-006, NX-022, NX-030, NX-043
Reserved resources: integration-tests

Implementation steps:

1. Run two-client/two-assistant race and retry matrix
2. Inject write failure, offline restart, stale cursor, revoked token and malformed tool args
3. Run real service tests with isolated disposable accounts

Acceptance checklist:

- [ ] No cross-account read/write
- [ ] Zero duplicates across repeated operation IDs
- [ ] No lost acknowledged writes in crash/reconnect tests
- [ ] Reports include commit IDs and reproducible commands

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-051 — Prepare operations and incident recovery

Phase: **P5** · Lane: **operations**
Dependencies: NX-010, NX-040
Reserved resources: operations

Implementation steps:

1. Document backup retention/restore and connection revocation
2. Add redacted structured logs and run metrics
3. Rehearse backend outage and rollback; establish pilot cost ceiling

Acceptance checklist:

- [ ] Restore rehearsal records actual recovery time/data gap
- [ ] No credentials or full chat transcripts in logs
- [ ] Alert and owner routing documented
- [ ] API model usage distinguished from host subscription usage

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-052 — Run small closed pilot

Phase: **P5** · Lane: **product**
Dependencies: NX-026, NX-031, NX-041, NX-043, NX-050, NX-051, NX-065, NX-060, NX-064, NX-074
Reserved resources: pilot

Implementation steps:

1. Before invitations, name the product decision owner and who can pause invitations, disable connector writes and initiate recovery. Agree on cohort, platform limits, latency target and observation window.
2. Recruit consenting testers and disclose verified capability matrix
3. Observe capture quality and repeated daily reconciliation
4. Record missed/duplicate tasks, corrections, latency and onboarding friction

Acceptance checklist:

- [ ] One connector meets release gate with native app closed
- [ ] No unresolved critical data-loss or isolation bugs
- [ ] Pilot outcomes recorded without fabricated adoption metrics
- [ ] Other providers may remain explicitly beta/blocked
- [ ] Record build and provider configuration, counts and denominators for onboarding, convergence and corrections, reconnect latency, incidents and abandonment. Pause expansion for cross-account disclosure or unexplained loss of an acknowledged write.
- [ ] The product owner records the pilot outcome and decision to expand, continue, narrow or pause, with blockers and evidence.

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-053 — Release V2 and archive V1 operating instructions

Phase: **P5** · Lane: **integration**
Dependencies: NX-052, NX-070
Reserved resources: release

Implementation steps:

1. Finalize migration guide, release notes and support instructions
2. Verify distribution requirements and approved provider claims
3. Tag release and record deployment/build identities

Acceptance checklist:

- [ ] Release checklist signed by human release owner
- [ ] Migration and restore instructions available
- [ ] Public claims match tested provider modes
- [ ] All critical blockers closed or release stopped
- [ ] General release requires the accepted pilot decision and the independently verified broader release candidate, including provider and device coverage and rollback evidence.

Evidence: PR URL, exact tested SHA, commands/results, relevant screenshots or run receipts, known limitations.

## NX-060 — Repair required CI and native evidence

Phase: **P5** · Lane: **integration**
Dependencies: NX-006
Reserved resources: ci

Implementation steps:

1. Provision the required Deno, PostgreSQL, recovery image and API validator. Fail required database runs on missing prerequisites or missing assertions.

Acceptance checklist:

- [ ] Retain clean tested SHAs, raw results and skips. Rerun NX-034 and the unfiltered Mac window and keyboard regression.

## NX-061 — Unify Inbox mutations, receipts and change feeds

Phase: **P5** · Lane: **backend**
Dependencies: NX-072, NX-012, NX-013, NX-014
Reserved resources: backend-mutations, backend-sync, wire-contract

Implementation steps:

1. Delegate REST and MCP to the same mutation, proposal and run services. Return canonical records and scoped tombstones. Materialize scoped snapshots and bind signed continuations to caller and filters.

Acceptance checklist:

- [ ] Decode real PostgreSQL results in Swift. Exercise rollback, identical replay, changed payload, protection, reviewed deletion, concurrent writes, interleaved pages, snapshot churn, cursor expiry and signing key rotation.
- [ ] Deny replay after revocation without disclosing a receipt. Decode a mixed MCP create, REST edit and MCP delete through production Swift, including null field clearing, date-only and offset timestamps.
- [ ] Verify rejected pages preserve the prior cursor, revoked cached content is removed and task-only snapshots preserve cached projects and sessions.

## NX-062 — Upgrade both issued SQLite v5 layouts

Phase: **P5** · Lane: **native**
Dependencies: NX-020
Reserved resources: native-storage

Implementation steps:

1. Add an additive GRDB migration, validate required tables and surface failed persistence. Preserve old request bytes and cursors.

Acceptance checklist:

- [ ] Open fixtures from both v5 layouts, interrupt migration and reopen. Compare original bytes and cursor and verify new proposal and preference saves survive restart.
- [ ] Reject a wrong-account binding before migration. Run against disposable copies, compare the original fixture hashes and verify existing task and project identities survive upgrade.

## NX-063 — Connect account-bound native clients to canonical sync

Phase: **P5** · Lane: **native**
Dependencies: NX-061, NX-062, NX-073
Reserved resources: native-storage, native-app, backend-auth, wire-contract

Implementation steps:

1. Serve the router, persist issuer/subject identity, bind Keychain sessions to durable stores and serialize sends. Apply canonical receipts atomically. Rebind windows, widgets and intents, remove fixture fallbacks and reconcile proposals by reviewed identity.

Acceptance checklist:

- [ ] Verify normal iOS and macOS offline create, crash recovery, cross-client editing, completion, reopen and deletion. Exercise both acknowledgment crash windows, unrelated pulls during conflict, A/B/A switching, projection refresh, startup retry and demo-store isolation.
- [ ] Recover from interrupted sign-in and refresh. Show conflicting fields and retain the draft until discard or deliberate reapply, including deletion versus edit.
- [ ] Switch accounts with an in-flight request across simultaneous windows and a restarted extension. Sign-out removes the prior account projection. Verify ordinary capture, edit and delete preserve disposable legacy vault bytes.

## NX-064 — Recover and reconcile real macOS imports

Phase: **P5** · Lane: **native**
Dependencies: NX-063, NX-021
Reserved resources: native-app, native-storage

Implementation steps:

1. Resume from archived bytes or require a matching reselected source. Keep specimen imports on synthetic launch.

Acceptance checklist:

- [ ] Interrupt before first apply and between batches using duplicate filenames and changed source bytes. Verify rollback, source integrity, reconciliation and a subsequent ordinary edit.
- [ ] Interrupt just before finalization and repeat an approved import without duplicates. Rollback preserves subsequent user edits. Observe an imported task edit on the second client.

## NX-065 — Verify hosted ChatGPT identity, proposals and closed-app runs

Phase: **P5** · Lane: **integration**
Dependencies: NX-063
Reserved resources: connectors

Implementation steps:

1. Verify hosted sign-in, token exchange, expiry, refresh and logout against the served descriptor. Correlate the provider trigger, grant, run ID, mutation ID, receipt and reopened app revision with both apps closed.

Acceptance checklist:

- [ ] Compare two accounts and two differently scoped grants for one account. Verify correction, duplicate and missed runs, isolation and immediate revocation. Distinguish a no-work check from a write.
- [ ] Review two proposals for one task independently. Resolve only the reviewed proposal, require fresh review after a stale approval, and verify owner correction protection and replay across clients.

## NX-066 — Synchronize projects and work sessions

Phase: **P5** · Lane: **backend**
Dependencies: NX-063
Reserved resources: backend-mutations, backend-sync, native-storage, native-app

Implementation steps:

1. Extend typed commands, receipts, tombstones, snapshots and feed coverage to projects and sessions. Resolve project references and persist scheduling inputs.

Acceptance checklist:

- [ ] Two clients converge after create, edit, move and delete. Resetting a cursor preserves references and unrelated pending edits.
- [ ] Create, edit, move and remove two sessions for one task through ordinary UI. A timezone change preserves both clients’ agreement, deadline independence and persisted Shortcuts inputs.

## NX-067 — Dispatch reviewed structural operations atomically

Phase: **P5** · Lane: **native**
Dependencies: NX-066
Reserved resources: backend-mutations, native-storage, native-app

Implementation steps:

1. Compile reviewed moves, reorders and deletions into idempotent atomic plans. Connect the local group journal to cancellation, dispatch and canonical reconciliation.

Acceptance checklist:

- [ ] Interrupt and retry multi-item changes, reject a stale preview and verify exact all-or-nothing membership on both clients.
- [ ] Cancel a reviewed hierarchy change and verify both clients retain the original parent, project and sibling order.

## NX-068 — Implement atomic recurrence and reconnect planner

Phase: **P5** · Lane: **native**
Dependencies: NX-067
Reserved resources: backend-mutations, native-storage, native-app

Implementation steps:

1. Persist recurrence rules, timezone and occurrence identities. Share atomic occurrence completion across window and intents. Reconnect planner and Mac commands and retire superseded runtime paths.

Acceptance checklist:

- [ ] Verify weekly, month-end and DST cases, retries, relaunch and concurrent clients produce the same dates and one successor.
- [ ] Cover scheduled and completion anchors, DST gaps and folds, reopening and future occurrence edits under a documented policy. Distinguish unlinked legacy imports.

## NX-069 — Verify iOS import and remaining assistant modes

Phase: **P5** · Lane: **integration**
Dependencies: NX-065, NX-068
Reserved resources: native-app, connectors

Implementation steps:

1. Extend real folder selection and resumable import to iOS. Exercise Muse and Gemini separately and verify device Shortcuts and each advertised scheduling mode.

Acceptance checklist:

- [ ] Record installation, consent, invocation, receipt, native observations and revocation per provider. Record locked-device behavior and exclude unsupported claims.
- [ ] Record subscription, hardware and OS limits for each advertised mode, including approval, background execution and locked-device observations.

## NX-070 — Profile representative stores and verify release candidate

Phase: **P5** · Lane: **integration**
Dependencies: NX-068, NX-069
Reserved resources: native-storage, operations, ci

Implementation steps:

1. Profile SQLite open, read, stage, save and sync on representative fixtures. Optimize measured bottlenecks and run full integrity, native, recovery and rollback suites.

Acceptance checklist:

- [ ] Retain comparable timings, fixture identities and integrity results. Record all suite results at the integrated candidate SHA for release review.
- [ ] Include a realistically sized imported workspace and a large pending queue. Compare query counts and launch, edit and sync durations on identical fixtures before and after optimization.

## NX-071 — Define the Inbox pilot promise

Phase: **P5** · Lane: **product**
Dependencies: NX-005
Reserved resources: pilot-surface

Implementation steps:

1. Publish a product-owned matrix of capture, edit, complete, reopen, reviewed delete, offline use and assistant authorization across Mac, iOS, App Intents and ChatGPT.

Acceptance checklist:

- [ ] Mark each cell supported, unavailable or awaiting verification. Link every supported cell to an executable check and specify the visible behavior for unavailable actions.
- [ ] Decide pending edits, same-field conflicts, routine assistant edits, owner field protection and deletion review policy for nonrecurring Inbox tasks.

## NX-072 — Prove one protected-title edit through REST and MCP

Phase: **P5** · Lane: **backend**
Dependencies: NX-071, NX-012, NX-014
Reserved resources: backend-mutations, wire-contract

Implementation steps:

1. Use the same transactional command service for a protected-title edit through both adapters. Run against disposable PostgreSQL and fail the test if its database prerequisite is missing.

Acceptance checklist:

- [ ] Using equivalent principals and grants, compare the review decision and verify that authorized replay returns the original receipt. Approve the proposal and assert one durable edit and one corresponding change event.
- [ ] Decode fresh canonical handler response bytes using production Swift. Retain failing-before and passing-after results with database assertions at the tested commits.

## NX-073 — Reconcile the canonical title after interruption

Phase: **P5** · Lane: **native**
Dependencies: NX-072, NX-022
Reserved resources: native-sync-engine

Implementation steps:

1. Use the production sync engine and transport with the PostgreSQL-backed handler to change title A at revision 1 to B. Reopen the store after each interruption and sync a second client.

Acceptance checklist:

- [ ] Before send, recover B as pending with the original request bytes and mutation ID. After server commit and lost response, replay returns the original receipt with one task and one edit event.
- [ ] After receipt, A never appears confirmed at revision 2. After canonical application and before cursor persistence, replay the page harmlessly. Both clients show the canonical B at the server revision, remain editable and advance their cursors.

## NX-074 — Rehearse server recovery and native replay

Phase: **P5** · Lane: **operations**
Dependencies: NX-063, NX-051
Reserved resources: operations

Implementation steps:

1. Set recovery time and acceptable data-loss targets before a disposable rehearsal. Record an independent observer and a pre-incident ledger.

Acceptance checklist:

- [ ] Recover a post-backup acknowledged write from server backup/logs and separately replay an uncertain write from the restarted native client with its original ID and bytes. Compare identities, payload hashes, revisions, receipts, events and history. Record measured recovery time and gap.
- [ ] After restore, a client detects the history gap, resyncs to a coherent snapshot, preserves an outstanding draft and cannot resurrect a deletion.
- [ ] Retain separate observations for recovery, delivery of a test alert through an approved route, and spend controls. Identify costs that can only be monitored.

## NX-075 — Capture the public assistant launch baseline

Phase: **P5** · Lane: **integration**
Dependencies: NX-030
Reserved resources: connectors, operations
PRD package: PUB-00

Implementation steps:

1. Confirm main, live coordination, unpublished work and the hosted handoff. Inspect the deployed gateway, migration selection, OAuth client bindings, consent pages and recovery coverage.
2. Extend the existing capability matrix with scenario, surface, source and configuration revisions, local and live results, evidence, reviewer and blocker.

Acceptance checklist:

- [ ] Record verified observations and evidence gaps for ChatGPT, Gemini, Muse and Claude. Reuse NX-032, NX-033, NX-050, NX-051, NX-052, NX-053, NX-065 and NX-074 evidence without changing their acceptance.
- [ ] Record the owner of shared hosted changes and any unresolved handoff before hosted configuration changes.

## NX-076 — Confirm assistant directory requirements and publisher eligibility

Phase: **P5** · Lane: **product**
Dependencies: none
Reserved resources: release
PRD package: PUB-01

Implementation steps:

1. Inspect each provider's official guidance and the account-specific portal. Record access, identity requirements, reviewer requirements, supported onboarding, costs and whether submission can trigger publication.

Acceptance checklist:

- [ ] Record verified eligibility or a concrete blocker for each provider. Keep independent portal and submission status for all four providers.

## NX-077 — Verify the Google domain and endpoint path

Phase: **P5** · Lane: **backend**
Dependencies: NX-030
Reserved resources: mcp-core, backend-auth, operations
PRD package: PUB-02

Implementation steps:

1. Check whether the intended host serves Google's required root verification resource. If it cannot, specify the smallest controlled-domain option and obtain approval before spending.

Acceptance checklist:

- [ ] Record the verification and compatibility decision with evidence for existing discovery, token audiences and grants during any transition.

## NX-078 — Validate independent reviewer access

Phase: **P5** · Lane: **backend**
Dependencies: NX-076, NX-011
Reserved resources: backend-auth, connectors
PRD package: PUB-03

Implementation steps:

1. Confirm acceptable review sign-in per provider. If Apple-only sign-in is insufficient, design and independently review a supported disposable identity that uses the normal authorization pipeline.
2. Seed review data and document private reviewer instructions, reset, credential rotation and expiry.

Acceptance checklist:

- [ ] Reviewers for all four providers can independently connect, test writes and reset the scenario without access to owner credentials or production data.

## NX-079 — Complete the live Muse Inbox integration

Phase: **P5** · Lane: **connectors**
Dependencies: NX-032
Reserved resources: muse-connector, connectors
PRD package: PUB-04

Implementation steps:

1. Trace the installed connector from fresh consent through token exchange, secure credential binding, MCP initialization and the first Inbox call. Use the existing registered client and one controlled fresh attempt if needed.
2. Record sanitized timestamps and request correlation. If credential retrieval still fails, record the blocking stage and prepare a platform report for owner review.

Acceptance checklist:

- [ ] Observe real Muse list, get, create, rename and native delivery. Record retry, actual refresh, scoped revocation and fresh reconnect evidence using the live registration.
- [ ] Keep hosted setup, real invocation, lifecycle and second-user evidence independently traceable.

## NX-080 — Implement and verify the consumer Claude integration

Phase: **P5** · Lane: **connectors**
Dependencies: NX-030, NX-092
Reserved resources: mcp-core, backend-auth, backend-schema, connectors
PRD package: PUB-05

Implementation steps:

1. Verify the consumer client's callback, registration and MCP negotiation. Extend the existing registry, consent gateway, four Inbox tools, constraints, browser flows and deployment packaging where required.
2. Use additive migrations where needed. Favor supported preregistration for the pilot and choose public registration based on verified directory requirements.

Acceptance checklist:

- [ ] Focused OAuth, MCP, browser and PostgreSQL tests cover Claude and existing providers.
- [ ] Observe real consumer Claude list, get, create, rename and native delivery, then verify refresh, revoke and reconnect on the actual client.

## NX-081 — Harden assistant access management and lifecycle isolation

Phase: **P5** · Lane: **integration**
Dependencies: NX-050, NX-092
Reserved resources: backend-auth, connectors, integration-tests
PRD package: PUB-06

Implementation steps:

1. Show all provider grants accurately. Handle bounded listings, partial OAuth cleanup, lost responses, stale management pages and fresh approval through the existing consent and revoke flows.
2. Check scope, client and session binding across the gateway. Verify revocation of old credentials across reconnect, and document handling of requests already in flight.

Acceptance checklist:

- [ ] Exercise isolation for list, get, write, guessed IDs and pagination across two accounts and multiple grants. Verify provider and callback binding, revision conflicts, protected proposals and retry safety.
- [ ] Verify revoke and reconnect in each available real client, including actual provider refresh, remaining providers staying connected and safe handling of cleanup or session errors. Retain per-provider evidence.

## NX-082 — Verify second-user onboarding and native delivery

Phase: **P5** · Lane: **quality**
Dependencies: NX-079, NX-080, NX-081, NX-083, NX-063
Reserved resources: native-app, pilot, integration-tests
PRD package: PUB-07

Implementation steps:

1. Run written onboarding with at least two non-owner testers per provider. Exercise account provisioning, empty Inbox, web and native Apple identity, and account switching.
2. Check foreground, reopen, offline recovery, sign-out semantics and cached task and widget isolation through the normal Release app path.

Acceptance checklist:

- [ ] Record real connection, read, create, rename, revision and native delivery for each provider. Capture actual results and any manual native checks allowed by the existing automation waiver.
- [ ] Record usable recovery and disconnect instructions and verify no tester needs a developer credential or administrator intervention.

## NX-083 — Prepare the public site, connection UX and launch materials

Phase: **P5** · Lane: **product**
Dependencies: NX-030
Reserved resources: public-site, connectors
PRD package: PUB-08

Implementation steps:

1. Update the existing site, connection hub, consent and support surfaces with accurate Next branding, capability descriptions, per-provider status, examples and real screenshots. Preserve useful links and distinguish current App Store behavior from V2 where needed.
2. Trace account, task, consent, token and log data flows and verify actual retention, export and deletion behavior. Draft accurate privacy and terms copy for Harsha's approval.

Acceptance checklist:

- [ ] Verify 320px and desktop layouts, keyboard access, contrast and clear loading, failure, expired, denied and cleanup states.
- [ ] Public instructions, screenshots, permission language and policy describe supported behavior, including what disconnect and native sign-out do and how assistant-held copies are handled.

## NX-084 — Verify assistant operations, recovery and performance

Phase: **P5** · Lane: **operations**
Dependencies: NX-051
Reserved resources: operations, ci
PRD package: PUB-09

Implementation steps:

1. Reuse the deployment and recovery path. Verify the populated forward upgrade from the current hosted migration baseline and retain prior gateway and configuration for rollback.
2. Verify restore coverage, provider disablement, rate and load limits, monitored headroom and sanitized diagnostics. Document support and incident response.

Acceptance checklist:

- [ ] Retain measured recovery evidence and disclose coverage limits for Auth, task data, roles, Storage and Edge configuration. Reuse NX-074 results where applicable.
- [ ] Capture gateway, assistant and native latency separately, including p95 gateway read and write times and foreground native delivery against the PRD targets. Verify valid existing grants through upgrade.

## NX-085 — Prepare and submit the ChatGPT listing

Phase: **P5** · Lane: **connectors**
Dependencies: NX-076, NX-031
Reserved resources: chatgpt-connector
PRD package: PUB-10

Implementation steps:

1. Use the remote MCP submission path. Verify the production-intended callback, publisher identity, tool scan, reviewer instructions and exact supported surfaces.

Acceptance checklist:

- [ ] Retain final materials, real client evidence and independent reviewer access for ChatGPT. After applicable authorization, record the submission identifier and directory status.

## NX-086 — Prepare and submit the Gemini listing

Phase: **P5** · Lane: **connectors**
Dependencies: NX-076, NX-077, NX-033
Reserved resources: gemini-connector
PRD package: PUB-11

Implementation steps:

1. Use the Connected Console app and its exact callback set. Complete domain verification, seeded reviewer access, eligible testers and the tool snapshot without replacing the personal pilot configuration.

Acceptance checklist:

- [ ] Retain the Console app's real client evidence, frozen tool snapshot and final materials. After applicable authorization, record the submission identifier and directory status.

## NX-087 — Prepare and submit the Muse listing

Phase: **P5** · Lane: **connectors**
Dependencies: NX-076, NX-079
Reserved resources: muse-connector
PRD package: PUB-12

Implementation steps:

1. Confirm whether the reviewed connector's client and runtime differ from the custom pilot. Prepare the required materials, dedicated test account and tool classifications.

Acceptance checklist:

- [ ] Verify the submitted configuration's real tool and native flow, refresh, scoped revocation, reconnect and second-user isolation. After applicable authorization, record the submission identifier and directory status.

## NX-088 — Prepare and submit the Claude listing

Phase: **P5** · Lane: **connectors**
Dependencies: NX-076, NX-080
Reserved resources: claude-connector
PRD package: PUB-13

Implementation steps:

1. Verify publisher eligibility and the directory configuration for one remote MCP connector. Prepare accurate metadata and independent reviewer sign-in without distributing a developer secret to end users.

Acceptance checklist:

- [ ] Retain the reviewed package and real inference-time connector evidence in consumer Claude. After applicable authorization, record the submission identifier and directory status.

## NX-089 — Run independent assistant release review and soak

Phase: **P5** · Lane: **quality**
Dependencies: NX-075, NX-078, NX-079, NX-080, NX-081, NX-082, NX-083, NX-084
Reserved resources: integration-tests, release, native-app
PRD package: PUB-14

Implementation steps:

1. Have a separate reviewer verify the exact candidate source, config, test and native evidence against the launch matrix. Verify authenticated ChatGPT and Gemini regression reads and changed provider behavior after deployment.
2. Run the final candidate for at least 48 hours and retain evidence of actual provider-initiated refresh for each assistant.

Acceptance checklist:

- [ ] Pass real consumer read, create, rename and native delivery, two consecutive complete reconnects per provider including a fresh browser session, and second-user isolation on the final candidate.
- [ ] Record no unresolved release-blocking incident and zero observed cross-account disclosures, silent reactivations or duplicate effects in the acceptance matrix.

## NX-090 — Coordinate publication of all four assistant listings

Phase: **P5** · Lane: **product**
Dependencies: NX-085, NX-086, NX-087, NX-088, NX-089
Reserved resources: release, public-site
PRD package: PUB-15

Implementation steps:

1. Confirm all four directory approvals and publication behavior. Prepare the reviewed announcement and seek Harsha's publication authorization. Bring any proposed delay or narrower beta to Harsha for an explicit decision.

Acceptance checklist:

- [ ] Record a working published directory link and real install evidence for each provider, including a second user through the actual listed configuration. Verify public copy against the released tools.

## NX-091 — Monitor the first week of public assistant use

Phase: **P5** · Lane: **operations**
Dependencies: NX-090
Reserved resources: operations
PRD package: PUB-16

Implementation steps:

1. Review connector errors, support cases, rate and spend pressure, and real latency after launch. Record incidents and resolve narrowly scoped regressions.

Acceptance checklist:

- [ ] Retain a seven-day outcome with measured trends, incidents, fixes and outstanding follow-ups.

## NX-092 — Enforce Inbox-only provider grants at consent

Phase: **P5** · Lane: **backend**
Dependencies: NX-011, NX-030
Reserved resources: backend-auth, mcp-core
PRD package: PUB-06

Implementation steps:

1. Use one explicit server-side rule for the exact Inbox read and routine-write grant for applicable providers. Apply it to Gemini and Muse, and reuse it when adding Claude. Preserve ChatGPT's existing consent capabilities.
2. Review deployed historical grants before applying policy to existing records.

Acceptance checklist:

- [ ] PostgreSQL-backed consent tests verify that project scope, omitted Inbox access and capabilities outside the exact set are rejected before a connection or receipt is created.
- [ ] Tests retain normal four-tool consent for supported Inbox-only providers and existing ChatGPT behavior.
