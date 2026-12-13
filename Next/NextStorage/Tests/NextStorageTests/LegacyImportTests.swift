import Foundation
import GRDB
import Testing
@testable import NextDomain
@testable import NextStorage

private func importBinding() throws -> WorkspaceBinding {
    try WorkspaceBinding(subject: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, workspaceId: DomainID("workspace-demo"))
}
private func importTask(_ title: String, parent: String? = nil) -> JSONObject {
    ["title": .string(title), "descriptionMarkdown": .string(""), "projectId": .string("import-project"),
     "parentId": parent.map(JSONValue.string) ?? .null, "sortKey": .string(title), "status": .string("open"),
     "completedAt": .null, "due": .object(["kind": .string("date"), "date": .string("2026-12-01")]),
     "priority": .null, "estimateSeconds": .null, "spentSeconds": .null, "tags": .array([]), "links": .array([]), "recurrence": .null]
}
private func importBundle(tasks: Int = 205) throws -> LegacyImportBundle {
    let lines = (0..<tasks).map { "- [ ] Café 🧭 \($0)" }
    let artifact = try ImportArtifact(id: DomainID("raw-artifact"), relativePath: "General.tasks.md", bytes: Data(lines.joined(separator: "\n").utf8), observedModifiedAt: nil)
    var records = [try ImportEntity(entityType: .project, entityId: DomainID("import-project"), data: ["title": .string("Synthetic project"), "notesMarkdown": .string("Opaque note"), "palette": .null])]
    var evidence: [ImportRecordEvidence] = []
    for index in 0..<tasks {
        records.append(try ImportEntity(entityType: .task, entityId: DomainID("import-task-\(index)"), data: importTask("Café 🧭 \(index)", parent: index == 1 ? "import-task-0" : nil)))
    }
    records.append(try ImportEntity(entityType: .workSession, entityId: DomainID("import-session-entity"), data: ["taskId": .string("import-task-0"), "timing": .object([
        "kind": .string("legacy_local_unresolved"), "localDate": .string("2026-11-04"), "startMinute": .integer(540), "endMinute": .integer(630), "timeZoneId": .null])]))
    for (index, record) in records.enumerated() {
        let line = max(0, min(tasks - 1, index - 1))
        evidence.append(try ImportRecordEvidence(importSessionId: DomainID("import-job"), sourceContainerId: DomainID("source-container"), sourceRecordId: DomainID("source-row-\(index)"), entityId: record.entityId,
            artifact: artifact, sourceLineNumber: line, rawLine: lines[line], originalStableId: "duplicate-v1-id", warnings: ["synthetic"]))
    }
    // Reverse intentionally: preparation must topologically order projects, parent tasks and sessions.
    return try LegacyImportBundle(importSessionId: DomainID("import-job"), sourceContainerId: DomainID("source-container"), workspaceId: importBinding().workspaceId,
        sourceKey: "synthetic-container", parserVersion: "test-parser-1", artifacts: [artifact], records: records.reversed(), sourceEvidence: evidence, exceptions: [])
}
private func importDirectory() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("NX021-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); return root
}
private func importError(_ expected: LegacyImportError, _ action: () async throws -> Void) async {
    do { try await action(); Issue.record("Expected \(expected)") }
    catch let error as LegacyImportError { #expect(error == expected) }
    catch { Issue.record("Unexpected error: \(error)") }
}

@Test(arguments: [false, true]) func previewIsJournalOnlyAndFirstApplyRequiresExactApprovalAndFreshSource(sqlite: Bool) async throws {
    let root = try importDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let repository: any TaskRepository & LegacyImportRepository = sqlite
        ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: importBinding())
        : InMemoryRepository(binding: try importBinding())
    let bundle = try importBundle(tasks: 3), before = try await repository.snapshot()
    let preview = try await repository.prepareImport(bundle)
    #expect(try await repository.snapshot() == before)
    #expect(preview.status == .prepared && preview.nextBatch == 0)
    #expect(try await repository.prepareImport(bundle) == preview)
    await importError(.approvalMismatch) { _ = try await repository.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: "wrong", observedManifestSha256: bundle.manifestSha256) }
    await importError(.staleSource) { _ = try await repository.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: nil) }
    await importError(.staleSource) { _ = try await repository.resumeImport(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256) }
    #expect(try await repository.snapshot() == before)
    if let disk = repository as? SQLiteRepository {
        let inspector = try DatabaseQueue(path: root.appendingPathComponent("cache.sqlite").path)
        try await inspector.read { (db: Database) throws -> Void in
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_identity") == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_entity") == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_outbox") == 0)
        }
        try inspector.close(); try await disk.close()
    }
}

