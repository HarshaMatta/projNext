# Next V2 implementation plan

Status: proposed delivery baseline; implementation has not started. Prepared 2026-11-03 against main `6498bba6525510feb9df7dc688181e08958617f4`.

## Outcome and product goals

Next becomes the reliable place where a person's tasks, work commitments, and scheduling decisions accumulate. People can edit their work in Next or through an authorized assistant. Next preserves identity, provenance, corrections, and history across those entry points.

This is an application and integration layer, not training a foundation model. A model API does not automatically expose a person's consumer assistant memory, conversations, or connected accounts. Every source and permitted action needs an explicit supported integration.

| Goal | Proof required before release |
|---|---|
| Structured task storage replaces Markdown runtime storage | Core task flows, widgets, intents, recurrence and scheduling operate with the legacy vault unavailable |
| Existing users can move without losing work | Import preview, deterministic identity mapping, exception report, verified backup and repeat-import tests |
| Multiple writers do not silently overwrite one another | Concurrent revision-conflict, idempotency, offline replay and deletion-resurrection tests pass |
| Assistants can contribute useful tasks | At least one tested assistant can read scoped context and submit a deduplicated task or proposal with a receipt |
| Automation is understandable | Scheduled runs show success, partial success, missed execution and errors; source evidence is visible |
| People retain control | A correction remains authoritative; destructive/high-impact proposals follow the agreed approval policy |
| A team can build in parallel | Every active work package has an owner, lease, branch, next action and append-only progress evidence |

Success measures for the pilot: import reconciliation count, rejected/conflicting writes, duplicate creation rate, proposal acceptance/correction rate, run completion rate, and sync recovery time. Set numerical targets in NX-005/NX-052 before assessing the pilot. A runnable connector demo alone is not launch readiness.

## Scope and deliberate boundaries

Keep and adapt the native SwiftUI experience, domain behavior, scheduling/solver work and proposal review where viable. Replace persistence through a repository boundary. Avoid rewriting the whole interface merely because storage changes.

V2 includes tasks, projects, notes/descriptions, due dates, scheduled intervals, recurrence, completion, source references, change history, offline edits and assistant updates. Markdown remains acceptable inside rich-text descriptions and as an optional import/export format. It is no longer the authoritative database or a required intermediate write step.

Canvas/LMS ingestion, iCalendar interoperability, more content sources and a web client are later scope unless the initial provider experiments prove they are essential. Calendar events and tasks are distinct objects; an ICS feed alone does not provide a reliable bidirectional task protocol. Do not add these features to the release critical path without changing the catalog and gates.

No promise of universal access to all chats, model memory, or consumer connectors. No assumption that a paid consumer subscription includes API calls. No requirement to launch ChatGPT, Muse, Gemini and Apple support at once.

## Architecture to validate in P0

Recommended baseline: hosted relational authority, a native local database/cache plus durable outbox, and a single versioned mutation service. PostgreSQL and SQLite are initial candidates; NX-005 records the final choices, deployment, Swift persistence adapter, identity provider and operational constraints.

All inbound paths use the same authorization and domain rules: native sync, interactive assistant tools, provider callbacks and scheduled workers. Adapters translate transport only. They must not write directly into storage or invent separate task identity rules.

| Boundary | Responsibility |
|---|---|
| Domain contract | Stable IDs, schemas, recurrence and time semantics, ownership, validation |
| Native repository | Local reads, durable local edits, pending/conflict status, rollback visibility |
| Mutation service | Scoped authorization, validation, idempotency, expected revision, atomic receipt |
| Sync service | Ordered changes/cursors, tombstones, pagination, recovery after cursor expiry |
| Proposal service | Source evidence, user review, accepted/rejected/corrected state |
| Connector adapters | Explicit tools and supported context, account consent, error translation |
| Run service | Schedules, run IDs, retries, partial success and source health |

### Data contract

Define these records before parallel implementations diverge:

