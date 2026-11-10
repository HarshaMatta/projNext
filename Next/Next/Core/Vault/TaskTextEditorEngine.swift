import Foundation

@available(*, deprecated, message: "Use TaskRepository for V2 mutations; Markdown write paths are decommissioned")
final class TaskTextEditorEngine {
    private static let taskDescriptionRegex = try! NSRegularExpression(
        pattern: #"^(\s*-\s\[(?: |/|x|X)\]\s*)(.*?)(\s*\[.*)?$"#
    )

    func mutateTaskDescription(
        at lineIndex: Int,
        inside fileURL: URL,
        originalLineString: String,
        newTextContent: String
    ) throws {
        guard lineIndex >= 0 else {
            throw TaskEngineError.invalidLineIndex(lineIndex)
        }

        let fileData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let locatedLine = try locateLine(at: lineIndex, in: fileData)

        guard locatedLine.rawLine.sha256Digest == originalLineString.sha256Digest else {
            throw TaskEngineError.iCloudSyncCollision
        }

        let updatedLine = try replacingDescription(in: locatedLine.rawLine, with: newTextContent)
        let updatedFileData = replaceLine(in: fileData, range: locatedLine.byteRange, with: updatedLine)
        try updatedFileData.write(to: fileURL, options: .atomic)
    }

    private func replacingDescription(in rawLine: String, with newTextContent: String) throws -> String {
        let range = NSRange(rawLine.startIndex..<rawLine.endIndex, in: rawLine)
        guard let match = Self.taskDescriptionRegex.firstMatch(in: rawLine, range: range) else {
            throw TaskEngineError.invalidTaskFormat("Expected a markdown task line beginning with '- [ ]' or '- [x]'.")
        }

        guard
            let prefixRange = Range(match.range(at: 1), in: rawLine),
            let descriptionRange = Range(match.range(at: 2), in: rawLine)
        else {
            throw TaskEngineError.invalidTaskFormat("Unable to isolate the editable task description.")
        }

        let prefix = String(rawLine[prefixRange])
        let suffix: String
        if let suffixRange = Range(match.range(at: 3), in: rawLine) {
            suffix = String(rawLine[suffixRange])
        } else {
            suffix = ""
        }

        let normalizedDescription = newTextContent.normalizedWhitespace()
        if descriptionRange.isEmpty && suffix.isEmpty {
            return prefix + normalizedDescription
        }

        return prefix + normalizedDescription + suffix
    }

    private func locateLine(at lineIndex: Int, in fileData: Data) throws -> LocatedTaskLine {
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

    private func makeLocatedLine(from fileData: Data, range: Range<Int>) throws -> LocatedTaskLine {
        let lineData = fileData.subdata(in: range)
        guard let rawLine = String(data: lineData, encoding: .utf8) else {
            throw TaskEngineError.invalidTextEncoding
        }

        return LocatedTaskLine(byteRange: range, rawLine: rawLine)
    }

    private func replaceLine(in fileData: Data, range: Range<Int>, with updatedLine: String) -> Data {
        var updatedData = Data()
        updatedData.reserveCapacity(fileData.count - range.count + updatedLine.utf8.count)
        updatedData.append(fileData.prefix(range.lowerBound))
        updatedData.append(contentsOf: updatedLine.utf8)
        updatedData.append(fileData.suffix(from: range.upperBound))
        return updatedData
    }
}

private struct LocatedTaskLine {
    let byteRange: Range<Int>
    let rawLine: String
}