@Test func deterministicMemorySQLiteBatchesRestartAndRollbackPreserveIdentityReservations() async throws {
    let root = try importDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite"), bundle = try importBundle(), memory = InMemoryRepository(binding: try importBinding())
    let disk = try SQLiteRepository(databaseURL: url, binding: importBinding())
    let a = try await memory.prepareImport(bundle), b = try await disk.prepareImport(bundle)
    #expect(a == b && a.batches.count == 3)
    #expect(a.batches.map { $0.request.records.count } == [100, 100, 7])
    for batch in a.batches {
        #expect(try JSONDecoder().decode(LegacyImportRequest.self, from: batch.requestBytes) == batch.request)
        #expect(try ImportEncoding.canonical(batch.request) == batch.requestBytes)
    }
    _ = try await memory.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: a.previewSha256, observedManifestSha256: bundle.manifestSha256)
    _ = try await disk.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: b.previewSha256, observedManifestSha256: bundle.manifestSha256)
    #expect(try await memory.snapshot() == disk.snapshot())
    try await disk.close()
    let restarted = try SQLiteRepository(databaseURL: url, binding: importBinding())
    #expect(try await restarted.inspectImport(bundle.importSessionId).first?.batches == b.batches)
    for _ in 0..<2 {
        _ = try await memory.resumeImport(bundle.importSessionId, approvedPreviewSha256: a.previewSha256)
        _ = try await restarted.resumeImport(bundle.importSessionId, approvedPreviewSha256: a.previewSha256)
    }
    let applied = try await restarted.snapshot()
    #expect(applied.entities.count == 207 && applied.outbox.isEmpty)
    #expect(applied.taskProjections.count == 205 && applied.scheduleProjection.sessions.count == 1)
    #expect(applied.entities.allSatisfy { $0.confirmedRevision == nil && $0.importProvenance != nil })
    #expect(applied.taskProjections.allSatisfy { $0.pendingState == nil && $0.importProvenance != nil })
    #expect(try await memory.snapshot() == applied)
    _ = try await restarted.resumeImport(bundle.importSessionId, approvedPreviewSha256: a.previewSha256)
    #expect(try await restarted.snapshot() == applied)
    #expect(try await restarted.prepareImport(bundle).status == .applied)
    let originalPayloads = b.batches.map(\.requestBytes)
    _ = try await memory.rollbackImport(bundle.importSessionId)
    let rolled = try await restarted.rollbackImport(bundle.importSessionId)
    #expect(rolled.status == .rolledBack && rolled.batches.map(\.requestBytes) == originalPayloads)
    #expect(try await restarted.snapshot().entities.isEmpty)
    #expect(try await memory.snapshot() == restarted.snapshot())
    #expect(try await restarted.prepareImport(bundle).status == .rolledBack)
    await importError(.terminalSession) { _ = try await restarted.resumeImport(bundle.importSessionId, approvedPreviewSha256: a.previewSha256) }
    let inspector = try DatabaseQueue(path: url.path)
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_identity") == 207)
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_import_provenance") == 207)
        #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
    }
    try inspector.close(); try await restarted.close()
}

private enum ImportInjectedFailure: Error { case interrupted }
@Test func importBatchTransactionRollbackAndConcurrentStoreResumeAreAtomic() async throws {
    let root = try importDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite"), bundle = try importBundle()
    let first = try SQLiteRepository(databaseURL: url, binding: importBinding()), second = try SQLiteRepository(databaseURL: url, binding: importBinding())
    let preview = try await first.prepareImport(bundle)
    do {
        _ = try await first.applyImport(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256, afterSave: { db in
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_entity") == 100)
            throw ImportInjectedFailure.interrupted
        })
        Issue.record("Expected transaction failure")
    } catch ImportInjectedFailure.interrupted {}
    #expect(try await first.snapshot().entities.isEmpty)
    #expect(try await first.inspectImport(bundle.importSessionId).first?.nextBatch == 0)
    async let one = first.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
    async let two = second.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
    let progress = try await [one, two]
    #expect(Set(progress.map(\.nextBatch)) == [1, 2])
    #expect(try await first.snapshot().entities.count == 200)
    let last = try await first.resumeImport(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256)
    #expect(last.status == .applied)
    #expect(try await first.snapshot().entities.count == 207)
    try await first.close(); try await second.close()
}

