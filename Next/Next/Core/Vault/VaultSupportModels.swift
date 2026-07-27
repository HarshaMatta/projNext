import Foundation

nonisolated struct TaskLedgerBatchAppend: Sendable {
    let fileURL: URL
    let lines: [String]
}

nonisolated struct TimeIntervalBlock: Hashable, Codable, Sendable {
    let startHour: Int
    let startMinute: Int
    let endHour: Int
    let endMinute: Int

    var durationInMinutes: Int {
        max(0, endTotalMinutes - startTotalMinutes)
    }

    var rawValue: String {
        "\(Self.timeString(totalMinutes: startTotalMinutes))-\(Self.timeString(totalMinutes: endTotalMinutes))"
    }

    init(startHour: Int, startMinute: Int, endHour: Int, endMinute: Int) {
        self.startHour = startHour
        self.startMinute = startMinute
        self.endHour = endHour
        self.endMinute = endMinute
    }

    init(rawValue: String) {
        let token = rawValue.normalizedWhitespace()
        let components = token.components(separatedBy: "-").map { $0.normalizedWhitespace() }
        let fallbackStart = 0
        let start = components.first.flatMap { Self.minutesSinceMidnight($0) } ?? fallbackStart

        let parsedEnd = components.count == 2
            ? Self.minutesSinceMidnight(components[1], allowsDayBoundary: true)
            : nil
        let end: Int
        if let parsedEnd, parsedEnd > start {
            end = parsedEnd
        } else {
            end = min(start + 60, 24 * 60)
        }

        self.init(
            startHour: start / 60,
            startMinute: start % 60,
            endHour: end / 60,
            endMinute: end % 60
        )
    }

    private var startTotalMinutes: Int {
        (startHour * 60) + startMinute
    }

    private var endTotalMinutes: Int {
        (endHour * 60) + endMinute
    }

    private static func minutesSinceMidnight(_ token: String, allowsDayBoundary: Bool = false) -> Int? {
        let pieces = token.components(separatedBy: ":")
        guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]) else { return nil }
        if allowsDayBoundary, hour == 24, minute == 0 {
            return 24 * 60
        }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour * 60) + minute
    }

    private static func timeString(totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }
}

nonisolated enum ProjectPalette: String, Codable, Sendable, CaseIterable {
    case matcha
    case terracotta
    case slate
    case warmSand
    case dustyRose
    case indigoIris
    case none

    init?(rawValue: String) {
        let normalized = rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        switch normalized {
        case "matcha": self = .matcha
        case "terracotta": self = .terracotta
        case "slate": self = .slate
        case "warmsand": self = .warmSand
        case "dustyrose": self = .dustyRose
        case "indigoiris": self = .indigoIris
        case "none": self = .none
        default: return nil
        }
    }

    init(frontmatterValue: String?) {
        guard let frontmatterValue else {
            self = .none
            return
        }
        self = ProjectPalette(rawValue: frontmatterValue) ?? .none
    }
}

nonisolated enum TaskLifecycleStatus: String, Codable, Sendable {
    case active
    case scheduled
    case completed
}

/// The persisted task priority. `P1` is the highest priority.
nonisolated enum TaskPriority: String, Codable, Sendable, CaseIterable, Comparable {
    case p1 = "P1"
    case p2 = "P2"
    case p3 = "P3"
    case p4 = "P4"

    init?(tokenValue: String) {
        self.init(rawValue: tokenValue.normalizedWhitespace().uppercased())
    }

    var rank: Int {
        switch self {
        case .p1: 1
        case .p2: 2
        case .p3: 3
        case .p4: 4
        }
    }

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool {
        lhs.rank < rhs.rank
    }
}

nonisolated enum TaskFormatWarning: String, Codable, Identifiable, Sendable {
    case invalidDate
    case invalidTime
    case invalidRolled
    case invalidPriority
    case invalidEstimate
    case invalidDeadline
    case invalidTimeZone
    case invalidRecurrenceAnchor
    case invalidCompletedAt

    var id: String { rawValue }

    var label: String {
        switch self {
        case .invalidDate: "Date"
        case .invalidTime: "Time"
        case .invalidRolled: "Rolled"
        case .invalidPriority: "Priority"
        case .invalidEstimate: "Estimate"
        case .invalidDeadline: "Deadline"
        case .invalidTimeZone: "Timezone"
        case .invalidRecurrenceAnchor: "Repeat anchor"
        case .invalidCompletedAt: "Completed at"
        }
    }
}

nonisolated enum RecurrenceAnchor: String, Codable, Sendable, CaseIterable {
    case scheduled
    case completion
}

