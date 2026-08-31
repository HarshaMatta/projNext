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
    case invalidSpent
    case invalidDeadline
    case invalidTimeZone
    case invalidRecurrenceAnchor
    case invalidCompletedAt
    case completionMismatch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .invalidDate: "Date"
        case .invalidTime: "Time"
        case .invalidRolled: "Rolled"
        case .invalidPriority: "Priority"
        case .invalidEstimate: "Estimate"
        case .invalidSpent: "Spent"
        case .invalidDeadline: "Deadline"
        case .invalidTimeZone: "Timezone"
        case .invalidRecurrenceAnchor: "Repeat anchor"
        case .invalidCompletedAt: "Completed at"
        case .completionMismatch: "Checkbox/status"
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
    /// Actual effort spent in seconds, persisted in Markdown as a `spent` token.
    let spent: TimeInterval?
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
        spent: TimeInterval? = nil,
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
        self.spent = spent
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

    /// Checkbox-backed completion truth used by every UI and projection.
    ///
    /// `effectiveStatus` remains useful for active/scheduled lifecycle state, but must
    /// never independently make an unchecked Markdown task appear completed.
    var isCompleted: Bool {
        isCompletedCheckbox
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
        TaskItem(id: id, stableID: stableID, rawLine: rawLine, displayDescription: displayDescription, projectTitle: projectTitle, sourceFileURL: sourceFileURL, sourceLineNumber: sourceLineNumber, sourceLineHash: sourceLineHash, sourceFileModificationDate: sourceFileModificationDate, isCompletedCheckbox: isCompletedCheckbox, explicitStatus: explicitStatus, effectiveStatus: effectiveStatus, scheduledDate: scheduledDate, scheduledTimeWindow: scheduledTimeWindow, scheduledTimeBlock: scheduledTimeBlock, rolledCount: rolledCount, isRolled: isRolled, priority: priority, estimate: estimate, spent: spent, warnings: warnings, isGeneralTask: isGeneralTask, parentID: parentID, subtaskIDs: subtaskIDs, recurrence: recurrence, tags: tags, links: links, deadline: deadline, timeZoneIdentifier: timeZoneIdentifier, recurrenceAnchor: recurrenceAnchor, completedAt: completedAt)
    }

    func replacingID(with id: String) -> TaskItem {
        TaskItem(id: id, stableID: stableID, rawLine: rawLine, displayDescription: displayDescription, projectTitle: projectTitle, sourceFileURL: sourceFileURL, sourceLineNumber: sourceLineNumber, sourceLineHash: sourceLineHash, sourceFileModificationDate: sourceFileModificationDate, isCompletedCheckbox: isCompletedCheckbox, explicitStatus: explicitStatus, effectiveStatus: effectiveStatus, scheduledDate: scheduledDate, scheduledTimeWindow: scheduledTimeWindow, scheduledTimeBlock: scheduledTimeBlock, rolledCount: rolledCount, isRolled: isRolled, priority: priority, estimate: estimate, spent: spent, warnings: warnings, isGeneralTask: isGeneralTask, parentID: parentID, subtaskIDs: subtaskIDs, recurrence: recurrence, tags: tags, links: links, deadline: deadline, timeZoneIdentifier: timeZoneIdentifier, recurrenceAnchor: recurrenceAnchor, completedAt: completedAt)
    }

    func replacingSourceFileURL(with sourceFileURL: URL) -> TaskItem {
        TaskItem(id: stableID ?? "\(sourceFileURL.path)#\(sourceLineNumber)", stableID: stableID, rawLine: rawLine, displayDescription: displayDescription, projectTitle: projectTitle, sourceFileURL: sourceFileURL, sourceLineNumber: sourceLineNumber, sourceLineHash: sourceLineHash, sourceFileModificationDate: sourceFileModificationDate, isCompletedCheckbox: isCompletedCheckbox, explicitStatus: explicitStatus, effectiveStatus: effectiveStatus, scheduledDate: scheduledDate, scheduledTimeWindow: scheduledTimeWindow, scheduledTimeBlock: scheduledTimeBlock, rolledCount: rolledCount, isRolled: isRolled, priority: priority, estimate: estimate, spent: spent, warnings: warnings, isGeneralTask: isGeneralTask, parentID: parentID, subtaskIDs: subtaskIDs, recurrence: recurrence, tags: tags, links: links, deadline: deadline, timeZoneIdentifier: timeZoneIdentifier, recurrenceAnchor: recurrenceAnchor, completedAt: completedAt)
    }

    func replacingPersistenceMetadata(with persistedTask: TaskItem) -> TaskItem {
        TaskItem(
            id: id,
            stableID: stableID ?? persistedTask.stableID,
            rawLine: rawLine,
            displayDescription: displayDescription,
            projectTitle: projectTitle,
            sourceFileURL: persistedTask.sourceFileURL,
            sourceLineNumber: persistedTask.sourceLineNumber,
            sourceLineHash: persistedTask.sourceLineHash,
            sourceFileModificationDate: persistedTask.sourceFileModificationDate,
            isCompletedCheckbox: isCompletedCheckbox,
            explicitStatus: explicitStatus,
            effectiveStatus: effectiveStatus,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: scheduledTimeWindow,
            scheduledTimeBlock: scheduledTimeBlock,
            rolledCount: rolledCount,
            isRolled: isRolled,
            priority: priority,
            estimate: estimate,
            spent: spent,
            warnings: warnings,
            isGeneralTask: persistedTask.isGeneralTask,
            parentID: parentID,
            subtaskIDs: subtaskIDs,
            recurrence: recurrence,
            tags: tags,
            links: links,
            deadline: deadline,
            timeZoneIdentifier: timeZoneIdentifier,
            recurrenceAnchor: recurrenceAnchor,
            completedAt: completedAt
        )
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
    case completeExisting
    case reopenExisting
    case createProject
    case renameProject
    case deleteProject
}

