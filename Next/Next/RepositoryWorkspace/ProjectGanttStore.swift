import Combine
import Foundation
import NextDomain
import NextStorage

/// Persisted local Gantt span & predecessor links per task.
/// Kept local cleanly outside `TaskContent` so strict V2 remote JSON schemas remain untouched.
struct GanttTaskSpanRecord: Codable, Equatable {
    var start: DateOnly?
    var end: DateOnly?
    var dependsOnTaskIds: [DomainID]
}

struct ResolvedGanttBar: Equatable {
    let taskID: DomainID
    let start: DateOnly?
    let end: DateOnly?
    let isExplicit: Bool

    var hasRange: Bool { start != nil && end != nil }
}

@MainActor
final class ProjectGanttStore: ObservableObject {
    @Published private var records: [String: GanttTaskSpanRecord] = [:]
    private let workspaceKey: String
    private let userDefaults: UserDefaults?

    init(
        subject: UUID? = nil,
        workspaceId: DomainID,
        userDefaults: UserDefaults? = .standard,
        legacyOwnerSubject: UUID? = nil,
        knownTaskIDs: Set<DomainID>? = nil,
        accountStorageRoot: URL? = try? AccountStorageManager.defaultRootDirectory()
    ) {
        let legacyKey = "next.v2.gantt." + workspaceId.rawValue
        if let subject {
            self.workspaceKey = "next.v2.gantt." + subject.uuidString.lowercased() + "." + workspaceId.rawValue
        } else {
            self.workspaceKey = legacyKey
        }
        self.userDefaults = userDefaults
        load(
            subject: subject,
            workspaceId: workspaceId,
            legacyKey: legacyKey,
            legacyOwnerSubject: legacyOwnerSubject,
            knownTaskIDs: knownTaskIDs,
            accountStorageRoot: accountStorageRoot
        )
    }

    func record(for taskID: DomainID) -> GanttTaskSpanRecord {
        records[taskID.rawValue] ?? GanttTaskSpanRecord(start: nil, end: nil, dependsOnTaskIds: [])
    }

    func setRecord(_ record: GanttTaskSpanRecord?, for taskID: DomainID) {
        if let record, record.start != nil || record.end != nil || !record.dependsOnTaskIds.isEmpty {
            records[taskID.rawValue] = record
        } else {
            records.removeValue(forKey: taskID.rawValue)
        }
        persist()
    }

    static func earlier(_ a: DateOnly, _ b: DateOnly) -> DateOnly {
        a.rawValue <= b.rawValue ? a : b
    }

    static func later(_ a: DateOnly, _ b: DateOnly) -> DateOnly {
        a.rawValue >= b.rawValue ? a : b
    }

    func setSpan(taskID: DomainID, start: DateOnly, end: DateOnly, undoController: WorkspaceUndoController? = nil) {
        let clampedEnd = Self.later(start, end)
        let previous = records[taskID.rawValue]
        var next = previous ?? GanttTaskSpanRecord(start: nil, end: nil, dependsOnTaskIds: [])
        next.start = start
        next.end = clampedEnd
        setRecord(next, for: taskID)

        undoController?.register(label: "Updated timeline span") { [weak self] in
            self?.setRecord(previous, for: taskID)
            return true
        }
    }

    func clearSpan(taskID: DomainID, undoController: WorkspaceUndoController? = nil) {
        let previous = records[taskID.rawValue]
        var next = previous ?? GanttTaskSpanRecord(start: nil, end: nil, dependsOnTaskIds: [])
        next.start = nil
        next.end = nil
        setRecord(next, for: taskID)

        undoController?.register(label: "Cleared timeline span") { [weak self] in
            self?.setRecord(previous, for: taskID)
            return true
        }
    }

    func shiftBar(
        taskID: DomainID,
        currentStart: DateOnly,
        currentEnd: DateOnly,
        byDays delta: Int,
        zone: TimeZone,
        undoController: WorkspaceUndoController? = nil
    ) {
        guard delta != 0,
              let newStart = Self.addingDays(delta, to: currentStart, zone: zone),
              let newEnd = Self.addingDays(delta, to: currentEnd, zone: zone) else { return }
        setSpan(taskID: taskID, start: newStart, end: newEnd, undoController: undoController)
    }

    func resizeBar(
        taskID: DomainID,
        currentStart: DateOnly,
        currentEnd: DateOnly,
        leadingDeltaDays: Int,
        trailingDeltaDays: Int,
        zone: TimeZone,
        undoController: WorkspaceUndoController? = nil
    ) {
        let candidateStart = Self.addingDays(leadingDeltaDays, to: currentStart, zone: zone) ?? currentStart
        let candidateEnd = Self.addingDays(trailingDeltaDays, to: currentEnd, zone: zone) ?? currentEnd
        let clampedStart = Self.earlier(candidateStart, currentEnd)
        let clampedEnd = Self.later(candidateEnd, clampedStart)
        setSpan(taskID: taskID, start: clampedStart, end: clampedEnd, undoController: undoController)
    }

