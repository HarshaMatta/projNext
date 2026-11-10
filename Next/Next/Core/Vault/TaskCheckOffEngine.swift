import CryptoKit
import Foundation

enum TaskEngineError: Error, LocalizedError, Sendable {
    case invalidLineIndex(Int)
    case lineIndexOutOfBounds(Int)
    case invalidTextEncoding
    case iCloudSyncCollision
    case invalidTaskFormat(String)

    var errorDescription: String? {
        switch self {
        case .invalidLineIndex(let lineIndex):
            return "Invalid line index: \(lineIndex)"
        case .lineIndexOutOfBounds(let lineIndex):
            return "Line index out of bounds: \(lineIndex)"
        case .invalidTextEncoding:
            return "The file could not be decoded as UTF-8 text."
        case .iCloudSyncCollision:
            return "The task line changed on disk before it could be updated."
        case .invalidTaskFormat(let message):
            return message
        }
    }
}

@available(*, deprecated, message: "Use TaskRepository for V2 mutations; Markdown write paths are decommissioned")
final class TaskCheckOffEngine {
    private static let uncheckedPrefixRegex = try! NSRegularExpression(pattern: #"^(\s*)-\s\[(?:\s|/)\]"#)
    private static let checkedPrefixRegex = try! NSRegularExpression(pattern: #"^(\s*)-\s\[(x|X)\]"#)
    private static let activeOrScheduledStatusRegex = try! NSRegularExpression(
        pattern: #"\[status:\s*(active|scheduled)\s*\]"#,
        options: [.caseInsensitive]
    )
    private static let completedStatusRegex = try! NSRegularExpression(
        pattern: #"\[status:\s*completed\s*\]"#,
        options: [.caseInsensitive]
    )

    func toggleTaskCompletion(
        at lineIndex: Int,
        inside fileURL: URL,
        expectedRawString: String,
        completeTask: Bool
    ) throws {
        guard lineIndex >= 0 else {
            throw TaskEngineError.invalidLineIndex(lineIndex)
        }

        let fileData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let locatedLine = try locateLine(at: lineIndex, in: fileData)

        let diskHash = sha256Hex(for: locatedLine.rawLine)
        let expectedHash = sha256Hex(for: expectedRawString)
        guard diskHash == expectedHash else {
            throw TaskEngineError.iCloudSyncCollision
        }

        let updatedLine = try mutateLine(locatedLine.rawLine, completeTask: completeTask)
        let updatedFileData = replaceLine(in: fileData, range: locatedLine.byteRange, with: updatedLine)
        try updatedFileData.write(to: fileURL, options: .atomic)
    }

    private func locateLine(at lineIndex: Int, in fileData: Data) throws -> LocatedLine {
        var currentLineIndex = 0
        var lineStart = 0
        var cursor = 0

        while cursor < fileData.count {
            let byte = fileData[cursor]
            if byte == 0x0A || byte == 0x0D {
                if currentLineIndex == lineIndex {
                    return try makeLocatedLine(from: fileData, range: lineStart..<cursor)
                }

                cursor += 1
                if byte == 0x0D, cursor < fileData.count, fileData[cursor] == 0x0A {
                    cursor += 1
                }

                currentLineIndex += 1
                lineStart = cursor
                continue
            }

            cursor += 1
        }

        if currentLineIndex == lineIndex {
            return try makeLocatedLine(from: fileData, range: lineStart..<fileData.count)
        }

        throw TaskEngineError.lineIndexOutOfBounds(lineIndex)
    }

    private func makeLocatedLine(from fileData: Data, range: Range<Int>) throws -> LocatedLine {
        let lineData = fileData.subdata(in: range)
        guard let rawLine = String(data: lineData, encoding: .utf8) else {
            throw TaskEngineError.invalidTextEncoding
        }

        return LocatedLine(byteRange: range, rawLine: rawLine)
    }

    private func mutateLine(_ rawLine: String, completeTask: Bool) throws -> String {
        if completeTask {
            guard Self.uncheckedPrefixRegex.firstMatch(in: rawLine, range: nsRange(for: rawLine)) != nil else {
                throw TaskEngineError.invalidTaskFormat("Expected an unchecked task line beginning with '- [ ]'.")
            }

            let checkedLine = Self.uncheckedPrefixRegex.stringByReplacingMatches(
                in: rawLine,
                range: nsRange(for: rawLine),
                withTemplate: "$1- [x]"
            )
            let completedLine = Self.activeOrScheduledStatusRegex.stringByReplacingMatches(
                in: checkedLine,
                range: nsRange(for: checkedLine),
                withTemplate: "[status: completed]"
            )

            guard completedLine != checkedLine else {
                throw TaskEngineError.invalidTaskFormat("Expected a '[status: active]' or '[status: scheduled]' token.")
            }

            return completedLine
        }

        guard Self.checkedPrefixRegex.firstMatch(in: rawLine, range: nsRange(for: rawLine)) != nil else {
            throw TaskEngineError.invalidTaskFormat("Expected a completed task line beginning with '- [x]'.")
        }

        let uncheckedLine = Self.checkedPrefixRegex.stringByReplacingMatches(
            in: rawLine,
            range: nsRange(for: rawLine),
            withTemplate: "$1- [ ]"
        )
        let activeLine = Self.completedStatusRegex.stringByReplacingMatches(
            in: uncheckedLine,
            range: nsRange(for: uncheckedLine),
            withTemplate: "[status: active]"
        )

        guard activeLine != uncheckedLine else {
            throw TaskEngineError.invalidTaskFormat("Expected a '[status: completed]' token.")
        }

        return activeLine
    }

    private func replaceLine(in fileData: Data, range: Range<Int>, with updatedLine: String) -> Data {
        var updatedData = Data()
        updatedData.reserveCapacity(fileData.count - range.count + updatedLine.utf8.count)
        updatedData.append(fileData.prefix(range.lowerBound))
        updatedData.append(contentsOf: updatedLine.utf8)
        updatedData.append(fileData.suffix(from: range.upperBound))
        return updatedData
    }

    private func sha256Hex(for source: String) -> String {
        let digest = SHA256.hash(data: Data(source.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func nsRange(for source: String) -> NSRange {
        NSRange(source.startIndex..<source.endIndex, in: source)
    }
}

private struct LocatedLine {
    let byteRange: Range<Int>
    let rawLine: String
}
