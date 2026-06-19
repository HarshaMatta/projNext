import Foundation

nonisolated struct ProjectFrontmatterParser: Sendable {
    private static let boundary = "---"

    func palette(from contents: String) -> ProjectPalette {
        ProjectPalette(frontmatterValue: colorValue(from: contents))
    }

    func palette(at fileURL: URL) -> ProjectPalette {
        ProjectPalette(frontmatterValue: colorValue(at: fileURL))
    }

    func colorValue(at fileURL: URL) -> String? {
        guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer {
            try? fileHandle.close()
        }

        guard let data = try? fileHandle.read(upToCount: 4096),
              let prefixString = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return colorValue(from: prefixString)
    }

    func colorValue(from contents: String) -> String? {
        var iterator = contents.split(separator: "\n", omittingEmptySubsequences: false).makeIterator()
        guard let firstLine = iterator.next()?.trimmingCharacters(in: .whitespacesAndNewlines),
              firstLine == Self.boundary
        else {
            return nil
        }

        while let line = iterator.next() {
            let normalizedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if normalizedLine == Self.boundary {
                return nil
            }

            guard let separatorIndex = normalizedLine.firstIndex(of: ":") else { continue }
            let key = normalizedLine[..<separatorIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            guard key.caseInsensitiveCompare("color") == .orderedSame else { continue }

            let rawValueStart = normalizedLine.index(after: separatorIndex)
            return normalizedLine[rawValueStart...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }

        return nil
    }
}
