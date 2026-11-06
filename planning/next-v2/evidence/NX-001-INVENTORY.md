# NX-001 — V1 migration inventory

Inspected the current V1 implementation from main after the planning merge. This is source characterization and import requirements, not a frozen V2 schema. Synthetic fixtures live in `dev-vault-fixtures/next-v2-baseline/`.

## Persisted task fields and interpretation

| V1 field / evidence | Current representation | Migration requirement |
|---|---|---|
| Identity | `TaskItem.stableID` from HTML id marker; fallback `sourceFileURL.path#lineNumber` | Allocate deterministic V2 identity from import source mapping; duplicate V1 IDs cannot be a unique database key |
| Description | Original `rawLine` plus metadata-stripped `displayDescription` | Preserve original line and unknown syntax as import evidence; keep rich text and source references |
| Source position | File URL, zero-based line, SHA-256 line hash, modification time | Retain in import manifest, remove from runtime identity and UI contract |
| Project | Route title, optional note URL and ledger URL; General flag | Preserve title/association and orphan-ledger cases; generate explicit project IDs |
| Completion | Checkbox truth, explicit status, effective status, mismatch warnings | Checkbox determines completion even when status disagrees; retain disagreement for reconciliation |
| Schedule | `[date: yyyy-MM-dd]`, `[time: HH:mm-HH:mm]`, parsed interval | Separate scheduled work sessions from due values; retain local-time semantics |
| Deadline | `[deadline: yyyy-MM-dd]` | Keep date-only deadline distinct from scheduled date or an instant |
| Timezone | `[timezone: IANA name]` | Preserve timezone separately; parser rejects invalid DST starts |
| Effort | `[estimate: 1h30m]`, `[spent: 15m]` become seconds | Preserve estimate and actual spent; V1 rejects minute components >=60, including `90m` |
| Priority | P1 through P4 | Preserve original rank and absence |
| Rollover | Boolean/count rolled token | Preserve history hint; do not silently execute rollover during import |
| Recurrence | Daily/weekly/monthly/yearly, scheduled/completion anchor, completed-at timestamp | Model series/occurrences explicitly later; preserve completed occurrence evidence and anchor |
| Hierarchy | Indentation linked per source file by `TaskHierarchyBuilder` | Preserve parent and child order with remapped IDs; duplicate identity needs repair before linking |
| Tags and links | ASCII hashtag regex, Markdown HTTP(S) links | Preserve parsed values plus raw non-ASCII/unsupported forms; no silent stripping |
| Warnings | Invalid date/time/priority/effort/timezone/completion metadata | Report exceptions and keep source bytes even when parsed value is nil |

Production parsing is `Next/Next/Core/Extensions/String+TaskMetadata.swift`; task models and hierarchy linking are in `Next/Next/Core/Vault/VaultSupportModels.swift`. Project notes/frontmatter are separate documents parsed by `ProjectFrontmatterParser` and route discovery; they are not task descriptions.

## Persistence entry points to replace or isolate

