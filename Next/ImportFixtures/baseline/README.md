# Synthetic V1 migration baseline

Generated solely for NX-001. No personal vault data is included. Treat all source files as immutable import inputs.

The four ledger files contain 12 parseable task rows. The note checkbox is intentionally outside a ledger; V1 runtime loading moves it to General, but a V2 importer must first report and preserve it. The incomplete checkbox in General is not parseable. The .tmp file models an interrupted write and must remain available for an exception/recovery report, not silently imported as a second ledger.

Duplicate IDs occur both within General and across General/Beta. Missing IDs, Unicode, explicit-status/checkbox disagreement, malformed metadata, unknown tokens, parent/child indentation, recurrence anchors, completed occurrences, date-only deadlines and scheduled intervals are represented. Project Alpha has rich notes/frontmatter; Orphan deliberately has no companion note.

The baseline tests call production MarkdownTaskParser and TaskHierarchyBuilder directly. Do not call BackgroundVaultWorker.loadSnapshotAndParse on these source fixtures: V1 load performs sanitation, note transfers and rollover writes. The committed manifest hashes allow future import tests to prove source preservation and repeated-import reconciliation. Future V2 identity allocation must be deterministic without relying only on the duplicated V1 IDs.
