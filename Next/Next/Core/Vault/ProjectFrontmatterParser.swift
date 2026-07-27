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

    func allValues(from contents: String) -> [String: String] {
        var result: [String: String] = [:]
        var iterator = contents.split(separator: "\n", omittingEmptySubsequences: false).makeIterator()
        guard let firstLine = iterator.next()?.trimmingCharacters(in: .whitespacesAndNewlines),
              firstLine == Self.boundary
        else {
            return [:]
        }

        while let line = iterator.next() {
            let normalizedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if normalizedLine == Self.boundary {
                break
            }

            guard let separatorIndex = normalizedLine.firstIndex(of: ":") else { continue }
            let key = normalizedLine[..<separatorIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawValueStart = normalizedLine.index(after: separatorIndex)
            let val = normalizedLine[rawValueStart...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            result[String(key)] = String(val)
        }

        return result
    }

    func mutating(contents: String, updates: [String: String]) -> String {
        let isCRLF = contents.contains("\r\n")
        let newline = isCRLF ? "\r\n" : "\n"
        
        let lines = contents.components(separatedBy: newline)
        guard !lines.isEmpty, lines[0].trimmingCharacters(in: .whitespacesAndNewlines) == Self.boundary else {
            // No existing frontmatter, add it
            var newFrontmatter = [Self.boundary]
            for (key, val) in updates.sorted(by: { $0.key < $1.key }) {
                newFrontmatter.append("\(key): \(val)")
            }
            newFrontmatter.append(Self.boundary)
            let frontmatterString = newFrontmatter.joined(separator: newline)
            if contents.isEmpty {
                return frontmatterString + newline
            } else {
                return frontmatterString + newline + contents
            }
        }
        
        var newLines = [String]()
        newLines.append(lines[0])
        
        var i = 1
        var seenKeys = Set<String>()
        var foundEnd = false
        
        while i < lines.count {
            let originalLine = lines[i]
            let normalizedLine = originalLine.trimmingCharacters(in: .whitespacesAndNewlines)
            
            if normalizedLine == Self.boundary {
                for (key, val) in updates.sorted(by: { $0.key < $1.key }) {
                    if !seenKeys.contains(key) {
                        newLines.append("\(key): \(val)")
                    }
                }
                newLines.append(originalLine)
                foundEnd = true
                i += 1
                break
            }
            
            if let separatorIndex = normalizedLine.firstIndex(of: ":") {
                let key = String(normalizedLine[..<separatorIndex].trimmingCharacters(in: .whitespacesAndNewlines))
                seenKeys.insert(key)
                
                if let updatedVal = updates[key] {
                    newLines.append("\(key): \(updatedVal)")
                } else {
                    newLines.append(originalLine)
                }
            } else {
                newLines.append(originalLine)
            }
            
            i += 1
        }
        
        if !foundEnd {
            return contents
        }
        
        while i < lines.count {
            newLines.append(lines[i])
            i += 1
        }
        
        return newLines.joined(separator: newline)
    }
}