nonisolated enum RecurrenceFrequency: String, Codable, Sendable, CaseIterable {
    case daily
    case weekly
    case monthly
    case yearly

    init?(tokenValue: String) {
        self.init(rawValue: tokenValue.normalizedWhitespace().lowercased())
    }
}

nonisolated struct TaskItem: Identifiable, Hashable, Sendable {
    let id: String
    /// Persisted task identity. Legacy lines receive one during sanitize-on-load.
    let stableID: String?
    let rawLine: String
    let displayDescription: String
    let projectTitle: String
    let sourceFileURL: URL
    let sourceLineNumber: Int
    let sourceLineHash: String
    let sourceFileModificationDate: Date?
    let isCompletedCheckbox: Bool
    let explicitStatus: TaskLifecycleStatus?
    let effectiveStatus: TaskLifecycleStatus
    let scheduledDate: String?
    let scheduledTimeWindow: String?
    let scheduledTimeBlock: TimeIntervalBlock?
    let rolledCount: Int?
    let isRolled: Bool
    let priority: TaskPriority?
    /// Estimated effort in seconds, persisted in Markdown as an `estimate` token.
    let estimate: TimeInterval?
    let warnings: [TaskFormatWarning]
    let isGeneralTask: Bool
    let parentID: String?
    let subtaskIDs: [String]
    let recurrence: RecurrenceFrequency?
    private let storedTags: [String]
    var tags: [String] { resolvedTags() }
    let links: [URL]
    let deadline: String?
    let timeZoneIdentifier: String?
    let recurrenceAnchor: RecurrenceAnchor
    let completedAt: Date?

    init(
        id: String,
        stableID: String?,
        rawLine: String,
        displayDescription: String,
        projectTitle: String,
        sourceFileURL: URL,
        sourceLineNumber: Int,
        sourceLineHash: String,
        sourceFileModificationDate: Date?,
        isCompletedCheckbox: Bool,
        explicitStatus: TaskLifecycleStatus?,
        effectiveStatus: TaskLifecycleStatus,
        scheduledDate: String?,
        scheduledTimeWindow: String?,
        scheduledTimeBlock: TimeIntervalBlock?,
        rolledCount: Int?,
        isRolled: Bool,
        priority: TaskPriority? = nil,
        estimate: TimeInterval? = nil,
        warnings: [TaskFormatWarning] = [],
        isGeneralTask: Bool = false,
        parentID: String? = nil,
        subtaskIDs: [String] = [],
        recurrence: RecurrenceFrequency? = nil,
        tags: [String] = [],
        links: [URL] = [],
        deadline: String? = nil,
        timeZoneIdentifier: String? = nil,
        recurrenceAnchor: RecurrenceAnchor = .scheduled,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.stableID = stableID
        self.rawLine = rawLine
        self.displayDescription = displayDescription
        self.projectTitle = projectTitle
        self.sourceFileURL = sourceFileURL
        self.sourceLineNumber = sourceLineNumber
        self.sourceLineHash = sourceLineHash
        self.sourceFileModificationDate = sourceFileModificationDate
        self.isCompletedCheckbox = isCompletedCheckbox
        self.explicitStatus = explicitStatus
        self.effectiveStatus = effectiveStatus
        self.scheduledDate = scheduledDate
        self.scheduledTimeWindow = scheduledTimeWindow
        self.scheduledTimeBlock = scheduledTimeBlock
        self.rolledCount = rolledCount
        self.isRolled = isRolled
        self.priority = priority
        self.estimate = estimate
        self.deadline = deadline
        self.timeZoneIdentifier = timeZoneIdentifier
        self.warnings = warnings
        self.isGeneralTask = isGeneralTask
        self.parentID = parentID
        self.subtaskIDs = subtaskIDs
        self.recurrence = recurrence
        self.recurrenceAnchor = recurrenceAnchor
        self.completedAt = completedAt
        self.storedTags = tags
        self.links = links
    }

    var hasScheduledTime: Bool {
        scheduledDate != nil && scheduledTimeWindow != nil
    }

    @inline(never)
    func resolvedTags() -> [String] {
        storedTags
    }

    var scheduledHour: Int? {
        scheduledTimeBlock?.startHour
    }

    var showsFormatWarning: Bool {
        !warnings.isEmpty
    }

    var hasFormatAlert: Bool {
        !warnings.isEmpty
    }
}