nonisolated extension AITaskProposalOperation {
    var isProjectMutation: Bool {
        switch self {
        case .createProject, .renameProject, .deleteProject: true
        default: false
        }
    }
}

nonisolated enum AITaskProposalDisposition: String, Codable, Hashable, Sendable {
    case pending
    case approved
    case discarded
}

nonisolated enum AIProposalValidationState: String, Codable, Hashable, Sendable {
    case verified
    case needsReview
    case unresolved
}

nonisolated enum AIProposalValidationSeverity: String, Codable, Hashable, Sendable {
    case warning
    case blocking
}

nonisolated struct AIProposalValidationIssue: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let code: String
    let message: String
    let severity: AIProposalValidationSeverity
    let itemID: UUID?

    init(
        id: UUID = UUID(),
        code: String,
        message: String,
        severity: AIProposalValidationSeverity,
        itemID: UUID? = nil
    ) {
        self.id = id
        self.code = code
        self.message = message
        self.severity = severity
        self.itemID = itemID
    }
}

nonisolated struct AIProposalProvenance: Codable, Hashable, Sendable {
    let providerID: String
    let modelName: String
    let requestHash: String
}

nonisolated struct AITaskProposalScopeMetadata: Codable, Hashable, Sendable {
    let scope: ResolvedTaskScope
    let requestedCount: Int?
    let resolvedCount: Int

    init(scope: ResolvedTaskScope, requestedCount: Int?, resolvedCount: Int) {
        self.scope = scope
        self.requestedCount = requestedCount
        self.resolvedCount = resolvedCount
    }
}

nonisolated struct AITaskProposalItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var displayText: String
    var proposedTaskLine: String
    var preferredProjectTitle: String?
    let isSelected: Bool
    let operation: AITaskProposalOperation
    let sourceStableID: String?
    let sourceProjectTitle: String?
    let destinationProjectTitle: String?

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
        operation: AITaskProposalOperation,
        sourceStableID: String? = nil,
        sourceProjectTitle: String? = nil,
        destinationProjectTitle: String? = nil
    ) {
        self.id = id
        self.displayText = displayText
        self.proposedTaskLine = proposedTaskLine
        self.preferredProjectTitle = preferredProjectTitle
        self.isSelected = isSelected
        self.operation = operation
        self.sourceStableID = sourceStableID
        self.sourceProjectTitle = sourceProjectTitle
        self.destinationProjectTitle = destinationProjectTitle
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayText
        case proposedTaskLine
        case preferredProjectTitle
        case isSelected
        case operation
        case sourceStableID
        case sourceProjectTitle
        case destinationProjectTitle
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        displayText = try container.decode(String.self, forKey: .displayText)
        proposedTaskLine = try container.decode(String.self, forKey: .proposedTaskLine)
        preferredProjectTitle = try container.decodeIfPresent(String.self, forKey: .preferredProjectTitle)
        isSelected = try container.decodeIfPresent(Bool.self, forKey: .isSelected) ?? true
        // Compatibility migration for conversations persisted before proposal
        // operations became compiler-required at construction sites.
        operation = try container.decodeIfPresent(AITaskProposalOperation.self, forKey: .operation) ?? .create
        sourceStableID = try container.decodeIfPresent(String.self, forKey: .sourceStableID)
        sourceProjectTitle = try container.decodeIfPresent(String.self, forKey: .sourceProjectTitle)
        destinationProjectTitle = try container.decodeIfPresent(String.self, forKey: .destinationProjectTitle)
    }
}