@Test func rollbackPreflightRejectsChangedConfirmedOutboxAndExternalReferencesWithoutPartialRemoval() throws {
    let bundle = try importBundle(tasks: 3)
    var base = RepositoryState(binding: try importBinding())
    let preview = try base.prepareImport(bundle)
    _ = try base.applyImport(bundle.importSessionId, approvedHash: preview.previewSha256, observedManifest: bundle.manifestSha256)
    for scenario in 0..<5 {
        var state = base
        switch scenario {
        case 0: state.entities["import-task-0"]!.localVersion += 1
        case 1: state.entities.removeValue(forKey: "import-task-0")
        case 2:
            let request = try MutationRequest(mutationId: DomainID("later-mutation"), workspaceId: bundle.workspaceId, entityId: DomainID("external-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("External"), "parentId": .string("import-task-0")])
            // Public staging now rejects imported/unconfirmed parents. Inject historical corruption
            // explicitly so this test still exercises the rollback preflight's outbox guard.
            do { _ = try state.stage(request, entryId: DomainID("later-entry"), createdAt: Instant("2026-11-05T00:00:00Z")); Issue.record("Imported parent must be blocked") }
            catch RepositoryError.pendingMutationRequiresReconciliation {}
            let item = OutboxItem(clientEntryId: try DomainID("later-entry"), request: request, requestBytes: try ImportEncoding.canonical(request), clientCreatedAt: try Instant("2026-11-05T00:00:00Z"), state: .pending, attempts: 0, lastError: nil)
            state.outbox["later-entry"] = StoredOutbox(item: item, affectedIds: ["import-task-0"], order: 0)
        case 3:
            let record = try ImportEntity(entityType: .task, entityId: DomainID("external-task"), data: importTask("External", parent: "import-task-0"))
            state.identities["external-task"] = .task
            state.entities["external-task"] = CachedEntity(id: record.entityId, workspaceId: bundle.workspaceId, kind: .task, confirmed: nil, draft: try record.content(), localVersion: 1)
        default:
            var json = importTask("Café 🧭 0")
            json.merge(["id": .string("import-task-0"), "workspaceId": .string(bundle.workspaceId.rawValue), "revision": .integer(1),
                "createdAt": .string("2026-11-05T00:00:00Z"), "updatedAt": .string("2026-11-05T00:00:00Z"), "deletedAt": .null, "purgeAfter": .null, "fieldStates": .array([])]) { _, new in new }
            let confirmed = try JSONDecoder().decode(TaskRecord.self, from: ImportEncoding.canonical(json))
            try state.cache([.task(confirmed)])
        }
        let before = state.snapshot
        do { _ = try state.rollbackImport(bundle.importSessionId); Issue.record("Expected rollback refusal in scenario \(scenario)") }
        catch LegacyImportError.rollbackConflict {}
        #expect(state.snapshot == before)
        #expect(state.imports[bundle.importSessionId.rawValue]?.status == .applied)
    }
}

@Test func invalidGraphCorruptEvidenceAndCompletedContainerChangesFailClosed() async throws {
    let bundle = try importBundle(tasks: 3), memory = InMemoryRepository(binding: try importBinding())
    var badRecords = bundle.records
    badRecords[0] = try ImportEntity(entityType: .task, entityId: badRecords[0].entityId, data: importTask("Missing parent", parent: "absent"))
    let bad = LegacyImportBundle(importSessionId: bundle.importSessionId, sourceContainerId: bundle.sourceContainerId, workspaceId: bundle.workspaceId, sourceKey: bundle.sourceKey, parserVersion: bundle.parserVersion, artifacts: bundle.artifacts, records: badRecords, sourceEvidence: bundle.sourceEvidence, exceptions: [])
    do { _ = try await memory.prepareImport(bad); Issue.record("Expected graph error") } catch LegacyImportError.invalidBundle {}
    #expect(try await memory.inspectImport(nil).isEmpty)
    let preview = try await memory.prepareImport(bundle)
    _ = try await memory.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
    let changedArtifact = ImportArtifact(id: bundle.artifacts[0].id, relativePath: bundle.artifacts[0].relativePath, bytes: Data("changed".utf8), observedModifiedAt: nil)
    let changed = LegacyImportBundle(importSessionId: bundle.importSessionId, sourceContainerId: bundle.sourceContainerId, workspaceId: bundle.workspaceId, sourceKey: bundle.sourceKey, parserVersion: bundle.parserVersion, artifacts: [changedArtifact], records: bundle.records, sourceEvidence: bundle.sourceEvidence, exceptions: [])
    await importError(.sourceAlreadyPrepared) { _ = try await memory.prepareImport(changed) }
}

@Test func sourceCapturePreservesCRLFUnicodeAndRejectsSymlinksAndDuringCaptureChanges() throws {
    let root = try importDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("General.tasks.md"), bytes = Data("- [ ] Café 🧭\r\n- [ ] Child\n".utf8)
    try bytes.write(to: file)
    let first = try ReadOnlyLegacySource.capture(root), second = try ReadOnlyLegacySource.capture(root)
    #expect(first[0].bytes == bytes && second[0].sha256 == ImportEncoding.sha256(bytes))
    #expect(try LegacyImportBundle.manifest(artifacts: first, parserVersion: "1") == LegacyImportBundle.manifest(artifacts: second, parserVersion: "1"))
    do { _ = try ReadOnlyLegacySource.capture(root, afterFirstRead: { try Data("changed".utf8).write(to: file) }); Issue.record("Expected stale capture") }
    catch LegacyImportError.staleSource {}
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: root.deletingLastPathComponent())
    do { _ = try ReadOnlyLegacySource.capture(root); Issue.record("Expected escaping symlink rejection") }
    catch LegacyImportError.invalidBundle {}
}

@Test func frozenV2ForwardMigrationAndInjectedRollbackPreserveEveryOriginalQueuedByte() async throws {
    let root = try importDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("cache.sqlite")
    let fixture = try #require(Bundle.module.url(forResource: "next-storage-v2", withExtension: "sqlite", subdirectory: "Fixtures"))
    try FileManager.default.copyItem(at: fixture, to: url)
    let inspector = try DatabaseQueue(path: url.path)
    let before = try await inspector.read { db in try String.fetchAll(db, sql: "SELECT hex(payload) FROM next_outbox ORDER BY ordinal") }
    do {
        _ = try SQLiteRepository(databaseURL: url, binding: importBinding(), afterV2Backfill: nil, afterV3Schema: { db in
            #expect(try db.tableExists("next_import_session")); throw ImportInjectedFailure.interrupted
        }); Issue.record("Expected injected v3 failure")
    } catch ImportInjectedFailure.interrupted {}
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try !db.tableExists("next_import_session"))
        #expect(try String.fetchAll(db, sql: "SELECT hex(payload) FROM next_outbox ORDER BY ordinal") == before)
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == ["next_storage_v1", "next_storage_v2"])
    }
    let repository = try SQLiteRepository(databaseURL: url, binding: importBinding())
    let original = try await repository.snapshot()
    let preview = try await repository.prepareImport(importBundle(tasks: 3))
    #expect(try await repository.snapshot() == original)
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try String.fetchAll(db, sql: "SELECT hex(payload) FROM next_outbox ORDER BY ordinal") == before)
        #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == ["next_storage_v1", "next_storage_v2", "next_storage_v3", "next_storage_v4", "next_storage_v5", "next_storage_v6", "next_storage_v7", "next_storage_v8"])
    }
    _ = try await repository.applyNextImportBatch(preview.bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: preview.bundle.manifestSha256)
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try String.fetchAll(db, sql: "SELECT hex(payload) FROM next_outbox ORDER BY ordinal") == before)
    }
    _ = try await repository.rollbackImport(preview.bundle.importSessionId)
    #expect(try await repository.snapshot() == original)
    try await inspector.read { (db: Database) throws -> Void in
        #expect(try String.fetchAll(db, sql: "SELECT hex(payload) FROM next_outbox ORDER BY ordinal") == before)
    }
    try await repository.close(); try inspector.close()
}

