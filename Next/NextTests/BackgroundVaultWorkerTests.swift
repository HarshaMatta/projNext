import XCTest
@testable import Next

final class BackgroundVaultWorkerTests: XCTestCase {
    func testReadContentsRequestsICloudDownloadAndThenReadsFile() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        try "- [ ] Downloaded task".write(to: fileURL, atomically: true, encoding: .utf8)
        let ubiquitousManager = SequencedUbiquitousItemManager(statuses: [.notDownloaded, .current])
        let worker = makeWorker(rootURL: directory, ubiquitousManager: ubiquitousManager)

        let contents = try await worker.readContents(of: fileURL)
        XCTAssertEqual(contents, "- [ ] Downloaded task")
        XCTAssertEqual(ubiquitousManager.startDownloadCallCount, 1)
    }

    func testReadContentsThrowsSpecificErrorWhenICloudFileIsUnavailable() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        try "- [ ] Task".write(to: fileURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(
            rootURL: directory,
            ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.unavailable])
        )

        do {
            _ = try await worker.readContents(of: fileURL)
            XCTFail("Expected unavailable iCloud error")
        } catch let error as VaultFileAvailabilityError {
            guard case .unavailable(let unavailableURL) = error else {
                return XCTFail("Expected unavailable error, got \(error)")
            }
            XCTAssertEqual(unavailableURL, fileURL)
        }
    }

    func testReadContentsTimesOutWhenICloudDownloadDoesNotFinish() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        try "- [ ] Task".write(to: fileURL, atomically: true, encoding: .utf8)
        let worker = BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(directory)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: PassthroughFileCoordinator(),
            ubiquitousItemManager: SequencedUbiquitousItemManager(statuses: [.downloading]),
            ubiquitousDownloadTimeout: 0
        )

        do {
            _ = try await worker.readContents(of: fileURL)
            XCTFail("Expected iCloud timeout")
        } catch let error as VaultFileAvailabilityError {
            guard case .downloadTimedOut(let timedOutURL) = error else {
                return XCTFail("Expected timeout error, got \(error)")
            }
            XCTAssertEqual(timedOutURL, fileURL)
        }
    }

    func testCreateProjectFilesCreatesNoteFrontmatterAndTaskLedger() async throws {
        let directory = try makeTemporaryDirectory()
        let worker = makeWorker(
            rootURL: directory,
            ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous])
        )

        try await worker.createProjectFiles(named: "Garden")

        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        let noteURL = projectsURL.appendingPathComponent("Garden.md")
        let tasksURL = projectsURL.appendingPathComponent("Garden.tasks.md")
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "---\ntitle: \"Garden\"\ncolor: matcha\n---\n")
        XCTAssertEqual(try String(contentsOf: tasksURL, encoding: .utf8), "")
    }

    func testCreateProjectFilesPreservesExistingFiles() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let noteURL = projectsURL.appendingPathComponent("Garden.md")
        let tasksURL = projectsURL.appendingPathComponent("Garden.tasks.md")
        try "existing note".write(to: noteURL, atomically: true, encoding: .utf8)
        try "- [ ] Existing task".write(to: tasksURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(
            rootURL: directory,
            ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous])
        )

        try await worker.createProjectFiles(named: "Garden")

        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "existing note")
        XCTAssertEqual(try String(contentsOf: tasksURL, encoding: .utf8), "- [ ] Existing task")
    }

    func testCreateProjectFilesUsesOneRootCoordinatedWrite() async throws {
        let directory = try makeTemporaryDirectory()
        let coordinator = TrackingFileCoordinator()
        let worker = BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(directory)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: coordinator,
            ubiquitousItemManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous])
        )

        try await worker.createProjectFiles(named: "Garden")

        XCTAssertEqual(coordinator.writeURLs, [directory])
    }

    func testRenameProjectPreservesTaskIdentityAndNoteBody() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let stableID = "11111111-1111-1111-1111-111111111111"
        let note = "---\ntitle: \"Garden\"\ncolor: matcha\n---\n\nLong-lived notes.\n"
        let tasks = "- [ ] Plant seeds [status: active] <!-- id: \(stableID) -->\n"
        try note.write(to: projectsURL.appendingPathComponent("Garden.md"), atomically: true, encoding: .utf8)
        try tasks.write(to: projectsURL.appendingPathComponent("Garden.tasks.md"), atomically: true, encoding: .utf8)
        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))

        let result = try await worker.renameProjectFiles(from: "Garden", to: "Back Yard")
        XCTAssertEqual(result, .success)

        XCTAssertFalse(FileManager.default.fileExists(atPath: projectsURL.appendingPathComponent("Garden.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectsURL.appendingPathComponent("Garden.tasks.md").path))
        let renamedNote = try String(contentsOf: projectsURL.appendingPathComponent("Back Yard.md"), encoding: .utf8)
        XCTAssertTrue(renamedNote.contains("title: \"Back Yard\""))
        XCTAssertTrue(renamedNote.contains("Long-lived notes."))
        XCTAssertEqual(try String(contentsOf: projectsURL.appendingPathComponent("Back Yard.tasks.md"), encoding: .utf8), tasks)
    }

    func testRenameProjectRefusesExistingDestinationWithoutChangingFiles() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let sourceURL = projectsURL.appendingPathComponent("Source.tasks.md")
        let destinationURL = projectsURL.appendingPathComponent("Target.tasks.md")
        try "- [ ] Source [status: active]\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        try "- [ ] Target [status: active]\n".write(to: destinationURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))

        do {
            _ = try await worker.renameProjectFiles(from: "Source", to: "Target")
            XCTFail("Expected existing destination to be rejected")
        } catch let error as ProjectMutationError {
            XCTAssertEqual(error, .projectAlreadyExists("Target"))
        }

        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "- [ ] Source [status: active]\n")
        XCTAssertEqual(try String(contentsOf: destinationURL, encoding: .utf8), "- [ ] Target [status: active]\n")
    }

    func testDeleteProjectMovesTasksToGeneralAndPreservesStableIDs() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let stableID = "22222222-2222-2222-2222-222222222222"
        let sourceNoteURL = projectsURL.appendingPathComponent("Garden.md")
        let sourceTasksURL = projectsURL.appendingPathComponent("Garden.tasks.md")
        let generalURL = directory.appendingPathComponent("General.tasks.md")
        try "---\ncolor: matcha\n---\n".write(to: sourceNoteURL, atomically: true, encoding: .utf8)
        try "- [ ] Plant seeds [status: active] <!-- id: \(stableID) -->\n".write(to: sourceTasksURL, atomically: true, encoding: .utf8)
        try "- [ ] Existing [status: active]\n".write(to: generalURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))

        let result = try await worker.deleteProjectFiles(named: "Garden", reassigningTasksTo: "General")
        XCTAssertEqual(result, .success)

        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceNoteURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceTasksURL.path))
        let general = try String(contentsOf: generalURL, encoding: .utf8)
        XCTAssertTrue(general.contains("Existing"))
        XCTAssertTrue(general.contains(stableID))
    }

    func testDeleteProjectRefusesStableIDCollisionWithoutChangingFiles() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let stableID = "33333333-3333-3333-3333-333333333333"
        let sourceURL = projectsURL.appendingPathComponent("Garden.tasks.md")
        let generalURL = directory.appendingPathComponent("General.tasks.md")
        let source = "- [ ] Source [status: active] <!-- id: \(stableID) -->\n"
        let destination = "- [ ] Existing [status: active] <!-- id: \(stableID) -->\n"
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        try destination.write(to: generalURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))

        do {
            _ = try await worker.deleteProjectFiles(named: "Garden", reassigningTasksTo: "General")
            XCTFail("Expected duplicate stable ID to be rejected")
        } catch let error as ProjectMutationError {
            XCTAssertEqual(error, .conflictingTaskIdentity(stableID))
        }

        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), source)
        XCTAssertEqual(try String(contentsOf: generalURL, encoding: .utf8), destination)
    }

    func testAtomicTaskAppendRollsBackEarlierLedgersAfterMidBatchFailure() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let alphaURL = projectsURL.appendingPathComponent("Alpha.tasks.md")
        let betaURL = projectsURL.appendingPathComponent("Beta.tasks.md")
        let generalURL = directory.appendingPathComponent("General.tasks.md")
        let originals = [
            alphaURL: "- [ ] Existing alpha [status: active]\n",
            betaURL: "- [ ] Existing beta [status: active]\n",
            generalURL: "- [ ] Existing general [status: active]\n"
        ]
        for (url, contents) in originals {
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }

        let fileManager = FailingNthWriteFileManager(failOnWriteNumber: 2)
        let coordinator = TrackingFileCoordinator()
        let worker = BackgroundVaultWorker(
            fileManager: fileManager,
            bookmarkResolver: StaticBookmarkResolver(result: .success(directory)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: coordinator,
            ubiquitousItemManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous])
        )

        do {
            try await worker.appendTaskLinesAtomically(
                [
                    TaskLedgerBatchAppend(
                        fileURL: alphaURL,
                        lines: ["- [ ] New alpha [status: active]"]
                    ),
                    TaskLedgerBatchAppend(
                        fileURL: betaURL,
                        lines: ["- [ ] New beta [status: active]"]
                    ),
                    TaskLedgerBatchAppend(
                        fileURL: generalURL,
                        lines: ["- [ ] New general [status: active]"]
                    )
                ]
            )
            XCTFail("Expected the second ledger write to fail")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }

        XCTAssertEqual(coordinator.writeURLs, [directory])
        for (url, originalContents) in originals {
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), originalContents)
        }
    }

    func testPreparedTransactionJournalRestoresStagedLedgerOnRecovery() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let original = Data("- [ ] Original [status: active]\n".utf8)
        let staged = Data("- [ ] Staged [status: scheduled]\n".utf8)
        try original.write(to: fileURL)

        let journal = VaultTransactionJournal(
            id: UUID(),
            state: .prepared,
            createdAt: .now,
            entries: [.init(relativePath: "General.tasks.md", originalData: original, stagedData: staged)]
        )
        _ = try VaultTransactionJournalStore.write(journal, in: directory)
        try staged.write(to: fileURL)

        try VaultTransactionJournalStore.recover(in: directory)

        XCTAssertEqual(try Data(contentsOf: fileURL), original)
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testJournalRecoveryPreservesExternalContentsAndReportsConflict() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let original = Data("- [ ] Original [status: active]\n".utf8)
        let staged = Data("- [ ] Staged [status: scheduled]\n".utf8)
        let external = Data("- [ ] External edit [status: active]\n".utf8)
        try original.write(to: fileURL)
        _ = try VaultTransactionJournalStore.write(
            VaultTransactionJournal(
                id: UUID(), state: .prepared, createdAt: .now,
                entries: [.init(relativePath: "General.tasks.md", originalData: original, stagedData: staged)]
            ),
            in: directory
        )
        try external.write(to: fileURL)

        XCTAssertThrowsError(try VaultTransactionJournalStore.recover(in: directory)) { error in
            guard case VaultTransactionRecoveryError.externalChange(let url) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(url, fileURL)
        }
        XCTAssertEqual(try Data(contentsOf: fileURL), external)
        XCTAssertEqual(try VaultTransactionJournalStore.journals(in: directory).count, 1)
    }

    func testCommittedJournalRecoveryKeepsStagedBytesAndOnlyCleansJournal() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let original = Data("- [ ] Original [status: active]\n".utf8)
        let staged = Data("- [x] Original [status: completed]\n".utf8)
        try staged.write(to: fileURL)
        _ = try VaultTransactionJournalStore.write(
            VaultTransactionJournal(
                id: UUID(), state: .committed, createdAt: .now,
                entries: [.init(relativePath: "General.tasks.md", originalData: original, stagedData: staged)]
            ),
            in: directory
        )

        try VaultTransactionJournalStore.recover(in: directory)

        XCTAssertEqual(try Data(contentsOf: fileURL), staged)
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testMalformedJournalFailsClosedWithoutTouchingLedger() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let contents = Data("- [ ] Keep me\n".utf8)
        try contents.write(to: fileURL)
        let journalDirectory = VaultTransactionJournalStore.directory(in: directory)
        try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
        try Data("not valid json".utf8).write(to: journalDirectory.appendingPathComponent("broken.json"))

        XCTAssertThrowsError(try VaultTransactionJournalStore.recover(in: directory)) { error in
            guard case VaultTransactionRecoveryError.malformedJournal = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fileURL), contents)
    }

    func testReplaceAndAppendTransactionCommitsTogetherAndRemovesJournal() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let stableID = "11111111-1111-1111-1111-111111111111"
        let original = "- [ ] Routine [status: active] [repeat: daily] <!-- id: \(stableID) -->"
        try (original + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))
        let result = try await worker.applyTaskTransaction(
            mutations: [ConflictSafeLineMutation(
                fileURL: fileURL, lineNumber: 0, expectedLineHash: original.sha256Digest,
                expectedModificationDate: nil,
                updatedLine: original.replacingOccurrences(of: "- [ ]", with: "- [x]")
            )],
            appends: [TaskLedgerBatchAppend(
                fileURL: fileURL,
                lines: ["- [ ] Routine [status: active] [repeat: daily] <!-- id: 22222222-2222-2222-2222-222222222222 -->"]
            )]
        )
        XCTAssertEqual(result, .success)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(contents.contains("- [x] Routine"))
        XCTAssertTrue(contents.contains("22222222-2222-2222-2222-222222222222"))
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testLoadSanitizesMissingAndDuplicateStableIDs() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let generalURL = directory.appendingPathComponent("General.tasks.md")
        let repeatedID = "DD4F0E71-9D05-4E9D-BBBE-39683D53FCF2"
        try [
            "- [ ] Legacy task ^legacy",
            "- [ ] First copied [status: active] <!-- id: \(repeatedID) -->",
            "- [ ] Second copied [status: active] <!-- id: \(repeatedID) -->"
        ].joined(separator: "\n").write(to: generalURL, atomically: true, encoding: .utf8)
        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))

        let result = try await worker.loadSnapshotAndParse(rootURL: directory)
        let ids = try result.tasks.map { try XCTUnwrap($0.stableID) }

        XCTAssertEqual(Set(ids).count, 3)
        let contents = try String(contentsOf: generalURL, encoding: .utf8)
        XCTAssertTrue(contents.contains("<!-- id:"))
        XCTAssertTrue(contents.contains("<!-- id:"))
        XCTAssertTrue(contents.contains("^legacy"))
        XCTAssertTrue(contents.split(separator: "\n")[0].hasSuffix("^legacy"))
    }

    func testAppOwnedCoordinatedWriteExcludesItsLedgerPresenterButExternalCoordinatorDoesNot() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        try "- [ ] Existing task [status: active]".write(to: fileURL, atomically: true, encoding: .utf8)
        let presenter = DeletionRecordingFilePresenter(url: fileURL)
        VaultFilePresenterRegistry.shared.register(presenter, for: fileURL)
        NSFileCoordinator.addFilePresenter(presenter)
        defer {
            NSFileCoordinator.removeFilePresenter(presenter)
            VaultFilePresenterRegistry.shared.unregister(presenter, for: fileURL)
        }

        let worker = makeWorker(rootURL: directory, ubiquitousManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous]))
        let result = try await worker.appendLine("- [ ] App-owned write [status: active]", to: fileURL, expectedModificationDate: nil)
        XCTAssertEqual(result, .success)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(presenter.deletionCount, 0)

        let externalDeletion = expectation(description: "external coordinator notifies presenter")
        presenter.onDeletion = { externalDeletion.fulfill() }
        let externalCoordinator = NSFileCoordinator()
        var coordinationError: NSError?
        externalCoordinator.coordinate(writingItemAt: fileURL, options: .forReplacing, error: &coordinationError) { coordinatedURL in
            try? "- [ ] External write [status: active]".write(to: coordinatedURL, atomically: true, encoding: .utf8)
        }
        XCTAssertNil(coordinationError)
        await fulfillment(of: [externalDeletion], timeout: 2)
        XCTAssertEqual(presenter.deletionCount, 1)
    }

    func testRootScopedTransactionExcludesLinkedVaultDirectoryPresenter() async throws {
        let directory = try makeTemporaryDirectory()
        let projectsURL = directory.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsURL, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let original = "- [ ] Existing task [status: active]"
        try original.write(to: fileURL, atomically: true, encoding: .utf8)

        let recorder = VaultPresentationEventRecorder()
        let presenterManager = VaultFilePresenterManager()
        presenterManager.present(ledgerURLs: [fileURL]) { event in
            recorder.append(event)
        }
        defer { presenterManager.stopPresenting() }

        let worker = BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(directory)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: SystemFileCoordinator(),
            ubiquitousItemManager: SequencedUbiquitousItemManager(statuses: [.notUbiquitous])
        )
        let result = try await worker.applyTaskTransaction(
            mutations: [
                ConflictSafeLineMutation(
                    fileURL: fileURL,
                    lineNumber: 0,
                    expectedLineHash: original.sha256Digest,
                    expectedModificationDate: nil,
                    updatedLine: "- [x] Existing task [status: completed]"
                )
            ],
            appends: []
        )

        XCTAssertEqual(result, .success)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(recorder.containsDeletion)
    }

    @MainActor
    func testWorkspaceStoreSurfacesUnavailableICloudFile() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let worker = FakeVaultWorker(
            tasks: [],
            generalTasksURL: fileURL,
            mode: .unavailable(fileURL)
        )
        let store = WorkspaceStore(worker: worker, rolloverScheduler: SpyRolloverScheduler())
        store.applyLinkedVault(rootURL: directory)

        store.reloadVaultContents()
        await waitForAsyncStoreWork()

        XCTAssertEqual(store.vaultAvailabilityState, .unavailable(fileName: "General.tasks.md"))
        XCTAssertEqual(store.bannerMessage, "Vault file is unavailable from iCloud: General.tasks.md")
    }

    private func makeWorker(rootURL: URL, ubiquitousManager: any UbiquitousItemManaging) -> BackgroundVaultWorker {
        BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(rootURL)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: PassthroughFileCoordinator(),
            ubiquitousItemManager: ubiquitousManager
        )
    }
}