- `Task`: opaque stable ID, owner/workspace, project, title, description, status, priority, due value, scheduled start/end, timezone semantics, revision, created/updated timestamps and deletion tombstone.
- `Project`: stable identity and membership/ownership. Preserve project associations through migration.
- `RecurrenceRule` and occurrence identity: separate series from occurrences; preserve completion of one occurrence and exceptions without duplicating a whole series.
- `SourceReference`: provider, external account/source ID, external item ID, URL where available, observed time and dedupe key. Avoid storing unnecessary conversation content.
- `Proposal`: proposed mutation, base task revision, source evidence, originating actor/run, approval state and user correction.
- `MutationReceipt`/`ChangeEvent`: mutation ID, actor, entity ID, before/after revision, outcome and sequence. Durable idempotency scope includes user and operation; payload mismatch for a reused key is an error.
- `SyncCursor`/`OutboxEntry`: acknowledged position, stable client mutation ID, pending operation and retry/conflict state. Do not regenerate mutation IDs on retry.
- `Connection`/`Run`: granted scope, provider/account identity, health, last cursor, scheduled occurrence key, run outcome and counts. Store secrets in managed credential storage, not task records.

Store instants separately from date-only deadlines. Define timezone changes, DST folds/gaps, all-day dates, recurrence expansion limits, task deletion and source deletion semantics. A task source disappearing must not silently erase user-owned work.

### API contract

NX-005 specifies request/response schemas and fixtures. Minimum operations: list/get tasks, create task, update with expected revision, complete/reopen, delete with tombstone, submit/review proposal, list incremental changes, and report run outcome. Tools may expose narrower subsets.

Each mutation returns the resulting revision and durable receipt. Validate authorization for every object reference. On a stale revision, return a structured conflict with current state; do not silently use last-write-wins for status, dates or user corrections. Freeze permission scopes and approval rules in a reviewed decision.

Make a single logical mutation and its receipt/change event atomic. Enforce uniqueness for idempotency/source keys in the database. Handle retries after server commit but before the client sees the response. Define bulk partial success explicitly rather than treating an entire batch as successful.

### Integration and automation direction

Favor assistants pushing through a Next API/tool interface where supported. Next-owned jobs can invoke supported model APIs with context Next is authorized to supply. Neither pattern implies access to the assistant's entire private history.

Use a provider capability matrix with dated live experiments. Interactive task submission and unattended writes are separate acceptance tests. Require confirmation when the provider or Next's policy requires it. A provider that only supports interactive actions may ship as interactive-only.

For three daily updates, choose one schedule owner per integration. If Next owns the schedule, persist the user's timezone, three chosen local times, occurrence IDs, retry limits and missed-run policy. If a provider owns it, reconcile receipts and show missed runs without pretending Next can force that provider to execute. Do not run two schedules that produce the same work.

## Delivery phases and gates

The detailed steps, resource reservations and checkboxes are in [TASKS.md](TASKS.md). [tasks.json](tasks.json) is the dependency catalog used by the coordinator.

| Phase | Tasks | Goal | Exit gate |
|---|---|---|---|
| P0: establish contracts | NX-000–006 | Review plan, baseline app, test provider feasibility, agree schema/auth/sync and CI | Baseline documented; contracts reviewed; unsupported provider assumptions explicitly excluded |
| P1: structured backend | NX-010–014 | Build relational authority, identity, mutations, sync and proposals | Cross-user access tests, retry/replay tests and revision conflict tests pass |
| P2: native migration | NX-020–026 | Local DB, importer, outbox, UI, recurrence, widgets/intents, removal of runtime vault | Native workflows run without the vault; migration reconciliation and offline tests pass |
| P3: assistant entry points | NX-030–034 | Shared MCP adapter and tested provider integrations | At least one end-to-end supported connector; each provider labeled by verified capability |
| P4: automation and review | NX-040–043 | Durable runs, provider scheduling, review/correction UX | Three configured daily windows reconcile without duplicate writes; failures and corrections visible |
| P5: pilot and release | NX-050–053 | Integrity matrix, operations/recovery, closed pilot and rollout | Critical defects resolved; restore demonstrated; pilot metrics accepted; rollback rehearsed |

Phases overlap where dependencies allow. Phase labels alone do not authorize work. The live `status` command identifies tasks whose prerequisites are actually accepted.

### First parallel wave after NX-000

NX-001 native baseline, NX-002 ChatGPT spike, NX-003 Muse spike and NX-004 Gemini/Apple spike can proceed independently. NX-005 contracts follows the baseline; NX-006 establishes meaningful CI from the verified build. Do not wait for every provider to finish before reviewing the core contract, but update the contract before adapters rely on a conflicting assumption.