    func canAddDependency(taskID: DomainID, predecessorID: DomainID) -> Bool {
        guard taskID != predecessorID else { return false }
        // Prevent cycles: walk predecessors of `predecessorID`
        var visited = Set<DomainID>()
        var stack = [predecessorID]
        while let current = stack.popLast() {
            if current == taskID { return false }
            if visited.insert(current).inserted {
                stack.append(contentsOf: record(for: current).dependsOnTaskIds)
            }
        }
        return true
    }

    func ensureDependency(taskID: DomainID, predecessorID: DomainID) {
        guard canAddDependency(taskID: taskID, predecessorID: predecessorID) else { return }
        var next = record(for: taskID)
        if !next.dependsOnTaskIds.contains(predecessorID) {
            next.dependsOnTaskIds.append(predecessorID)
            setRecord(next, for: taskID)
        }
    }

    func setDependencies(taskID: DomainID, predecessors: [DomainID], undoController: WorkspaceUndoController? = nil) {
        let previous = records[taskID.rawValue]
        var next = previous ?? GanttTaskSpanRecord(start: nil, end: nil, dependsOnTaskIds: [])
        let valid = predecessors.filter { canAddDependency(taskID: taskID, predecessorID: $0) }
        next.dependsOnTaskIds = valid
        setRecord(next, for: taskID)

        undoController?.register(label: "Updated dependencies") { [weak self] in
            self?.setRecord(previous, for: taskID)
            return true
        }
    }

    func toggleDependency(taskID: DomainID, predecessorID: DomainID, undoController: WorkspaceUndoController? = nil) {
        let previous = records[taskID.rawValue]
        var next = previous ?? GanttTaskSpanRecord(start: nil, end: nil, dependsOnTaskIds: [])
        if let idx = next.dependsOnTaskIds.firstIndex(of: predecessorID) {
            next.dependsOnTaskIds.remove(at: idx)
        } else if canAddDependency(taskID: taskID, predecessorID: predecessorID) {
            next.dependsOnTaskIds.append(predecessorID)
        } else {
            return
        }
        setRecord(next, for: taskID)

        undoController?.register(label: "Updated dependency") { [weak self] in
            self?.setRecord(previous, for: taskID)
            return true
        }
    }

    func resolvedBar(
        for task: TaskProjection,
        sessions: [SessionProjection],
        zone: TimeZone
    ) -> ResolvedGanttBar {
        let stored = record(for: task.id)
        if let start = stored.start {
            let end = Self.later(start, stored.end ?? start)
            return ResolvedGanttBar(taskID: task.id, start: start, end: end, isExplicit: true)
        }

        // Fallback 1: derive span from earliest & latest scheduled WorkSessions
        let sessionDays: [DateOnly] = sessions.compactMap { session in
            switch session.timing {
            case let .resolved(start, _, _):
                return try? PlanningDay(containing: start.date, timeZone: zone).date
            case let .legacyLocalUnresolved(localDate, _, _, _):
                return localDate
            }
        }
        if let minDay = sessionDays.min(by: { $0.rawValue < $1.rawValue }),
           let maxDay = sessionDays.max(by: { $0.rawValue < $1.rawValue }) {
            return ResolvedGanttBar(taskID: task.id, start: minDay, end: maxDay, isExplicit: false)
        }

        // Fallback 2: derive span from due date + estimate (capped sensibly to multi-day span)
        if let dueDay = Self.dateOnly(for: task.content.due, zone: zone) {
            let estHours = Double(task.content.estimateSeconds ?? 0) / 3600.0
            let extraDays = max(0, Int(ceil(estHours / 6.0)) - 1)
            let start = Self.addingDays(-min(extraDays, 14), to: dueDay, zone: zone) ?? dueDay
            return ResolvedGanttBar(taskID: task.id, start: start, end: dueDay, isExplicit: false)
        }

        return ResolvedGanttBar(taskID: task.id, start: nil, end: nil, isExplicit: false)
    }

    // MARK: - Persistence & Date Helpers

    static func addingDays(_ delta: Int, to day: DateOnly, zone: TimeZone) -> DateOnly? {
        guard let planningDay = try? PlanningDay(day, timeZone: zone) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        guard let shifted = cal.date(byAdding: .day, value: delta, to: planningDay.interval.start) else { return nil }
        return try? PlanningDay(containing: shifted, timeZone: zone).date
    }