@Test func frozenImportSchemaExamplesRoundTripAsExactCanonicalObjects() throws {
    let url = try #require(Bundle.module.url(forResource: "legacy-import-canonical-examples", withExtension: "json", subdirectory: "Fixtures"))
    let data = try Data(contentsOf: url)
    let examples = try JSONDecoder().decode([LegacyImportRequest].self, from: data)
    let original = try JSONDecoder().decode([JSONValue].self, from: data)
    #expect(examples.count == 2)
    for (example, json) in zip(examples, original) {
        #expect(try JSONDecoder().decode(JSONValue.self, from: ImportEncoding.canonical(example)) == json)
        for record in example.records { _ = try record.content() }
    }
}

@Test func reconciliationRejectsSameCountIdentityKindContentProvenanceAndBaselineMismatches() throws {
    let bundle = try importBundle(tasks: 3)
    var initial = RepositoryState(binding: try importBinding())
    let request = try MutationRequest(mutationId: DomainID("existing-mutation"), workspaceId: bundle.workspaceId, entityId: DomainID("existing-task"), action: "create_task", expectedRevision: 0, data: ["title": .string("Preexisting")])
    _ = try initial.stage(request, entryId: DomainID("existing-entry"), createdAt: Instant("2026-11-05T00:00:00Z"))
    let preview = try initial.prepareImport(bundle)
    let applied = try initial.applyImport(bundle.importSessionId, approvedHash: preview.previewSha256, observedManifest: bundle.manifestSha256)
    #expect(try applied.reconcile(initial.snapshot).contains("tasks 3/3 · projects 1/1 · sessions 1/1"))
    for scenario in 0..<5 {
        var state = initial
        let key = "import-task-0", entity = state.entities[key]!
        switch scenario {
        case 0:
            state.entities.removeValue(forKey: key)
            let moved = try DomainID("wrong-identity")
            state.entities[moved.rawValue] = CachedEntity(id: moved, workspaceId: entity.workspaceId, kind: entity.kind, confirmed: nil, draft: entity.draft, localVersion: 1, importProvenance: entity.importProvenance)
        case 1:
            state.entities[key] = CachedEntity(id: entity.id, workspaceId: entity.workspaceId, kind: .project, confirmed: nil,
                draft: .project(try ProjectContent(json: ["title": .string("Wrong kind"), "notesMarkdown": .string(""), "palette": .null])), localVersion: 1, importProvenance: entity.importProvenance)
        case 2: state.entities[key]!.draft = .task(try TaskContent(json: importTask("Changed")))
        case 3: state.entities[key]!.importProvenance = LocalImportProvenance(importSessionId: bundle.importSessionId, sourceRecordId: try DomainID("wrong-source"), batchOrdinal: 0)
        default: state.entities["existing-task"]!.localVersion += 1
        }
        do { _ = try applied.reconcile(state.snapshot); Issue.record("Expected mismatch in scenario \(scenario)") }
        catch LegacyImportError.invalidBundle {}
    }
}