nonisolated extension TaskItem {
    func replacingHierarchy(parentID: String?, subtaskIDs: [String]) -> TaskItem {
        TaskItem(id: id, stableID: stableID, rawLine: rawLine, displayDescription: displayDescription, projectTitle: projectTitle, sourceFileURL: sourceFileURL, sourceLineNumber: sourceLineNumber, sourceLineHash: sourceLineHash, sourceFileModificationDate: sourceFileModificationDate, isCompletedCheckbox: isCompletedCheckbox, explicitStatus: explicitStatus, effectiveStatus: effectiveStatus, scheduledDate: scheduledDate, scheduledTimeWindow: scheduledTimeWindow, scheduledTimeBlock: scheduledTimeBlock, rolledCount: rolledCount, isRolled: isRolled, priority: priority, estimate: estimate, warnings: warnings, isGeneralTask: isGeneralTask, parentID: parentID, subtaskIDs: subtaskIDs, recurrence: recurrence, tags: tags, links: links, deadline: deadline, timeZoneIdentifier: timeZoneIdentifier, recurrenceAnchor: recurrenceAnchor, completedAt: completedAt)
    }

    func replacingID(with id: String) -> TaskItem {
        TaskItem(id: id, stableID: stableID, rawLine: rawLine, displayDescription: displayDescription, projectTitle: projectTitle, sourceFileURL: sourceFileURL, sourceLineNumber: sourceLineNumber, sourceLineHash: sourceLineHash, sourceFileModificationDate: sourceFileModificationDate, isCompletedCheckbox: isCompletedCheckbox, explicitStatus: explicitStatus, effectiveStatus: effectiveStatus, scheduledDate: scheduledDate, scheduledTimeWindow: scheduledTimeWindow, scheduledTimeBlock: scheduledTimeBlock, rolledCount: rolledCount, isRolled: isRolled, priority: priority, estimate: estimate, warnings: warnings, isGeneralTask: isGeneralTask, parentID: parentID, subtaskIDs: subtaskIDs, recurrence: recurrence, tags: tags, links: links, deadline: deadline, timeZoneIdentifier: timeZoneIdentifier, recurrenceAnchor: recurrenceAnchor, completedAt: completedAt)
    }

    func replacingSourceFileURL(with sourceFileURL: URL) -> TaskItem {
        TaskItem(id: stableID ?? "\(sourceFileURL.path)#\(sourceLineNumber)", stableID: stableID, rawLine: rawLine, displayDescription: displayDescription, projectTitle: projectTitle, sourceFileURL: sourceFileURL, sourceLineNumber: sourceLineNumber, sourceLineHash: sourceLineHash, sourceFileModificationDate: sourceFileModificationDate, isCompletedCheckbox: isCompletedCheckbox, explicitStatus: explicitStatus, effectiveStatus: effectiveStatus, scheduledDate: scheduledDate, scheduledTimeWindow: scheduledTimeWindow, scheduledTimeBlock: scheduledTimeBlock, rolledCount: rolledCount, isRolled: isRolled, priority: priority, estimate: estimate, warnings: warnings, isGeneralTask: isGeneralTask, parentID: parentID, subtaskIDs: subtaskIDs, recurrence: recurrence, tags: tags, links: links, deadline: deadline, timeZoneIdentifier: timeZoneIdentifier, recurrenceAnchor: recurrenceAnchor, completedAt: completedAt)
    }
}

/// Derives hierarchy solely from Markdown indentation. A task belongs to the
/// closest preceding task in the same ledger with a smaller indentation level.
/// No hierarchy is persisted separately, so external editors remain canonical.
nonisolated enum TaskHierarchyBuilder {
    static func link(_ tasks: [TaskItem]) -> [TaskItem] {
        var parentByID: [String: String] = [:]
        var childrenByID: [String: [String]] = [:]

        let tasksByFile = Dictionary(grouping: tasks, by: { $0.sourceFileURL.standardizedFileURL })
        for fileTasks in tasksByFile.values {
            var stack: [(indentation: Int, id: String)] = []
            for task in fileTasks.sorted(by: { $0.sourceLineNumber < $1.sourceLineNumber }) {
                let indentation = task.rawLine.prefix { $0 == " " || $0 == "\t" }
                    .reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                while let last = stack.last, last.indentation >= indentation {
                    stack.removeLast()
                }
                if let parent = stack.last {
                    parentByID[task.id] = parent.id
                    childrenByID[parent.id, default: []].append(task.id)
                }
                stack.append((indentation, task.id))
            }
        }

        return tasks.map {
            $0.replacingHierarchy(
                parentID: parentByID[$0.id],
                subtaskIDs: childrenByID[$0.id] ?? []
            )
        }
    }
}

nonisolated struct ScheduleBlock: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let interval: TimeIntervalBlock
    let palette: ProjectPalette
    let isCompleted: Bool
    let isGhost: Bool
}

nonisolated struct ProjectTaskGroup: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let tasks: [TaskItem]
}

nonisolated struct ProjectVaultRoute: Hashable, Sendable {
    let title: String
    let noteURL: URL?
    let tasksURL: URL?
}

nonisolated struct VaultSnapshot: Sendable {
    let rootURL: URL
    let generalTasksURL: URL
    let projectRoutes: [ProjectVaultRoute]
}

