import XCTest
@testable import Next

final class MarkdownFileSystemEngineTests: XCTestCase {
    func testReplacingLinePreservesCRLFAndUnicodeBytes() throws {
        let engine = MarkdownFileSystemEngine()
        let original = "alpha\r\n- [ ] café 👩🏽‍💻 日本語 [status: active]\r\ngamma\r\n"
        let result = try engine.replacingLine(
            in: Data(original.utf8),
            lineNumber: 1,
            expectedLineHash: "- [ ] café 👩🏽‍💻 日本語 [status: active]".sha256Digest,
            updatedLine: "- [x] café 👩🏽‍💻 日本語 [status: completed]"
        )

        guard case .success(let data) = result else {
            return XCTFail("Expected successful replacement")
        }

        XCTAssertEqual(
            String(decoding: data, as: UTF8.self),
            "alpha\r\n- [x] café 👩🏽‍💻 日本語 [status: completed]\r\ngamma\r\n"
        )
    }

    func testDeletingLinePreservesSurroundingBytes() throws {
        let engine = MarkdownFileSystemEngine()
        let original = "one\n- [ ] two [status: active]\nthree\n"
        let result = try engine.deletingLine(
            in: Data(original.utf8),
            lineNumber: 1,
            expectedLineHash: "- [ ] two [status: active]".sha256Digest
        )

        guard case .success(let data) = result else {
            return XCTFail("Expected successful deletion")
        }

        XCTAssertEqual(String(decoding: data, as: UTF8.self), "one\nthree\n")
    }

    func testAppendingLineAddsOneSeparatorAndNormalizesOnlyAppendedLine() {
        let engine = MarkdownFileSystemEngine()
        let updated = engine.appendingLine(
            "- [ ] next   task [status: active]",
            to: "preface  with   spaces"
        )

        XCTAssertEqual(updated, "preface  with   spaces\n- [ ] next task [status: active]\n")
    }

    func testOutOfBoundsReplacementReturnsConflict() throws {
        let engine = MarkdownFileSystemEngine()
        let result = try engine.replacingLine(
            in: Data("- [ ] only [status: active]\n".utf8),
            lineNumber: 4,
            expectedLineHash: "- [ ] only [status: active]".sha256Digest,
            updatedLine: "- [x] only [status: completed]"
        )

        XCTAssertEqual(result, .conflict)
    }

    func testMalformedUTF8ThrowsInsteadOfReturningConflict() {
        let engine = MarkdownFileSystemEngine()
        let invalidUTF8 = Data([0x2D, 0x20, 0x5B, 0x20, 0x5D, 0x20, 0xFF, 0x0A])

        XCTAssertThrowsError(
            try engine.replacingLine(
                in: invalidUTF8,
                lineNumber: 0,
                expectedLineHash: "unused",
                updatedLine: "- [x] repaired [status: completed]"
            )
        ) { error in
            guard case TaskEngineError.invalidTextEncoding = error else {
                return XCTFail("Expected invalidTextEncoding, got \(error)")
            }
        }
    }
}
