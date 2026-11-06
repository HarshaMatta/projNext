import Foundation
import NextDomain

/// Thin read-only bridge to the exact production V1 parsers. No file writer or workspace load path.
nonisolated enum LegacyVaultImportAdapter {
    static let parserVersion = "next-v1-readonly-1"
    /// Match only the production numeric h/m grammar. Other malformed tokens keep production warnings.
    static func unsafeDurationFields(in rawLine: String) throws -> [String] {
        let tokens = try NSRegularExpression(pattern: #"\[(estimate|spent):\s*([^\]]+)\]"#, options: [.caseInsensitive])
        var unsafe: [String] = []
        for match in tokens.matches(in: rawLine, range: NSRange(rawLine.startIndex..., in: rawLine)) {
            guard let fieldRange = Range(match.range(at: 1), in: rawLine), let valueRange = Range(match.range(at: 2), in: rawLine) else { continue }
            let token = String(rawLine[valueRange]).normalizedWhitespace().lowercased()
            guard let duration = token.wholeMatch(of: /(?:(\d+)h)?(?:(\d+)m)?/) else { continue }
            let field = String(rawLine[fieldRange]).lowercased()
            let hours = duration.1.map { Int($0) } ?? 0, minutes = duration.2.map { Int($0) } ?? 0
            guard let hours, let minutes else { unsafe.append(field); continue }
            guard (hours > 0 || minutes > 0), minutes < 60 else { continue }
            let (hourMinutes, hourOverflow) = hours.multipliedReportingOverflow(by: 60)
            let (totalMinutes, addOverflow) = hourMinutes.addingReportingOverflow(minutes)
            let (seconds, secondOverflow) = totalMinutes.multipliedReportingOverflow(by: 60)
            if hourOverflow || addOverflow || secondOverflow || seconds > 9_007_199_254_740_991 {
                unsafe.append(field)
            }
        }
        return unsafe
    }
    static func capture(rootURL: URL, sourceKey: String, workspaceId: DomainID) throws -> LegacyImportBundle {
        let artifacts = try ReadOnlyLegacySource.capture(rootURL)
        return try map(artifacts: artifacts, sourceKey: sourceKey, workspaceId: workspaceId)
    }
    static func manifest(rootURL: URL) throws -> String {
        try LegacyImportBundle.manifest(artifacts: ReadOnlyLegacySource.capture(rootURL), parserVersion: parserVersion)
    }
    static func map(artifacts: [ImportArtifact], sourceKey: String, workspaceId: DomainID) throws -> LegacyImportBundle {
        let session = ImportEncoding.freshID(), container = ImportEncoding.freshID()
        let parser = MarkdownTaskParser(), frontmatter = ProjectFrontmatterParser()
        var records: [ImportEntity] = [], evidence: [ImportRecordEvidence] = [], exceptions: [ImportException] = []
        var excluded: [ImportExcludedSource] = []
        guard Set(artifacts.map(\.relativePath)).count == artifacts.count else { throw LegacyImportError.invalidBundle("duplicate source path") }
        let artifactByPath = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.relativePath, $0) })
        var texts: [String: String] = [:]
        for artifact in artifacts {
            texts[artifact.relativePath] = String(data: artifact.bytes, encoding: .utf8)
        }
        func omit(_ artifact: ImportArtifact, _ line: Int?, _ raw: String?, _ reason: ImportException.Reason, _ explanation: String, blocking: Bool = false) {
            let id = ImportEncoding.freshID()
            exceptions.append(ImportException(sourceRecordId: id, rawArtifactRef: artifact.id, reason: reason, blocking: blocking))
            excluded.append(ImportExcludedSource(sourceRecordId: id, rawArtifactRef: artifact.id, sourceLineNumber: line, rawLine: raw, explanation: explanation))
        }
        func source(_ id: DomainID, _ artifact: ImportArtifact, _ line: Int, _ raw: String, _ task: TaskItem? = nil, _ warnings: [String] = []) -> ImportRecordEvidence {
            ImportRecordEvidence(importSessionId: session, sourceContainerId: container, sourceRecordId: ImportEncoding.freshID(),
                entityId: id, artifact: artifact, sourceLineNumber: line, rawLine: raw, originalStableId: task?.stableID,
                checkboxCompleted: task?.isCompletedCheckbox ?? false, explicitStatus: task?.explicitStatus?.rawValue, warnings: warnings)
        }
        let projectPaths = artifacts.map(\.relativePath).filter {
            $0.hasPrefix("01_Projects/") && $0.split(separator: "/").count == 2 && $0.hasSuffix(".md")
        }
        func routeName(_ path: String) -> String {
            let file = String(path.dropFirst("01_Projects/".count))
            return String(file.dropLast(file.hasSuffix(".tasks.md") ? ".tasks.md".count : ".md".count))
        }
        let routeNames = Set(projectPaths.map(routeName)).sorted()
        var projectIds: [String: DomainID] = [:]
        for name in routeNames {
            let notePath = "01_Projects/" + name + ".md", ledgerPath = "01_Projects/" + name + ".tasks.md"
            let note = artifactByPath[notePath], ledger = artifactByPath[ledgerPath]
            guard let artifact = note ?? ledger else { continue }
            let id = ImportEncoding.freshID(); projectIds[name] = id
            guard let artifactText = texts[artifact.relativePath] else { throw LegacyImportError.invalidBundle("undecodable project source: " + artifact.relativePath) }
            let text = note.flatMap { texts[$0.relativePath] } ?? ""
            let palette = frontmatter.colorValue(from: text)
            records.append(try ImportEntity(entityType: .project, entityId: id,
                data: ["title": .string(name), "notesMarkdown": .string(text), "palette": palette.map(JSONValue.string) ?? .null]))
            var warnings = frontmatter.allValues(from: text).sorted { $0.key < $1.key }.map { "frontmatter: \($0.key)=\($0.value)" }
            if note == nil { warnings.append("missing_project: title recovered from ledger filename; no title merge") }
            let entry = source(id, artifact, 0, artifactText.components(separatedBy: "\n")[0], nil, warnings)
            evidence.append(entry)
            if note == nil { exceptions.append(ImportException(sourceRecordId: entry.sourceRecordId, rawArtifactRef: artifact.id, reason: .missingProject)) }
        }
        var parsed: [TaskItem] = []
        for artifact in artifacts {
            let path = artifact.relativePath
            let ledger = path == "General.tasks.md" || (path.hasPrefix("01_Projects/") && path.split(separator: "/").count == 2 && path.hasSuffix(".tasks.md"))
            let project = path == "General.tasks.md" ? "General" : routeName(path)
            let isNote = projectPaths.contains(path) && !path.hasSuffix(".tasks.md")
            guard let text = texts[path] else {
                if ledger || isNote { throw LegacyImportError.invalidBundle("undecodable ledger/note: " + path) }
                let interrupted = path.hasSuffix(".tmp") || path.lowercased().contains("journal")
                omit(artifact, nil, nil, interrupted ? .interruptedWrite : .unparsed, "Opaque binary artifact retained byte-for-byte; no text interpretation")
                continue
            }
            for (line, raw) in text.components(separatedBy: "\n").enumerated() where !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if ledger {
                    let unsafe = try unsafeDurationFields(in: raw)
                    if !unsafe.isEmpty {
                        omit(artifact, line, raw, .malformedMetadata,
                            "Blocking unsafe numeric duration (\(unsafe.joined(separator: ", "))): original line retained; production parser not invoked", blocking: true)
                        continue
                    }
                    if let task = parser.parseTaskLine(rawLine: raw, fileURL: URL(fileURLWithPath: "/legacy-source/" + path), lineNumber: line,
                        fileModificationDate: artifact.observedModifiedAt?.date, projectTitle: project, isGeneralTask: path == "General.tasks.md") {
                        guard !task.displayDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            omit(artifact, line, raw, .unparsed, "Empty parsed title; original line retained"); continue
                        }
                        // Must happen before hierarchy linking: V1 stable IDs are not unique.
                        parsed.append(task.replacingID(with: ImportEncoding.freshID().rawValue))
                    } else { omit(artifact, line, raw, .unparsed, "Non-task ledger content retained") }
                } else if isNote {
                    if raw.contains("- [") { omit(artifact, line, raw, .unparsed, "Checkbox remains embedded in project notes; not a ledger task") }
                } else {
                    let interrupted = path.hasSuffix(".tmp") || path.lowercased().contains("journal")
                    omit(artifact, line, raw, interrupted ? .interruptedWrite : .unparsed, interrupted ? "Interrupted-write artifact retained; never recovered" : "Unrecognized source content retained")
                }
            }
        }
        let stableCounts = Dictionary(grouping: parsed.compactMap(\.stableID), by: { $0 }).mapValues(\.count)
        let linked = TaskHierarchyBuilder.link(parsed)
        var sessions: [ImportEntity] = [], sessionEvidence: [ImportRecordEvidence] = []
        for (order, task) in linked.enumerated() {
            let path = String(task.sourceFileURL.path.dropFirst("/legacy-source/".count)), artifact = artifactByPath[path]!
            let id = try DomainID(task.id)
            var warnings = task.warnings.map(\.rawValue)
            if task.stableID == nil { warnings.append("missing_legacy_id: new opaque identity reserved on apply") }
            if let stable = task.stableID, stableCounts[stable, default: 0] > 1 { warnings.append("duplicate_legacy_id: independent source row") }
            let known: Set<String> = ["status", "date", "time", "rolled", "priority", "estimate", "spent", "deadline", "timezone", "repeat", "repeat-anchor", "completed-at"]
            let regex = try NSRegularExpression(pattern: #"\[([A-Za-z][A-Za-z-]*):[^\]]*\]"#)
            for match in regex.matches(in: task.rawLine, range: NSRange(task.rawLine.startIndex..., in: task.rawLine)) {
                if let range = Range(match.range(at: 1), in: task.rawLine) {
                    let key = String(task.rawLine[range]).lowercased()
                    if !known.contains(key) { warnings.append("unknown_metadata: " + key) }
                    if key == "status", task.explicitStatus == nil { warnings.append("invalidStatus") }
                    if key == "repeat", task.recurrence == nil { warnings.append("invalidRecurrence") }
                }
            }
            if task.scheduledDate != nil && task.scheduledTimeBlock == nil { warnings.append("scheduled_date_without_valid_time: evidence only") }
            if task.completedAt != nil && !task.isCompletedCheckbox { warnings.append("completed_timestamp_on_open_checkbox: preserved as evidence only") }
            let completedAt = task.isCompletedCheckbox ? task.completedAt.map { $0.ISO8601Format() } : nil
            var recurrence: JSONValue = .null
            if let frequency = task.recurrence {
                recurrence = .object(["kind": .string("legacy_unlinked"), "frequency": .string(frequency.rawValue),
                    "anchor": .string(task.recurrenceAnchor.rawValue), "timeZoneId": task.timeZoneIdentifier.map(JSONValue.string) ?? .null])
            }
            let data: JSONObject = ["title": .string(task.displayDescription), "descriptionMarkdown": .string(""),
                "projectId": task.isGeneralTask ? .null : projectIds[task.projectTitle].map { .string($0.rawValue) } ?? .null,
                "parentId": task.parentID.map(JSONValue.string) ?? .null, "sortKey": .string(String(format: "%012d", order)),
                "status": .string(task.isCompletedCheckbox ? "completed" : "open"), "completedAt": completedAt.map(JSONValue.string) ?? .null,
                "due": task.deadline.map { .object(["kind": .string("date"), "date": .string($0)]) } ?? .null,
                "priority": task.priority.map { .string($0.rawValue) } ?? .null,
                "estimateSeconds": task.estimate.map { .integer(Int64($0)) } ?? .null, "spentSeconds": task.spent.map { .integer(Int64($0)) } ?? .null,
                "tags": .array(task.resolvedTags().map(JSONValue.string)), "links": .array(task.links.map { .string($0.absoluteString) }), "recurrence": recurrence]
            records.append(try ImportEntity(entityType: .task, entityId: id, data: data))
            let entry = source(id, artifact, task.sourceLineNumber, task.rawLine, task, warnings); evidence.append(entry)
            if !task.warnings.isEmpty || warnings.contains(where: { $0.hasPrefix("unknown_metadata") || $0.hasPrefix("invalid") }) {
                exceptions.append(ImportException(sourceRecordId: entry.sourceRecordId, rawArtifactRef: artifact.id, reason: .malformedMetadata))
            }
            if let stable = task.stableID, stableCounts[stable, default: 0] > 1 {
                exceptions.append(ImportException(sourceRecordId: entry.sourceRecordId, rawArtifactRef: artifact.id, reason: .duplicateLegacyID))
            }
            if let date = task.scheduledDate, let block = task.scheduledTimeBlock {
                let sessionId = ImportEncoding.freshID()
                let timing: JSONObject = ["kind": .string("legacy_local_unresolved"), "localDate": .string(date),
                    "startMinute": .integer(Int64(block.startHour * 60 + block.startMinute)), "endMinute": .integer(Int64(block.endHour * 60 + block.endMinute)),
                    "timeZoneId": task.timeZoneIdentifier.map(JSONValue.string) ?? .null]
                sessions.append(try ImportEntity(entityType: .workSession, entityId: sessionId, data: ["taskId": .string(id.rawValue), "timing": .object(timing)]))
                sessionEvidence.append(source(sessionId, artifact, task.sourceLineNumber, task.rawLine, task, ["legacy_local_unresolved: no inferred instant"]))
            }
        }
        return LegacyImportBundle(importSessionId: session, sourceContainerId: container, workspaceId: workspaceId,
            sourceKey: sourceKey, parserVersion: parserVersion, artifacts: artifacts, records: records + sessions,
            sourceEvidence: evidence + sessionEvidence, exceptions: exceptions, excludedSources: excluded)
    }
}