nonisolated struct ProjectRouteMatch: Sendable {
    let route: ProjectVaultRoute
    let confidence: Double
}

nonisolated struct ConflictSafeLineMutation: Sendable {
    let fileURL: URL
    let lineNumber: Int
    let expectedLineHash: String
    let expectedModificationDate: Date?
    let updatedLine: String
}

nonisolated struct ConflictSafeLineDeletion: Sendable {
    let fileURL: URL
    let lineNumber: Int
    let expectedLineHash: String
    let expectedModificationDate: Date?
}

nonisolated enum ConflictSafeWriteResult: Sendable {
    case success
    case conflict
}

nonisolated struct PendingCheckboxTransfer: Hashable, Sendable {
    let originalLine: String
    let sanitizedLine: String
}

nonisolated struct TimelineSlotIdentifier: Hashable, Sendable {
    let date: String
    let hour: Int
}

nonisolated enum AIConversationRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

nonisolated enum SenderType: String, Codable, Sendable {
    case user
    case assistant
    case system
}

nonisolated enum AITaskProposalOperation: String, Codable, Hashable, Sendable {
    case create
    case scheduleExisting
}

nonisolated struct AITaskProposalItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let displayText: String
    let proposedTaskLine: String
    let preferredProjectTitle: String?
    let isSelected: Bool
    let operation: AITaskProposalOperation
    let sourceStableID: String?

    var targetProject: String {
        let normalizedProject = preferredProjectTitle?.normalizedWhitespace() ?? ""
        return normalizedProject.isEmpty ? "General" : normalizedProject
    }

    init(
        id: UUID = UUID(),
        displayText: String,
        proposedTaskLine: String,
        preferredProjectTitle: String?,
        isSelected: Bool = true,
        operation: AITaskProposalOperation = .create,
        sourceStableID: String? = nil
    ) {
        self.id = id
        self.displayText = displayText
        self.proposedTaskLine = proposedTaskLine
        self.preferredProjectTitle = preferredProjectTitle
        self.isSelected = isSelected
        self.operation = operation
        self.sourceStableID = sourceStableID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayText
        case proposedTaskLine
        case preferredProjectTitle
        case isSelected
        case operation
        case sourceStableID
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        displayText = try container.decode(String.self, forKey: .displayText)
        proposedTaskLine = try container.decode(String.self, forKey: .proposedTaskLine)
        preferredProjectTitle = try container.decodeIfPresent(String.self, forKey: .preferredProjectTitle)
        isSelected = try container.decodeIfPresent(Bool.self, forKey: .isSelected) ?? true
        operation = try container.decodeIfPresent(AITaskProposalOperation.self, forKey: .operation) ?? .create
        sourceStableID = try container.decodeIfPresent(String.self, forKey: .sourceStableID)
    }
}

nonisolated struct AITaskProposal: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let items: [AITaskProposalItem]

    init(id: UUID = UUID(), items: [AITaskProposalItem]) {
        self.id = id
        self.items = items
    }

    init(
        id: UUID = UUID(),
        displayText: String,
        proposedTaskLine: String,
        preferredProjectTitle: String?
    ) {
        self.init(
            id: id,
            items: [
                AITaskProposalItem(
                    id: id,
                    displayText: displayText,
                    proposedTaskLine: proposedTaskLine,
                    preferredProjectTitle: preferredProjectTitle
                )
            ]
        )
    }

    var displayText: String { items.first?.displayText ?? "Task" }
    var proposedTaskLine: String { items.first?.proposedTaskLine ?? "- [ ] Task [status: active]" }
    var preferredProjectTitle: String? { items.first?.preferredProjectTitle }
}

nonisolated struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let sender: SenderType
    let text: String
    let timestamp: Date
    let proposal: AITaskProposal?

    init(
        id: UUID = UUID(),
        sender: SenderType,
        text: String,
        timestamp: Date = .now,
        proposal: AITaskProposal? = nil
    ) {
        self.id = id
        self.sender = sender
        self.text = text
        self.timestamp = timestamp
        self.proposal = proposal
    }
}

nonisolated struct Conversation: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var messages: [ChatMessage]
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        messages: [ChatMessage],
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.updatedAt = updatedAt
    }
}

nonisolated struct AIConversationEntry: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let role: AIConversationRole
    let text: String
    let timestamp: Date
    let proposal: AITaskProposal?

    init(
        id: UUID = UUID(),
        role: AIConversationRole,
        text: String,
        timestamp: Date = .now,
        proposal: AITaskProposal? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
        self.proposal = proposal
    }
}

nonisolated enum AIProviderResponse: Sendable {
    case commentary(String)
    case proposal(AITaskProposal)
}
