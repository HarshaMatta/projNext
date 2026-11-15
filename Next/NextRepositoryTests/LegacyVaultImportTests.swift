import XCTest
import NextDomain
import NextStorage
@testable import Next

@MainActor final class LegacyVaultImportTests: XCTestCase {
    private func attachPayloads(_ journal: LegacyImportJournal, name: String) {
        for batch in journal.batches {
            let attachment = XCTAttachment(data: batch.requestBytes, uniformTypeIdentifier: "public.json")
            attachment.name = "nx021-\(name)-batch-\(batch.ordinal).json"
            attachment.lifetime = .keepAlways; add(attachment)
        }
    }
    private func baseline() throws -> LegacyImportBundle {
        try LegacyVaultImportAdapter.capture(rootURL: RepositoryWorkspaceModel.bundledImportRoot(resumeFixture: false), sourceKey: "bundled-baseline-v1", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId)
    }
    func testBundledBaselineGoldenMappingAndCanonicalBatchesPreserveSourceBytes() async throws {
        let root = try RepositoryWorkspaceModel.bundledImportRoot(resumeFixture: false)
        let before = try ReadOnlyLegacySource.capture(root)
        let bundle = try baseline()
        let databaseRoot = FileManager.default.temporaryDirectory.appendingPathComponent("nx021-golden-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: databaseRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: databaseRoot) }
        let memory = try SQLiteRepository(databaseURL: databaseRoot.appendingPathComponent("preview.sqlite"), binding: SyntheticWorkspaceSeed.binding)
        let preview = try await memory.prepareImport(bundle)
        let persistedJournals = try await memory.inspectImport(bundle.importSessionId)
        let persistedPreview = try XCTUnwrap(persistedJournals.first)
        attachPayloads(persistedPreview, name: "baseline")
        XCTAssertEqual(bundle.records.filter { $0.entityType == .task }.count, 12)
        XCTAssertEqual(bundle.records.filter { $0.entityType == .project }.count, 3)
        XCTAssertEqual(bundle.records.filter { $0.entityType == .workSession }.count, 2)
        XCTAssertEqual(Set(bundle.records.filter { $0.entityType == .project }.compactMap { if case let .string(title) = $0.data["title"] { title } else { nil } }), ["Alpha", "Beta", "Orphan"])
        let emptyPreview = try await memory.snapshot()
        XCTAssertTrue(emptyPreview.entities.isEmpty)
        XCTAssertEqual(preview.batches.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(LegacyImportRequest.self, from: preview.batches[0].requestBytes), preview.batches[0].request)
        let applied = try await memory.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
        XCTAssertEqual(applied.status, .applied)
        let snapshot = try await memory.snapshot(), tasks = snapshot.taskProjections
        func task(_ text: String) throws -> TaskProjection { try XCTUnwrap(tasks.first { $0.content.title.contains(text) }) }
        let cafe = try task("Café 🧭")
        XCTAssertNil(cafe.content.projectId)
        XCTAssertEqual(cafe.content.due, .date(try DateOnly("2026-11-06")))
        XCTAssertEqual(cafe.content.estimateSeconds, 5400); XCTAssertEqual(cafe.content.spentSeconds, 900)
        XCTAssertEqual(cafe.content.priority, .p1); XCTAssertEqual(cafe.content.tags, ["focus"])
        XCTAssertEqual(cafe.content.links, ["https://example.invalid/spec"])
        let cafeSession = try XCTUnwrap(snapshot.scheduleProjection.sessions.first { $0.taskId == cafe.id })
        XCTAssertEqual(cafeSession.timing, .legacyLocalUnresolved(localDate: try DateOnly("2026-11-04"), startMinute: 540, endMinute: 630, timeZoneId: "America/New_York"))
        XCTAssertEqual(try task("Nested child").content.parentId, try task("Parent task").id)
        XCTAssertEqual(try task("Checkbox remains open").content.status, .open)
        XCTAssertNil(try task("Checkbox remains open").content.completedAt)
        XCTAssertEqual(try task("Completed item").content.status, .completed)
        XCTAssertEqual(try task("Completed item").content.completedAt, try Instant("2026-11-03T18:00:00Z"))
        XCTAssertEqual(try task("Weekly series").content.recurrence, .legacyUnlinked(frequency: .weekly, anchor: .completion, timeZoneId: "Europe/London"))
        XCTAssertEqual(try task("Completed occurrence").content.recurrence, .legacyUnlinked(frequency: .daily, anchor: .scheduled, timeZoneId: nil))
        XCTAssertEqual(try task("Date-only deadline").content.due, .date(try DateOnly("2026-12-01")))
        let malformed = try task("Malformed fields")
        XCTAssertNil(malformed.content.priority); XCTAssertNil(malformed.content.estimateSeconds)
        XCTAssertFalse(tasks.contains { $0.content.title.contains("checkbox embedded in notes") })
        let alpha = try XCTUnwrap(snapshot.entities.first { if case let .project(p) = $0.visibleContent { p.title == "Alpha" } else { false } })
        guard case let .project(note) = alpha.visibleContent else { return XCTFail("Project") }
        XCTAssertTrue(note.notesMarkdown.contains("checkbox embedded in notes")); XCTAssertTrue(note.notesMarkdown.hasPrefix("---"))
        let duplicateEvidence = bundle.sourceEvidence.filter { $0.originalStableId == "11111111-1111-1111-1111-111111111111" }
        XCTAssertEqual(duplicateEvidence.count, 3)
        XCTAssertEqual(Set(duplicateEvidence.map(\.entityId)).count, 3)
        XCTAssertTrue(duplicateEvidence.allSatisfy { $0.warnings.contains(where: { $0.contains("duplicate_legacy_id") }) })
        XCTAssertTrue(bundle.excludedSources.contains { $0.rawLine == "- [" })
        XCTAssertTrue(bundle.excludedSources.contains { $0.explanation.contains("embedded in project notes") })
        XCTAssertTrue(bundle.exceptions.contains { $0.reason == .interruptedWrite })
        XCTAssertTrue(bundle.exceptions.contains { $0.reason == .missingProject })
        XCTAssertTrue(bundle.sourceEvidence.contains { $0.rawLine.contains("Malformed fields") && $0.warnings.contains("unknown_metadata: custom") })
        let rerun = try await memory.prepareImport(baseline())
        XCTAssertEqual(rerun, applied)
        let afterRerun = try await memory.snapshot()
        XCTAssertEqual(afterRerun, snapshot)
        let after = try ReadOnlyLegacySource.capture(root)
        XCTAssertEqual(before.map(\.bytes), after.map(\.bytes)); XCTAssertEqual(before.map(\.sha256), after.map(\.sha256))
        try await memory.close()
    }
    func testRemapBeforeHierarchyDuplicateParentsCRLFAndRootIndependentManifest() async throws {
        let raw = "- [ ] Parent <!-- id: 22222222-2222-2222-2222-222222222222 -->\r\n    - [ ] Child <!-- id: 22222222-2222-2222-2222-222222222222 -->\r\n- [ ] Other <!-- id: 22222222-2222-2222-2222-222222222222 -->\r\n"
        let artifact = ImportArtifact(id: ImportEncoding.freshID(), relativePath: "General.tasks.md", bytes: Data(raw.utf8), observedModifiedAt: nil)
        let bundle = try LegacyVaultImportAdapter.map(artifacts: [artifact], sourceKey: "crlf", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId)
        XCTAssertEqual(bundle.sourceEvidence.count, 3)
        XCTAssertTrue(bundle.sourceEvidence.allSatisfy { $0.originalStableId == "22222222-2222-2222-2222-222222222222" })
        XCTAssertEqual(Set(bundle.sourceEvidence.map(\.entityId)).count, 3)
        let repository = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        let preview = try await repository.prepareImport(bundle)
        _ = try await repository.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
        let tasks = try await repository.snapshot().taskProjections
        XCTAssertEqual(tasks.count, 3)
        let parent = try XCTUnwrap(tasks.first { $0.content.title == "Parent" })
        XCTAssertEqual(tasks.first { $0.content.title == "Child" }?.content.parentId, parent.id)
        XCTAssertNil(tasks.first { $0.content.title == "Other" }?.content.parentId)
        XCTAssertTrue(bundle.sourceEvidence.allSatisfy { $0.rawLine.hasSuffix("\r") })
        XCTAssertEqual(bundle.artifacts[0].bytes, Data(raw.utf8))
        let moved = ImportArtifact(id: ImportEncoding.freshID(), relativePath: artifact.relativePath, bytes: artifact.bytes, observedModifiedAt: try Instant("2027-01-01T00:00:00Z"))
        XCTAssertEqual(try LegacyImportBundle.manifest(artifacts: [artifact], parserVersion: "1"), try LegacyImportBundle.manifest(artifacts: [moved], parserVersion: "1"))
    }
    func testSyntheticModelPreviewApplyRestartResumeReconciliationAndRollbackRestoresSeed() async throws {
        let config = SyntheticWorkspaceConfiguration(runID: "import-model-" + UUID().uuidString, reset: true)
        let repository = try await SyntheticWorkspaceSeed.open(config)
        let model = RepositoryWorkspaceModel(repository: repository)
        await model.refresh()
        let original = try await repository.snapshot()
        await model.previewBundledImport(resumeFixture: true)
        let preview = try XCTUnwrap(model.importJournal)
        let persistedJournals = try await repository.inspectImport(preview.bundle.importSessionId)
        let persistedPreview = try XCTUnwrap(persistedJournals.first)
        attachPayloads(persistedPreview, name: "resume")
        let afterPreview = try await repository.snapshot()
        XCTAssertEqual(afterPreview, original)
        await model.applyImport(approvedHash: preview.previewSha256)
        XCTAssertEqual(model.importJournal?.nextBatch, 1)
        XCTAssertEqual(model.importJournal?.appliedEntityCount, 100)
        XCTAssertTrue(model.tasks.contains { model.blockReason($0)?.contains("awaiting import submission") == true })
        try await repository.close()
        let resumed = try await SyntheticWorkspaceSeed.open(SyntheticWorkspaceConfiguration(runID: config.runID, reset: false))
        let reopened = RepositoryWorkspaceModel(repository: resumed)
        await reopened.refresh()
        XCTAssertEqual(reopened.importJournal?.batches, preview.batches)
        await reopened.applyImport(approvedHash: preview.previewSha256)
        await reopened.applyImport(approvedHash: preview.previewSha256)
        XCTAssertEqual(reopened.importJournal?.status, .applied)
        await reopened.reconcileImport()
        XCTAssertTrue(try XCTUnwrap(reopened.importReconciliation).contains("Source unchanged · imported 205/205 · tasks 205/205 · projects 0/0 · sessions 0/0"))
        await reopened.rollbackImport()
        let afterRollback = try await resumed.snapshot()
        XCTAssertEqual(afterRollback, original)
        await reopened.reconcileImport()
        XCTAssertTrue(try XCTUnwrap(reopened.importReconciliation).contains("imported 0/0"))
        try await resumed.close()
        let root = try SyntheticWorkspaceConfiguration(runID: config.runID, reset: false).prepareRunRoot()
        try FileManager.default.removeItem(at: root)
    }
    func testOpaqueUnknownBinaryPreservedButUndecodableLedgerBlocks() async throws {
        let text = ImportArtifact(id: ImportEncoding.freshID(), relativePath: "General.tasks.md", bytes: Data("- [ ] Valid task\n".utf8), observedModifiedAt: nil)
        let opaque = ImportArtifact(id: ImportEncoding.freshID(), relativePath: ".DS_Store", bytes: Data([0xff, 0x00, 0x81]), observedModifiedAt: nil)
        let interrupted = ImportArtifact(id: ImportEncoding.freshID(), relativePath: "write-journal.tmp", bytes: Data([0xff, 0xfe]), observedModifiedAt: nil)
        let bundle = try LegacyVaultImportAdapter.map(artifacts: [text, opaque, interrupted], sourceKey: "opaque", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId)
        XCTAssertEqual(bundle.records.count, 1)
        XCTAssertEqual(bundle.artifacts[1].bytes, opaque.bytes)
        XCTAssertEqual(bundle.excludedSources.filter { $0.rawLine == nil && $0.sourceLineNumber == nil }.count, 2)
        let repository = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        _ = try await repository.prepareImport(bundle)
        let bad = ImportArtifact(id: ImportEncoding.freshID(), relativePath: "General.tasks.md", bytes: opaque.bytes, observedModifiedAt: nil)
        XCTAssertThrowsError(try LegacyVaultImportAdapter.map(artifacts: [bad], sourceKey: "bad", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId))
    }
    func testRefreshAndResumeWarnAutomaticallyAndRetainArchivedPayload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nx021-source-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("General.tasks.md")
        try Data((0..<205).map { "- [ ] Source task \($0)" }.joined(separator: "\n").utf8).write(to: source)
        let bundle = try LegacyVaultImportAdapter.capture(rootURL: root, sourceKey: "temporary-synthetic", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId)
        let repository = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        let preview = try await repository.prepareImport(bundle)
        _ = try await repository.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
        try Data("- [ ] Later source change".utf8).write(to: source)
        let model = RepositoryWorkspaceModel(repository: repository, importSourceRoot: { _ in root })
        await model.refresh()
        XCTAssertTrue(try XCTUnwrap(model.importSourceWarning).contains("Source changed"))
        await model.applyImport(approvedHash: preview.previewSha256)
        XCTAssertEqual(model.importJournal?.nextBatch, 2)
        XCTAssertEqual(model.importJournal?.batches, preview.batches)
        XCTAssertFalse(model.tasks.contains { $0.content.title == "Later source change" })
        try FileManager.default.removeItem(at: source)
        await model.applyImport(approvedHash: preview.previewSha256)
        // An empty directory is a changed source; a missing root is unavailable.
        try FileManager.default.removeItem(at: root)
        let relaunched = RepositoryWorkspaceModel(repository: repository, importSourceRoot: { _ in root })
        await relaunched.refresh()
        XCTAssertTrue(try XCTUnwrap(relaunched.importSourceWarning).contains("Source unavailable"))
        XCTAssertEqual(relaunched.importJournal?.status, .applied)
        XCTAssertEqual(relaunched.importJournal?.batches, preview.batches)
    }

