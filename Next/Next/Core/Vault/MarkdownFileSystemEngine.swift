import Foundation

nonisolated enum MarkdownFileSystemMutationResult: Equatable, Sendable {
    case success(Data)
    case conflict
}

nonisolated struct MarkdownFileSystemEngine: Sendable {
    func replacingLine(
        in fileData: Data,
        lineNumber: Int,
        expectedLineHash: String,
        updatedLine: String
    ) throws -> MarkdownFileSystemMutationResult {
        guard let locatedLine = try locateConflictSafeLine(at: lineNumber, in: fileData) else {
            return .conflict
        }

        guard locatedLine.rawLine.sha256Digest == expectedLineHash else {
            return .conflict
        }

        return .success(replaceLine(in: fileData, range: locatedLine.contentRange, with: updatedLine.normalizedTaskLine))
    }

    /// Fallback for when the stored line number has shifted (e.g. due to concurrent
    /// sanitization inserting/removing lines). Scans every line for the expected SHA-256
    /// hash. If exactly one line matches, replaces it. Returns `.conflict` if zero or
    /// more than one line matches (ambiguous duplicate).
    func replacingLineByHash(
        in fileData: Data,
        expectedLineHash: String,
        updatedLine: String
    ) throws -> MarkdownFileSystemMutationResult {
        var cursor = 0
        var lineStart = 0
        var matchContentRange: Range<Int>? = nil

        while cursor <= fileData.count {
            let isEnd = cursor == fileData.count
            let byte: UInt8 = isEnd ? 0x0A : fileData[cursor]

            if byte == 0x0A || byte == 0x0D || isEnd {
                let contentEnd = cursor
                let lineData = fileData.subdata(in: lineStart..<contentEnd)
                if let rawLine = String(data: lineData, encoding: .utf8),
                   rawLine.sha256Digest == expectedLineHash {
                    if matchContentRange != nil {
                        // Ambiguous: two lines share the same hash — cannot safely identify target
                        return .conflict
                    }
                    matchContentRange = lineStart..<contentEnd
                }

                if !isEnd {
                    cursor += 1
                    if byte == 0x0D, cursor < fileData.count, fileData[cursor] == 0x0A {
                        cursor += 1
                    }
                    lineStart = cursor
                } else {
                    break
                }
            } else {
                cursor += 1
            }
        }

        guard let contentRange = matchContentRange else { return .conflict }
        return .success(replaceLine(in: fileData, range: contentRange, with: updatedLine.normalizedTaskLine))
    }

    func deletingLine(
        in fileData: Data,
        lineNumber: Int,
        expectedLineHash: String
    ) throws -> MarkdownFileSystemMutationResult {
        guard let locatedLine = try locateConflictSafeLine(at: lineNumber, in: fileData) else {
            return .conflict
        }

        guard locatedLine.rawLine.sha256Digest == expectedLineHash else {
            return .conflict
        }

        var updatedData = Data()
        updatedData.reserveCapacity(fileData.count - locatedLine.fullRange.count)
        updatedData.append(fileData.prefix(locatedLine.fullRange.lowerBound))
        updatedData.append(fileData.suffix(from: locatedLine.fullRange.upperBound))
        return .success(updatedData)
    }

    /// Fallback for when the stored line number has shifted (e.g. due to concurrent
    /// iCloud sync inserting/removing lines above the target). Scans every line for
    /// the expected SHA-256 hash. If exactly one line matches, deletes it. Returns
    /// `.conflict` if zero or more than one line matches (ambiguous duplicate).
    func deletingLineByHash(
        in fileData: Data,
        expectedLineHash: String
    ) throws -> MarkdownFileSystemMutationResult {
        var cursor = 0
        var lineStart = 0
        var matchFullRange: Range<Int>? = nil

        while cursor <= fileData.count {
            let isEnd = cursor == fileData.count
            let byte: UInt8 = isEnd ? 0x0A : fileData[cursor]

            if byte == 0x0A || byte == 0x0D || isEnd {
                let contentEnd = cursor
                var lineEnd = cursor
                if !isEnd {
                    lineEnd = cursor + 1
                    if byte == 0x0D, lineEnd < fileData.count, fileData[lineEnd] == 0x0A {
                        lineEnd += 1
                    }
                }
                let lineData = fileData.subdata(in: lineStart..<contentEnd)
                if let rawLine = String(data: lineData, encoding: .utf8),
                   rawLine.sha256Digest == expectedLineHash {
                    if matchFullRange != nil {
                        // Ambiguous: two lines share the same hash — cannot safely identify target
                        return .conflict
                    }
                    matchFullRange = lineStart..<lineEnd
                }

                if !isEnd {
                    cursor = lineEnd
                    lineStart = cursor
                } else {
                    break
                }
            } else {
                cursor += 1
            }
        }

        guard let fullRange = matchFullRange else { return .conflict }
        var updatedData = Data()
        updatedData.reserveCapacity(fileData.count - fullRange.count)
        updatedData.append(fileData.prefix(fullRange.lowerBound))
        updatedData.append(fileData.suffix(from: fullRange.upperBound))
        return .success(updatedData)
    }

    func appendingLine(_ line: String, to existingContents: String) -> String {
        let separator = existingContents.isEmpty || existingContents.hasSuffix("\n") ? "" : "\n"
        return existingContents + separator + line.normalizedTaskLine + "\n"
    }

    func lineHash(in fileData: Data, lineNumber: Int) throws -> String? {
        guard let locatedLine = try locateConflictSafeLine(at: lineNumber, in: fileData) else {
            return nil
        }

        return locatedLine.rawLine.sha256Digest
    }

    private func locateLine(at lineNumber: Int, in fileData: Data) throws -> LocatedMarkdownLine {
        guard lineNumber >= 0 else { throw TaskEngineError.invalidLineIndex(lineNumber) }

        var currentLineIndex = 0
        var lineStart = 0
        var cursor = 0

        while cursor < fileData.count {
            let byte = fileData[cursor]
            if byte == 0x0A || byte == 0x0D {
                let contentEnd = cursor
                cursor += 1
                if byte == 0x0D, cursor < fileData.count, fileData[cursor] == 0x0A {
                    cursor += 1
                }

                if currentLineIndex == lineNumber {
                    return try makeLocatedLine(from: fileData, contentRange: lineStart..<contentEnd, fullRange: lineStart..<cursor)
                }

                currentLineIndex += 1
                lineStart = cursor
                continue
            }

            cursor += 1
        }

        if currentLineIndex == lineNumber {
            return try makeLocatedLine(from: fileData, contentRange: lineStart..<fileData.count, fullRange: lineStart..<fileData.count)
        }

        throw TaskEngineError.lineIndexOutOfBounds(lineNumber)
    }

    private func locateConflictSafeLine(at lineNumber: Int, in fileData: Data) throws -> LocatedMarkdownLine? {
        do {
            return try locateLine(at: lineNumber, in: fileData)
        } catch TaskEngineError.invalidLineIndex, TaskEngineError.lineIndexOutOfBounds {
            return nil
        } catch {
            throw error
        }
    }

    private func makeLocatedLine(from fileData: Data, contentRange: Range<Int>, fullRange: Range<Int>) throws -> LocatedMarkdownLine {
        let lineData = fileData.subdata(in: contentRange)
        guard let rawLine = String(data: lineData, encoding: .utf8) else {
            throw TaskEngineError.invalidTextEncoding
        }

        return LocatedMarkdownLine(contentRange: contentRange, fullRange: fullRange, rawLine: rawLine)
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

nonisolated private struct LocatedMarkdownLine {
    let contentRange: Range<Int>
    let fullRange: Range<Int>
    let rawLine: String
}