### Second wave

With NX-005 accepted, backend schema/auth and the native repository can proceed together against agreed fixtures. Review shared schema changes as contract changes. The native outbox waits for the sync protocol; UI conversion can use the repository without waiting for every connector.

### Critical release path

One supported assistant plus safe native migration, durable sync, run visibility, review UX and operational recovery is enough for the first pilot. Current catalog uses ChatGPT for that initial path. If its spike fails, record a scope decision and change dependencies before moving work forward; do not mark an unsupported integration done. Muse, Gemini and Apple can remain explicitly blocked or beta without claiming universal support.

## Migration and cutover

1. Capture synthetic fixtures and current field mappings. Include duplicate IDs, malformed fields, Unicode, missing projects, recurrence exceptions, partial writes and repeated imports.
2. Read legacy vaults without modifying them. Produce an import manifest with source identity, parser version, record counts, normalization decisions, errors and deterministic source-to-new-ID mapping.
3. Let users preview counts and conflicts. Preserve unparsed content and make exceptions actionable. Never silently discard a file or duplicate-ID record.
4. Import transactionally or in resumable verified batches. Re-running an import must not duplicate records. Record an import session ID and per-record outcomes.
5. Compare source/import totals and critical field values. Keep original data and a tested backup until the retention decision is accepted.
6. Switch the native repository to V2; disable legacy writers and observer-driven reimports. Avoid indefinite bidirectional Markdown/DB dual-write.
7. Verify widgets, intents, background operations, scheduling and recurrence against the same repository. Launch with the old vault disconnected.
8. Roll out to a closed cohort. Rollback must preserve all post-cutover edits. Never revert to an old vault snapshot and pretend new writes survived; use a safe read-only/feature-disabled mode or a verified reverse migration.

## Validation matrix

| Area | Required meaningful tests |
|---|---|
| Identity and scope | Cross-user IDs, expired/revoked credentials, denied scopes, unauthorized project references |
| Mutation integrity | Concurrent update, duplicate key/same payload, duplicate key/different payload, timeout after commit, delete/reopen race |
| Sync | Offline edits, interrupted replay, out-of-order delivery, pagination boundary, cursor expiry, tombstone retention, reconnect after deletion |
| Migration | Duplicate identities, malformed input, recurrence, non-ASCII text, import interruption/resume, no source mutation, reconciliation report |
| Native behavior | Create/edit/complete/reopen; project moves; date-only and timezone handling; widgets and intents; recurrence exceptions |
| Connectors | Narrow context, permission denial, malformed model output, stale revision, replayed call, unavailable provider, revoked connection |
| Automation | DST/timezone changes, missed windows, overlap, partial failure, bounded retries, duplicate callbacks, explicit approval-needed state |
| Operations | Backup restore, credential rotation/revocation, export/deletion, rollback with post-cutover data, redacted observability |

Use real native builds on a Mac with the recorded Xcode version. Do not substitute placeholder tests or coordinator unit tests for app E2E evidence. Backend contract tests and synthetic fixtures should run independently of Apple tooling. CI never uses personal vaults or production credentials.

## Release checklist

- [ ] NX-052 pilot criteria and observed metrics are accepted.
- [ ] Every required task has a reviewed evidence record and integrated commit.
- [ ] Provider claims match the dated capability matrix; unsupported modes are disabled/labeled.
- [ ] Runtime Markdown dependency removal is demonstrated, not inferred from a new database class.
- [ ] Restore and rollback rehearsals preserve edits after cutover.
- [ ] No critical unresolved integrity, authorization or migration defects.
- [ ] Known limitations, support owner and recovery runbook are recorded.
- [ ] A human release owner authorizes rollout. Agent task acceptance is not deployment authorization.

## Progress and change control

Daily: inspect ready tasks, expired claims, blocked work, in-review age and evidence. At phase gates: review contract changes, integration results and critical path. Keep iteration scope small enough for a bounded PR; add child task IDs through catalog reconciliation if a package becomes too broad.

The shared state is a cooperative coordination mechanism, not an enforcement boundary against someone directly editing Git refs. Protect the coordination branch from force pushes/deletion where repository settings permit. Keep canonical status out of independently edited Markdown tables. Read [WORKING_AGREEMENT.md](WORKING_AGREEMENT.md) before starting work.