private final class DeletionRecordingFilePresenter: NSObject, NSFilePresenter {
    private let itemURL: URL
    let presentedItemOperationQueue = OperationQueue()
    private let lock = NSLock()
    private var _deletionCount = 0
    var onDeletion: (() -> Void)?

    init(url: URL) {
        itemURL = url
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    var presentedItemURL: URL? { itemURL }

    var deletionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _deletionCount
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
        lock.lock()
        _deletionCount += 1
        let callback = onDeletion
        lock.unlock()
        callback?()
        completionHandler(nil)
    }
}

private final class VaultPresentationEventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedEvents: [VaultFilePresentationEvent] = []

    var events: [VaultFilePresentationEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storedEvents
    }

    var containsDeletion: Bool {
        events.contains { event in
            if case .deleted = event { return true }
            return false
        }
    }

    func append(_ event: VaultFilePresentationEvent) {
        lock.lock()
        storedEvents.append(event)
        lock.unlock()
    }
}

private final class SequencedUbiquitousItemManager: UbiquitousItemManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [UbiquitousItemStatus]
    private(set) var startDownloadCallCount = 0

    init(statuses: [UbiquitousItemStatus]) {
        self.statuses = statuses
    }

    func status(for url: URL) throws -> UbiquitousItemStatus {
        lock.lock()
        defer { lock.unlock() }
        guard !statuses.isEmpty else { return .current }
        if statuses.count == 1 { return statuses[0] }
        return statuses.removeFirst()
    }

    func startDownloading(at url: URL) throws {
        lock.lock()
        startDownloadCallCount += 1
        lock.unlock()
    }
}

