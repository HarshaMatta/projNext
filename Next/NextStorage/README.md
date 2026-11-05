# NextStorage foundation

A bounded NX-020 starter with a Foundation-only NextDomain target and GRDB-backed NextStorage target. GRDB 7.12.0 is pinned to released revision 92a554cd0d5e8d67cb18993c6054e73fe42c066c in Package.resolved. NextCore and its widget consumers gain no GRDB dependency.

The domain boundary represents frozen task/project/work-session values, typed deadlines/intervals/legacy recurrence evidence, immutable server metadata and separate local drafts. IDs are opaque strings, not source positions or UUID-only values. Repository methods contain no vault paths, line hashes, UI objects, credentials or network dispatch.

Construct SQLiteRepository with an explicit file URL (existing parent directory) and WorkspaceBinding. There is no default app/vault location. Binding identifies a local account/workspace partition, not verified authentication. Opening an existing file for another account/workspace fails before migrations. Never point experiments at a real vault or another application's database; tests use disposable temporary directories.

A local mutation derives its draft and stores it with the exact encoded request, ID reservation and outbox entry in one SQLite transaction. Retry of the same mutation/payload returns the prior entry; changed payload fails. Pending/in-flight/conflict/permission-required states remain visible. Reopening conservatively recovers uncertain in-flight sends as pending, preserving request bytes, IDs and attempts; no network request is made. Conflict/permission states are not silently retried or rebased. One pending mutation per affected task/entity aggregate is an explicit current limit.

The in-memory repository uses the same reducer. SQLite loads/reduces/saves inside one write transaction, including between separate store instances. This first version rewrites cache/outbox rows per commit; incremental writes and production-scale performance are future work. It has an initial v1 schema and reopen coverage, not a demonstrated forward v2 migration.

Supported local staging is task/project/session create/update and ordinary non-series task completion/reopening. Deletes, review/effect plans, recurring completion, import dispatch, server authorization, receipt application, feed/snapshot cursors and reconciliation are intentionally unsupported or later layers. The existing app is not connected to this repository; UI cutover and full NX-020 acceptance remain unfinished.

Run the actual storage tests from the repository root:

```bash
rtk proxy swift test --package-path Next/NextStorage --scratch-path /private/tmp/next-v2-storage-build
```

The macOS Swift package is verified with Swift 6.4/Xcode 27.1. iOS 18/macOS 15 are declared package minimums; this starter's iOS build/tests have not been verified. No personal vault is read/written by its tests.
