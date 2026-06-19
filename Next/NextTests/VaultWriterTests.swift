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