private final class TrackingFileCoordinator: FileCoordinating {
    private(set) var writeURLs: [URL] = []

    func coordinateRead<T>(at url: URL, block: (URL) throws -> T) throws -> T {
        try block(url)
    }

    func coordinateWrite<T>(at url: URL, block: @escaping (URL) throws -> T) throws -> T {
        writeURLs.append(url)
        return try block(url)
    }
}

private final class FailingNthWriteFileManager: FileManaging {
    private let underlying = FileManager.default
    private let failOnWriteNumber: Int
    private var writeCount = 0

    init(failOnWriteNumber: Int) {
        self.failOnWriteNumber = failOnWriteNumber
    }

    func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        try underlying.attributesOfItem(atPath: path)
    }

    func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions
    ) throws -> [URL] {
        try underlying.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: mask
        )
    }

    func fileExists(atPath path: String) -> Bool {
        underlying.fileExists(atPath: path)
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        try underlying.createDirectory(
            at: url,
            withIntermediateDirectories: createIntermediates
        )
    }

    func stringContents(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    func writeString(_ string: String, to url: URL, atomically useAuxiliaryFile: Bool) throws {
        writeCount += 1
        if writeCount == failOnWriteNumber {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try string.write(to: url, atomically: useAuxiliaryFile, encoding: .utf8)
    }

    func removeItem(at url: URL) throws {
        try underlying.removeItem(at: url)
    }
}
