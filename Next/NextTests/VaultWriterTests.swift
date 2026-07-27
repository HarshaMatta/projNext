import XCTest
@testable import Next

final class VaultWriterTests: XCTestCase {
    func testReplaceLinePreservesUnrelatedBytesAndUnicode() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        let original = """
        # Header
        - [ ] café 👩🏽‍💻 日本語 [status: active]
        trailing  text   stays
        """
        try original.write(to: fileURL, atomically: true, encoding: .utf8)

        let writer = VaultWriter()
        let result = try writer.replaceLine(ConflictSafeLineMutation(
            fileURL: fileURL,
            lineNumber: 1,
            expectedLineHash: "- [ ] café 👩🏽‍💻 日本語 [status: active]".sha256Digest,
            expectedModificationDate: nil,
            updatedLine: "- [x] café 👩🏽‍💻 日本語 [status: completed]"
        ))

        XCTAssertEqual(result, .success)
        let updated = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(updated.contains("# Header"), "Unrelated prefix text must be preserved")
        XCTAssertTrue(updated.contains("trailing  text   stays"), "Unrelated spacing must be preserved")
        XCTAssertTrue(updated.contains("👩🏽‍💻 日本語"), "Multi-byte task content must survive replacement")
    }

    func testReplaceLinePreservesCRLFLineEndingsAroundEditedLine() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("Project.tasks.md")
        let original = "alpha\r\n- [ ] beta [status: active]\r\ngamma\r\n"
        try original.write(to: fileURL, atomically: true, encoding: .utf8)

        let writer = VaultWriter()
        let result = try writer.replaceLine(ConflictSafeLineMutation(
            fileURL: fileURL,
            lineNumber: 1,
            expectedLineHash: "- [ ] beta [status: active]".sha256Digest,
            expectedModificationDate: nil,
            updatedLine: "- [x] beta [status: completed]"
        ))

        XCTAssertEqual(result, .success)
        XCTAssertEqual(
            try String(contentsOf: fileURL, encoding: .utf8),
            "alpha\r\n- [x] beta [status: completed]\r\ngamma\r\n",
            "Replacing content must not rewrite CRLF separators"
        )
    }

    func testDeleteLineRemovesOnlyRequestedLine() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("Project.tasks.md")
        try "one\n- [ ] two [status: active]\nthree\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let writer = VaultWriter()
        let result = try writer.deleteLine(ConflictSafeLineDeletion(
            fileURL: fileURL,
            lineNumber: 1,
            expectedLineHash: "- [ ] two [status: active]".sha256Digest,
            expectedModificationDate: nil
        ))

        XCTAssertEqual(result, .success)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "one\nthree\n")
    }

    func testHashConflictRejectsExternalModification() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("Project.tasks.md")
        try "- [ ] original [status: active]\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let writer = VaultWriter()
        let modificationDate = try writer.fileModificationDate(for: fileURL)
        try "- [ ] externally changed [status: active]\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let result = try writer.replaceLine(ConflictSafeLineMutation(
            fileURL: fileURL,
            lineNumber: 0,
            expectedLineHash: "- [ ] original [status: active]".sha256Digest,
            expectedModificationDate: modificationDate,
            updatedLine: "- [x] original [status: completed]"
        ))

        XCTAssertEqual(result, .conflict)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "- [ ] externally changed [status: active]\n")
    }

    func testAppendLinePreservesExistingTextAndAddsSingleSeparator() throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        try "preface without newline".write(to: fileURL, atomically: true, encoding: .utf8)

        let writer = VaultWriter()
        let result = try writer.appendLine("- [ ] next [status: active]", to: fileURL, expectedModificationDate: nil)

        XCTAssertEqual(result, .success)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "preface without newline\n- [ ] next [status: active]\n")
    }

    func testDeleteAndAppendTransactionMovesLineWithoutDuplication() throws {
        let directory = try makeTemporaryDirectory()
        let sourceURL = directory.appendingPathComponent("A.tasks.md")
        let destinationURL = directory.appendingPathComponent("B.tasks.md")
        let movedLine = "- [ ] Move me [status: active] <!-- id: move-id -->"
        try "\(movedLine)\n- [ ] Stay [status: active]\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        try "- [ ] Existing [status: active]\n".write(to: destinationURL, atomically: true, encoding: .utf8)

        let result = try VaultWriter().applyTaskTransaction(
            mutations: [],
            appends: [TaskLedgerBatchAppend(fileURL: destinationURL, lines: [movedLine])],
            deletions: [
                ConflictSafeLineDeletion(
                    fileURL: sourceURL,
                    lineNumber: 0,
                    expectedLineHash: movedLine.sha256Digest,
                    expectedModificationDate: nil
                )
            ],
            inVault: directory
        )

        XCTAssertEqual(result, .success)
        XCTAssertFalse(try String(contentsOf: sourceURL, encoding: .utf8).contains("Move me"))
        XCTAssertEqual(
            try String(contentsOf: destinationURL, encoding: .utf8)
                .components(separatedBy: "move-id").count - 1,
            1
        )
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testDeleteAndAppendTransactionRollsBackAfterDestinationWriteFailure() throws {
        let directory = try makeTemporaryDirectory()
        let sourceURL = directory.appendingPathComponent("A.tasks.md")
        let destinationURL = directory.appendingPathComponent("B.tasks.md")
        let source = "- [ ] Move me [status: active] <!-- id: move-id -->\n"
        let destination = "- [ ] Existing [status: active]\n"
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        try destination.write(to: destinationURL, atomically: true, encoding: .utf8)
        let writer = VaultWriter(fileManager: FailingDataWriteFileManager(failOnWriteNumber: 2))

        XCTAssertThrowsError(
            try writer.applyTaskTransaction(
                mutations: [],
                appends: [
                    TaskLedgerBatchAppend(
                        fileURL: destinationURL,
                        lines: ["- [ ] Move me [status: active] <!-- id: move-id -->"]
                    )
                ],
                deletions: [
                    ConflictSafeLineDeletion(
                        fileURL: sourceURL,
                        lineNumber: 0,
                        expectedLineHash: source.trimmingCharacters(in: .newlines).sha256Digest,
                        expectedModificationDate: nil
                    )
                ],
                inVault: directory
            )
        )

        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), source)
        XCTAssertEqual(try String(contentsOf: destinationURL, encoding: .utf8), destination)
        try VaultTransactionJournalStore.recover(in: directory)
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testDeleteConflictDoesNotCreateDestinationOrJournal() throws {
        let directory = try makeTemporaryDirectory()
        let sourceURL = directory.appendingPathComponent("A.tasks.md")
        let destinationURL = directory.appendingPathComponent("B.tasks.md")
        let source = "- [ ] Externally changed [status: active]\n"
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)

        let result = try VaultWriter().applyTaskTransaction(
            mutations: [],
            appends: [
                TaskLedgerBatchAppend(
                    fileURL: destinationURL,
                    lines: ["- [ ] Stale move [status: active]"]
                )
            ],
            deletions: [
                ConflictSafeLineDeletion(
                    fileURL: sourceURL,
                    lineNumber: 0,
                    expectedLineHash: "- [ ] Original [status: active]".sha256Digest,
                    expectedModificationDate: nil
                )
            ],
            inVault: directory
        )

        XCTAssertEqual(result, .conflict)
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testPreparedTransactionRecoveryRemovesNewDestinationLedger() throws {
        let directory = try makeTemporaryDirectory()
        let destinationURL = directory.appendingPathComponent("New.tasks.md")
        let staged = Data("- [ ] Created during interrupted move [status: active]\n".utf8)
        try staged.write(to: destinationURL)
        _ = try VaultTransactionJournalStore.write(
            VaultTransactionJournal(
                id: UUID(),
                state: .prepared,
                createdAt: .now,
                entries: [
                    .init(relativePath: "New.tasks.md", originalData: nil, stagedData: staged)
                ]
            ),
            in: directory
        )

        try VaultTransactionJournalStore.recover(in: directory)

        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
        XCTAssertTrue(try VaultTransactionJournalStore.journals(in: directory).isEmpty)
    }

    func testConcurrentWorkerAppendsDoNotDropLines() async throws {
        let directory = try makeTemporaryDirectory()
        let fileURL = directory.appendingPathComponent("General.tasks.md")
        try "".write(to: fileURL, atomically: true, encoding: .utf8)

        let worker = BackgroundVaultWorker(
            bookmarkResolver: StaticBookmarkResolver(result: .success(directory)),
            securityScopeManager: AllowingSecurityScopeManager(),
            fileCoordinator: PassthroughFileCoordinator()
        )

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<100 {
                group.addTask {
                    _ = try? await worker.appendLine("- [ ] item \(index) [status: active]", to: fileURL, expectedModificationDate: nil)
                }
            }
        }

        let lines = try String(contentsOf: fileURL, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)

        XCTAssertEqual(lines.count, 100)
        XCTAssertEqual(Set(lines).count, 100, "Concurrent appends should not drop or duplicate task lines")
    }
}

private final class FailingDataWriteFileManager: FileManaging {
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
        try underlying.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
    }

    func fileExists(atPath path: String) -> Bool {
        underlying.fileExists(atPath: path)
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        try underlying.createDirectory(at: url, withIntermediateDirectories: createIntermediates)
    }

    func stringContents(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    func writeString(_ string: String, to url: URL, atomically useAuxiliaryFile: Bool) throws {
        try string.write(to: url, atomically: useAuxiliaryFile, encoding: .utf8)
    }

    func removeItem(at url: URL) throws {
        try underlying.removeItem(at: url)
    }

    func writeData(_ data: Data, to url: URL, atomically: Bool) throws {
        writeCount += 1
        if writeCount == failOnWriteNumber {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try data.write(to: url, options: atomically ? .atomic : [])
    }
}