| Entry point | Current authority / effect | V2 boundary implication |
|---|---|---|
| `WorkspaceStore` → `TaskMutationService` | UI create/edit/complete/schedule/priority/effort/delete/move/reorder, approved AI insertion, batch scheduling | Route through one repository/domain mutation contract |
| `TaskMutationService.completeRecurringTask` | Archives/completes current occurrence and advances recurrence through a multi-file transaction | Preserve occurrence history and atomicity; do not reduce to one task status update |
| `TaskMutationService.appendAIContext` / project color | Appends to project note; rewrites note frontmatter with expected-contents conflict check | Include project/note data and provenance in migration |
| `WorkspaceStore` project operations / seed sample | Calls project create/rename/delete, ensures vault files, appends walkthrough seed tasks | Disable legacy writers at cutover, including sample seeding |
| App Intents `CreateTaskIntent`, `AddTaskIntent` | `NextCore.TaskWriter` → `VaultTaskLedgerAdapter` → `BackgroundVaultWorker.appendLine` | Alternate writer must use the same V2 authority and IDs |
| `ToggleTaskIntent` | Resolves bookmark, reads task, directly writes line mutation through worker | Alternate completion writer needs revision/conflict semantics |
| Quick-add and batch-schedule intents | Notify/route to app mutation handling; task queries still resolve vault | Move both read and write entry points to repository |
| `BackgroundVaultWorker` | Coordinates/security-scopes reads/writes, appends/deletes/overwrites, batch transactions, creates/renames/deletes project files, ensures vault structure | Remove runtime filesystem dependency after import; keep a dedicated read-only legacy reader |
| `BackgroundVaultWorker.loadSnapshotAndParse` | Sanitizes missing/duplicate IDs per file, repairs metadata/status, transfers note checkboxes to General, executes overdue rollover | **Not a read-only importer.** Never invoke on original migration input |
| `VaultWriter` / `VaultTransactionJournalStore` | SHA-conflict-safe atomic line/transaction writes, journals and recovery/rollback | Replace with database transactions and durable outbox; include interrupted transaction recovery in later importer tests |
| `TaskTextEditorEngine` / `TaskCheckOffEngine` | Older atomic direct-file editors with expected-line hash checks; no app call sites found in source scan | Track as retained legacy helpers and test APIs, not proof all writes use TaskMutationService |
| `AppWidgetSnapshotCoordinator` / NextCore widget store | Writes shared app-group JSON projection and reloads widget timelines | Rebuild projection from V2 repository; hosted baseline redirects default snapshots to a process-unique temporary file |
| AI conversation store / audit ledger | Preferences-backed conversation history with legacy migration; append-only audit file | Separate from ledger task authority; preserve privacy/provenance and decide retention later |
| Bookmark storage/resolver, app-group migration, credential migration | Persist/restore user vault selection and move provider credentials on app startup | Hosted tests skip migrations and restore; production behavior retained |

The source scan includes direct `.write`, `createFile`, `removeItem`, transaction, worker and intent call sites under `Next/Next/Core`, plus `NextCore.TaskWriter`. `MarkdownFileSystemEngine` transforms bytes but does not perform I/O. `GetTasksForTodayIntent` and entity queries are read-only alternate readers that also need the repository boundary.

## Fixture reconciliation contract

- Four task ledgers: General (6), Alpha (4), Beta (1), Orphan (1), totaling **12 parseable ledger task rows**.
- One additional checkbox is embedded in Alpha notes; it must be preserved/reported independently. A truncated checkbox and an interrupted `.tmp` file are recoverable exceptions, not silently discarded work.
- The same stable ID appears in three rows, both within General and across Beta. The missing-ID Unicode row retains the path/line fallback only as V1 evidence.
- Source hashes cover every fixture document and interrupted write. Tests parse twice using production code, verify per-file counts, raw line/hash, identity evidence, fields, hierarchy and recurrence, then verify every original source hash remains unchanged.
- These are parser-characterization/reconciliation inputs. No V2 importer, repeat-import deduplication implementation, server, sync protocol or production cutover is claimed complete.

## Native test isolation

Hosted tests are detected by `XCTestConfigurationFilePath`. App initialization skips credential/bookmark migrations; app scenes and startup tasks skip normal workspace launch. Default bookmark services use a process-unique test suite, with no real app-group/standard fallback. Explicitly injected defaults suites do not read/write legacy standard defaults. Default widget projections use a process-unique temporary file in hosted tests while retaining read/build/write logic; system widget timeline reloads are skipped. A pre-existing test that removed the real standard bookmark now uses a UUID suite.

Default conversation storage uses a fresh hosted-test suite, avoiding legacy personal-history migration in view-construction tests. Default AI audit writes use a temporary hosted path. Explicitly injected stores remain active. Normal launches keep existing app-group/legacy fallback behavior. Tests that explicitly inject synthetic suites/resolvers remain able to exercise real bookmark and vault code. The baseline uses unsigned local build products and never launches an installed user's Next application.

## Additional observed compatibility risks

- Recurring completion appends a new random UUID occurrence without a persisted series link; migration must not invent series relationships from similar titles alone.
- Missing/duplicate-ID sanitation uses random UUIDs. V2 repeat-import mapping must not invoke that behavior on source input or treat it as deterministic identity allocation.
- Start-only schedule times default to 60 minutes capped at 24:00; same-day end 24:00 is supported, overnight intervals are not. Optional timezone and DST-gap validation affect whether the parsed window exists.
- Existing E2EUpgradesTests adds a test-module TaskItem.tags extension interpreting [tag:] tokens, shadowing the production hashtag accessor in test expressions. The new fixture baseline calls production resolvedTags() directly so it measures actual parser output. Existing mock-heavy tests are not treated as native end-to-end proof.
