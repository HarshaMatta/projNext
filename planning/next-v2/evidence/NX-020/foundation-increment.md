> Historical partial foundation evidence. Superseded by [current acceptance record](../NX-020.md).

# NX-020 — Native repository foundation (partial)

Status: local foundation increment validated and ready for independent review. **NX-020 remains incomplete** because the existing app still uses V1 persistence. This increment adds canonical ingestion evidence, a forward SQLite migration and pure projections; it does not integrate the app.

## Preserved implementation

The implementation is source commit `86a54c22c3eb28aee6b8f7ee456d01f5ea078d10`, preserved from the prior worker without rewriting. The source checkout was clean for both validation commands. The follow-up commit updates evidence only. Configured role/model: native / gpt-6.1-sol; actual runtime model: unknown. The expired claim was taken over with actor `native-sol-v2` before resuming validation.

`Next/NextStorage` retains its independent Foundation-only NextDomain and GRDB-backed NextStorage targets, GRDB **7.12.0** at `92a554cd0d5e8d67cb18993c6054e73fe42c066c`, and declared iOS18/macOS15 minimums. NextCore/widget consumers gain no GRDB dependency.

Schema v2 adds `next_outbox_affected` with an outbox foreign key/cascade, identity-registry foreign key, composite primary key and entity index. The migration decodes historical affected IDs to backfill associations inside the migration transaction without rewriting persisted outbox payloads or queued request bytes. Normal writes maintain associations; loads reject mismatches. Account/workspace binding is checked before migration.

Pure task projections sort by sortKey then stable ID and expose visible drafts and pending/conflict state. Schedule projections retain task deadlines independently of session intervals; unresolved legacy local wall clocks remain explicit and session IDs remain stable after interval changes. Memory and SQLite use the same domain reducer and produce equal projections, including after reopen.

## Validation at the exact source commit

Environment: macOS27.0.1 (26A434), Xcode27.1 (27A9275), Apple Swift6.4, iOS Simulator SDK27.1. Both required native checks were available and passed; no required Xcode/Mac check was unavailable.

From the repository root:

```bash
rtk proxy swift test --package-path Next/NextStorage --scratch-path /private/tmp/next-v2-storage-build
```

**Exit0; 12 Swift Testing tests passed**, retaining the original five tests. Two parameterized tests each run memory/SQLite cases. The XCTest compatibility runner reports0 tests; the Swift Testing result is the actual nonempty suite. [Compressed test log](storage-tests.log.gz).

From `Next/NextStorage`:

```bash
rtk proxy xcodebuild -scheme NextStorage-Package -destination 'generic/platform=iOS Simulator' -derivedDataPath /private/tmp/next-storage-v2-ios-derived CODE_SIGNING_ALLOWED=NO build
```

**Exit0; BUILD SUCCEEDED**. `lipo -info` on the built NextStorage.o confirms **arm64 and x86_64**. [Compressed Simulator build log](ios-simulator-build.log.gz). This proves package compilation, not iOS runtime tests or app UI behavior; those were not run in this scope.

[Structured receipt](validation.json) records exact commands, working directories, uncompressed-log SHA-256 hashes, dependencies and limits. `git diff --check` passed for the evidence follow-up.

## Exercised evidence

- Frozen Task, Project and WorkSession examples round-trip exactly, including nullable historical completion, legacy recurrence and unresolved sessions. Ingestion is idempotent, ignores stale revisions, accepts higher revisions, rejects contradictory equal revisions atomically and preserves conflicting drafts plus exact queued requests in both repositories.
- A real v1 database generated from historical source `2f054e88747ddc06ed97eec69d6d187d0c2f8411` migrates and reopens. Golden snapshots and raw outbox rows verify unchanged IDs, order, attempts, states, request bytes and stored payloads. The new association index is used and foreign-key checks pass.
- A failure injected after association backfill rolls back table/index creation, backfill and migration version while preserving the original raw rows; retry succeeds. Wrong-account opening does not migrate the historical file. Corrupt association rows fail closed.
- Memory/SQLite projection parity covers sort order, deleted entities, stable session IDs, independent deadlines, unresolved timing, pending/conflict state and task-aggregate mutation guards.
- The original restart/uncertain-send, account/workspace partition, invalid-reference/idempotency rollback, real SQLite write-failure rollback and independent concurrent-store tests remain green.

The five fixture hashes match [provenance.json](../../../../Next/NextStorage/Tests/NextStorageTests/Fixtures/provenance.json). The frozen generator, historical source SHA, golden JSON and SQLite fixture are committed; tests copy the fixture into disposable temporary directories. No personal vault or production database was accessed.

## Remaining acceptance and limits

- [x] Local restart preserves tested drafts, exact requests, attempts and conflict state.
- [x] Forward v1-to-v2 migration, reopen and injected rollback rehearsal.
- [x] Canonical ingestion and pure task/schedule projection parity.
- [x] macOS package tests and iOS Simulator package compile.
- [ ] Real app repository adapter and UI integration; existing app V1 coupling remains.
- [ ] App scheduling/widget projection integration and production migration.
- [ ] Receipt/feed cursor application, dispatch and reconciliation in their assigned later tasks.

SQLite currently loads/reduces/saves rows within one transaction and rewrites cache/outbox rows; production-scale performance is unmeasured. Supported staging remains bounded task/project/session create/update and ordinary non-series completion/reopen. Unsupported lifecycle actions fail explicitly. A separate reviewer must review and integrate this increment; it does not close NX-020.