@Test(arguments: [false, true]) func blockingPreviewArchivesPerLineEvidenceEvenWithNoWireBatchesAndCannotApplyOrResume(sqlite: Bool) async throws {
    let root = try importDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let repository: any TaskRepository & LegacyImportRepository = sqlite
        ? try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: importBinding())
        : InMemoryRepository(binding: try importBinding())
    let original = try importBundle(tasks: 3), artifact = original.artifacts[0], sourceId = try DomainID("unsafe-source-row")
    let bundle = LegacyImportBundle(importSessionId: original.importSessionId, sourceContainerId: original.sourceContainerId,
        workspaceId: original.workspaceId, sourceKey: original.sourceKey, parserVersion: original.parserVersion,
        artifacts: original.artifacts, records: [], sourceEvidence: [],
        exceptions: [ImportException(sourceRecordId: sourceId, rawArtifactRef: artifact.id, reason: .malformedMetadata, blocking: true)],
        excludedSources: [ImportExcludedSource(sourceRecordId: sourceId, rawArtifactRef: artifact.id, sourceLineNumber: 0,
            rawLine: String(data: artifact.bytes, encoding: .utf8)!.components(separatedBy: "\n")[0], explanation: "Blocking unsafe duration")])
    let preview = try await repository.prepareImport(bundle)
    #expect(preview.bundle.hasBlockingExceptions && preview.batches.isEmpty && preview.nextBatch == 0)
    for resume in [false, true] {
        do {
            if resume { _ = try await repository.resumeImport(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256) }
            else { _ = try await repository.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256) }
            Issue.record("Blocking preview must not apply or index an empty wire batch")
        } catch LegacyImportError.invalidBundle {}
    }
    #expect(try await repository.snapshot().entities.isEmpty)
    let archived = try await repository.inspectImport(bundle.importSessionId)
    #expect(archived.first?.bundle.artifacts[0].bytes == artifact.bytes)
    #expect(archived.first?.bundle.excludedSources == bundle.excludedSources)
    let rolled = try await repository.rollbackImport(bundle.importSessionId)
    #expect(rolled.status == .rolledBack && rolled.bundle == bundle && rolled.batches.isEmpty)
    await importError(.terminalSession) { _ = try await repository.resumeImport(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256) }
    if let disk = repository as? SQLiteRepository {
        try await disk.close()
        let reopened = try SQLiteRepository(databaseURL: root.appendingPathComponent("cache.sqlite"), binding: importBinding())
        #expect(try await reopened.inspectImport(bundle.importSessionId).first == rolled)
        #expect(try await reopened.snapshot().entities.isEmpty)
        let inspector = try DatabaseQueue(path: root.appendingPathComponent("cache.sqlite").path)
        try await inspector.read { (db: Database) throws -> Void in
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_identity") == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_import_batch") == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_import_artifact") == 1)
        }
        try inspector.close(); try await reopened.close()
    }
}