    func testImportCommitThenRefreshFailureRequiresReloadAndDoesNotReplayIdentityCreation() async throws {
        let base = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        let repository = ImportRefreshFailureRepository(base: base)
        let model = RepositoryWorkspaceModel(repository: repository)
        await model.refresh(); await model.previewBundledImport(resumeFixture: true)
        let preview = try XCTUnwrap(model.importJournal)
        await model.applyImport(approvedHash: preview.previewSha256)
        XCTAssertTrue(model.requiresReload)
        XCTAssertEqual(model.importJournal?.nextBatch, 1)
        await model.applyImport(approvedHash: preview.previewSha256)
        let saved = try await base.snapshot()
        XCTAssertEqual(saved.entities.count, 100)
        await model.refresh()
        XCTAssertFalse(model.requiresReload)
        XCTAssertEqual(model.importJournal?.nextBatch, 1)
        await model.applyImport(approvedHash: preview.previewSha256)
        let resumed = try await base.snapshot()
        XCTAssertEqual(resumed.entities.count, 200)
        XCTAssertEqual(Set(resumed.entities.map(\.id)).count, 200)
    }

    func testUnsafeNumericDurationsBlockPerLineAndPreserveOriginalBytesWithoutParserOverflow() async throws {
        let raw = "- [ ] Huge hours [estimate: 9223372036854775807h]\r\n- [ ] Huge hours and minutes [spent: 2562047788015215h59m]\n- [ ] Int conversion overflow [estimate: 9999999999999999999999999999999h]\n- [ ] JSON safe integer overflow [spent: 2501999792984h]\n- [ ] Normal malformed fields [estimate: many] [spent: someday]\n"
        let artifact = ImportArtifact(id: ImportEncoding.freshID(), relativePath: "General.tasks.md", bytes: Data(raw.utf8), observedModifiedAt: nil)
        let bundle = try LegacyVaultImportAdapter.map(artifacts: [artifact], sourceKey: "unsafe-duration", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId)
        XCTAssertEqual(bundle.exceptions.filter(\.blocking).count, 4)
        XCTAssertEqual(bundle.excludedSources.count, 4)
        XCTAssertEqual(bundle.records.count, 1, "Nonnumeric malformed values still use production parser warnings")
        XCTAssertEqual(bundle.artifacts[0].bytes, Data(raw.utf8))
        let repository = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        let preview = try await repository.prepareImport(bundle)
        XCTAssertTrue(preview.bundle.hasBlockingExceptions)
        do {
            _ = try await repository.applyNextImportBatch(bundle.importSessionId, approvedPreviewSha256: preview.previewSha256, observedManifestSha256: bundle.manifestSha256)
            XCTFail("Unsafe source must block all live drafts")
        } catch LegacyImportError.invalidBundle {}
        let snapshot = try await repository.snapshot()
        XCTAssertTrue(snapshot.entities.isEmpty && snapshot.outbox.isEmpty)
        let retained = try await repository.inspectImport(bundle.importSessionId)
        XCTAssertEqual(retained.first?.bundle.artifacts[0].bytes, artifact.bytes)
        let onlyUnsafe = try LegacyVaultImportAdapter.map(artifacts: [ImportArtifact(id: ImportEncoding.freshID(), relativePath: "General.tasks.md", bytes: Data("- [ ] Huge [estimate: 9223372036854775807h]".utf8), observedModifiedAt: nil)], sourceKey: "only-unsafe", workspaceId: SyntheticWorkspaceSeed.binding.workspaceId)
        let blocked = try await repository.prepareImport(onlyUnsafe)
        XCTAssertTrue(blocked.batches.isEmpty && blocked.bundle.hasBlockingExceptions)
    }