    static func dayDistance(from start: DateOnly, to end: DateOnly, zone: TimeZone) -> Int {
        guard let a = try? PlanningDay(start, timeZone: zone),
              let b = try? PlanningDay(end, timeZone: zone) else { return 0 }
        return Int((b.interval.start.timeIntervalSince(a.interval.start) / 86400.0).rounded())
    }

    static func dateOnly(for due: DueValue?, zone: TimeZone) -> DateOnly? {
        switch due {
        case let .date(d):
            return d
        case let .instant(i):
            return try? PlanningDay(containing: i.date, timeZone: zone).date
        case nil:
            return nil
        }
    }

    private func load(
        subject: UUID?,
        workspaceId: DomainID,
        legacyKey: String,
        legacyOwnerSubject: UUID?,
        knownTaskIDs: Set<DomainID>?,
        accountStorageRoot: URL?
    ) {
        guard let userDefaults else { return }
        if let data = userDefaults.data(forKey: workspaceKey),
           let decoded = try? JSONDecoder().decode([String: GanttTaskSpanRecord].self, from: data) {
            records = decoded
            return
        }
        guard let subject,
              workspaceKey != legacyKey,
              let legacyData = userDefaults.data(forKey: legacyKey),
              let legacyDecoded = try? JSONDecoder().decode([String: GanttTaskSpanRecord].self, from: legacyData),
              Self.canClaimLegacyRecordsUnambiguously(
                subject: subject,
                workspaceId: workspaceId,
                userDefaults: userDefaults,
                explicitOwner: legacyOwnerSubject,
                accountStorageRoot: accountStorageRoot
              ) else {
            return
        }
        let filtered: [String: GanttTaskSpanRecord]
        if let knownTaskIDs {
            let allowed = Set(knownTaskIDs.map(\.rawValue))
            filtered = legacyDecoded.filter { allowed.contains($0.key) }
        } else {
            filtered = legacyDecoded
        }
        records = filtered
        persist()
        userDefaults.removeObject(forKey: legacyKey)
    }

    static func canClaimLegacyRecordsUnambiguously(
        subject: UUID,
        workspaceId: DomainID,
        userDefaults: UserDefaults,
        explicitOwner: UUID? = nil,
        accountStorageRoot: URL? = nil
    ) -> Bool {
        var discoveredSubjects = Set<UUID>()
        if let explicitOwner {
            discoveredSubjects.insert(explicitOwner)
        }
        let rawWorkspace = workspaceId.rawValue
        for key in userDefaults.dictionaryRepresentation().keys {
            if let uuid = parseSubject(fromScopedKey: key, prefix: "next.v2.gantt.", workspaceSuffix: "." + rawWorkspace) {
                discoveredSubjects.insert(uuid)
            } else if let uuid = parseSubject(fromScopedKey: key, prefix: "next.workspace.planning.", workspaceSuffix: "." + rawWorkspace) {
                discoveredSubjects.insert(uuid)
            } else if key.hasPrefix("project-v2-view.") {
                let parts = key.split(separator: ".", omittingEmptySubsequences: false)
                if parts.count >= 5,
                   String(parts[3]) == rawWorkspace,
                   let uuid = UUID(uuidString: String(parts[2])) {
                    discoveredSubjects.insert(uuid)
                }
            }
        }
        if let accountStorageRoot,
           let files = try? FileManager.default.contentsOfDirectory(atPath: accountStorageRoot.path) {
            let safeWorkspace = rawWorkspace.replacingOccurrences(of: "/", with: "_")
            let suffix = "_\(safeWorkspace).sqlite"
            for file in files where file.hasSuffix(suffix) {
                let rawUUID = String(file.dropLast(suffix.count))
                if let uuid = UUID(uuidString: rawUUID) {
                    discoveredSubjects.insert(uuid)
                }
            }
        }
        return discoveredSubjects == [subject]
    }

    private static func parseSubject(fromScopedKey key: String, prefix: String, workspaceSuffix: String) -> UUID? {
        guard key.hasPrefix(prefix), key.hasSuffix(workspaceSuffix) else { return nil }
        let start = key.index(key.startIndex, offsetBy: prefix.count)
        let end = key.index(key.endIndex, offsetBy: -workspaceSuffix.count)
        guard start < end else { return nil }
        return UUID(uuidString: String(key[start..<end]))
    }

    private func persist() {
        guard let userDefaults,
              let data = try? JSONEncoder().encode(records) else { return }
        userDefaults.set(data, forKey: workspaceKey)
    }
}