nonisolated struct AITaskProposal: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let items: [AITaskProposalItem]
    let disposition: AITaskProposalDisposition
    let scopeMetadata: AITaskProposalScopeMetadata?
    let rationale: String?
    let provenance: AIProposalProvenance?
    let validationIssues: [AIProposalValidationIssue]
    let createdAt: Date
    let updatedAt: Date

    var validationState: AIProposalValidationState {
        if validationIssues.contains(where: { $0.severity == .blocking }) { return .unresolved }
        if !validationIssues.isEmpty { return .needsReview }
        return .verified
    }

    init(
        id: UUID = UUID(),
        items: [AITaskProposalItem],
        disposition: AITaskProposalDisposition = .pending,
        scopeMetadata: AITaskProposalScopeMetadata? = nil,
        rationale: String? = nil,
        provenance: AIProposalProvenance? = nil,
        validationIssues: [AIProposalValidationIssue] = [],
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.items = items
        self.disposition = disposition
        self.scopeMetadata = scopeMetadata
        self.rationale = rationale
        self.provenance = provenance
        self.validationIssues = validationIssues
        self.createdAt = createdAt
        self.updatedAt = updatedAt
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
                    preferredProjectTitle: preferredProjectTitle,
                    operation: .create
                )
            ]
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case items
        case disposition
        case scopeMetadata
        case rationale
        case provenance
        case validationIssues
        case createdAt
        case updatedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        items = try container.decode([AITaskProposalItem].self, forKey: .items)
        disposition = try container.decodeIfPresent(AITaskProposalDisposition.self, forKey: .disposition) ?? .pending
        scopeMetadata = try container.decodeIfPresent(AITaskProposalScopeMetadata.self, forKey: .scopeMetadata)
        rationale = try container.decodeIfPresent(String.self, forKey: .rationale)
        provenance = try container.decodeIfPresent(AIProposalProvenance.self, forKey: .provenance)
        validationIssues = try container.decodeIfPresent([AIProposalValidationIssue].self, forKey: .validationIssues) ?? []
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    var displayText: String { items.first?.displayText ?? "Task" }
    var proposedTaskLine: String { items.first?.proposedTaskLine ?? "- [ ] Task [status: active]" }
    var preferredProjectTitle: String? { items.first?.preferredProjectTitle }
}

nonisolated enum AIRequestKind: String, Codable, Hashable, Sendable {
    case conversation
    case taskExtraction
}

nonisolated enum AIRequestFailureKind: String, Codable, Hashable, Sendable {
    case authentication
    case rateLimited
    case connectivity
    case providerRejected
    case malformedResponse
    case unavailableModel
    case budgetExceeded
}

nonisolated struct AIRequestFailure: Codable, Hashable, Sendable {
    let kind: AIRequestFailureKind
    let originalPrompt: String
    let statusCode: Int?

    init(kind: AIRequestFailureKind, originalPrompt: String, statusCode: Int? = nil) {
        self.kind = kind
        self.originalPrompt = originalPrompt
        self.statusCode = statusCode
    }

    var allowsRetry: Bool {
        switch kind {
        case .rateLimited, .connectivity, .malformedResponse:
            true
        case .providerRejected:
            statusCode.map { $0 >= 500 } ?? false
        case .authentication, .unavailableModel, .budgetExceeded:
            false
        }
    }

    var message: String {
        switch kind {
        case .authentication:
            "Your provider rejected the API key. Check AI provider settings and try again."
        case .rateLimited:
            "The provider is rate limiting requests right now. You can retry shortly."
        case .connectivity:
            "Next couldn't reach the AI provider. Check your connection and retry."
        case .providerRejected:
            "The AI provider couldn't complete this request."
        case .malformedResponse:
            "The provider returned an invalid structured response. You can retry the request."
        case .unavailableModel:
            "The selected AI model is unavailable. Check AI settings or model availability."
        case .budgetExceeded:
            "The configured AI usage limit has been reached. Check AI settings before trying again."
        }
    }
}

nonisolated struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let sender: SenderType
    let text: String
    let timestamp: Date
    let proposal: AITaskProposal?
    let failure: AIRequestFailure?

    init(
        id: UUID = UUID(),
        sender: SenderType,
        text: String,
        timestamp: Date = .now,
        proposal: AITaskProposal? = nil,
        failure: AIRequestFailure? = nil
    ) {
        self.id = id
        self.sender = sender
        self.text = text
        self.timestamp = timestamp
        self.proposal = proposal
        self.failure = failure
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
    case commentaryFallback(text: String, originalIntent: AIRequestKind)
    case proposal(AITaskProposal)
}