    func testUserVaultImportPreviewApplyAndRollbackPreservesExternalFiles() async throws {
        let vaultDir = FileManager.default.temporaryDirectory.appendingPathComponent("nx026-user-vault-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let generalFile = vaultDir.appendingPathComponent("General.tasks.md")
        let originalContent = "- [ ] Task from existing vault <!-- id: aaaaaaaa-1111-2222-3333-444444444444 -->\n- [x] Completed task <!-- id: bbbbbbbb-1111-2222-3333-444444444444 -->\n"
        try Data(originalContent.utf8).write(to: generalFile)

        let projectsDir = vaultDir.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        let projectNote = projectsDir.appendingPathComponent("ProjectAlpha.md")
        let projectTasks = projectsDir.appendingPathComponent("ProjectAlpha.tasks.md")
        try Data("# Project Alpha Notes\n".utf8).write(to: projectNote)
        try Data("- [ ] Alpha task <!-- id: cccccccc-1111-2222-3333-444444444444 -->\n".utf8).write(to: projectTasks)

        let beforeCapture = try ReadOnlyLegacySource.capture(vaultDir)

        let dbDir = FileManager.default.temporaryDirectory.appendingPathComponent("nx026-db-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dbDir) }
        let repository = try SQLiteRepository(databaseURL: dbDir.appendingPathComponent("test.sqlite"), binding: SyntheticWorkspaceSeed.binding)
        let model = RepositoryWorkspaceModel(repository: repository)
        await model.refresh()

        // 1. Preview vault import
        await model.previewVaultImport(folderURL: vaultDir)
        let journal = try XCTUnwrap(model.importJournal)
        XCTAssertEqual(journal.status, .prepared)
        XCTAssertEqual(journal.bundle.records.filter { $0.entityType == .task }.count, 3)

        // 2. Apply import
        await model.applyImport(approvedHash: journal.previewSha256)
        XCTAssertEqual(model.importJournal?.status, .applied)
        let snapshotAfterApply = try await repository.snapshot()
        XCTAssertEqual(snapshotAfterApply.taskProjections.count, 3)

        // 3. Rollback import
        await model.rollbackImport()
        XCTAssertEqual(model.importJournal?.status, .rolledBack)
        let snapshotAfterRollback = try await repository.snapshot()
        XCTAssertEqual(snapshotAfterRollback.taskProjections.count, 0)

        // 4. Verify external source vault files are 100% untouched and preserved
        let afterCapture = try ReadOnlyLegacySource.capture(vaultDir)
        XCTAssertEqual(beforeCapture.map(\.sha256), afterCapture.map(\.sha256), "Source files must not be modified")
        XCTAssertEqual(try String(contentsOf: generalFile, encoding: .utf8), originalContent)

        try await repository.close()
    }
}

private actor ImportRefreshFailureRepository: TaskRepository, LegacyImportRepository, RepositoryTestForwarding {
    var underlying: any TaskRepository { base }
    let base: InMemoryRepository
    var failNextSnapshot = false
    init(base: InMemoryRepository) { self.base = base }
    func snapshot() async throws -> RepositorySnapshot {
        if failNextSnapshot { failNextSnapshot = false; throw RepositoryError.invalidValue("injected refresh failure") }
        return await base.snapshot()
    }
    func cacheConfirmed(_ records: [DomainRecord]) async throws { try await base.cacheConfirmed(records) }
    func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) async throws -> OutboxItem { try await base.stage(request, entryId: entryId, createdAt: createdAt) }
    func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) async throws { try await base.transition(entryId, to: state, error: error) }
    func prepareImport(_ bundle: LegacyImportBundle) async throws -> LegacyImportJournal { try await base.prepareImport(bundle) }
    func inspectImport(_ sessionId: DomainID?) async throws -> [LegacyImportJournal] { try await base.inspectImport(sessionId) }
    func applyNextImportBatch(_ sessionId: DomainID, approvedPreviewSha256: String, observedManifestSha256: String?) async throws -> LegacyImportJournal {
        let saved = try await base.applyNextImportBatch(sessionId, approvedPreviewSha256: approvedPreviewSha256, observedManifestSha256: observedManifestSha256)
        failNextSnapshot = true; return saved
    }
    func resumeImport(_ sessionId: DomainID, approvedPreviewSha256: String) async throws -> LegacyImportJournal { try await base.resumeImport(sessionId, approvedPreviewSha256: approvedPreviewSha256) }
    func rollbackImport(_ sessionId: DomainID) async throws -> LegacyImportJournal { try await base.rollbackImport(sessionId) }
}
