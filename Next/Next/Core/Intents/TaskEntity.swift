import AppIntents
import CoreSpotlight
import Foundation
import NextDomain
import NextStorage

struct TaskEntity: AppEntity, IndexedEntity, Sendable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task")
    static var defaultQuery = TaskEntityQuery()

    var id: String
    var title: String
    var project: String
    var status: String
    var isCompleted: Bool
    var scheduledDate: String?
    var scheduledTimeWindow: String?
    var priority: String?
    var tags: [String]
    var deadline: String?
    var synchronizationStatus: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(project) • \(status) • \(synchronizationStatus)"
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let set = CSSearchableItemAttributeSet(contentType: .text)
        set.title = title
        let datePart = scheduledDate != nil ? " • \(scheduledDate!)" : ""
        set.contentDescription = "\(project) • \(status)\(datePart)"
        set.displayName = title
        return set
    }

    var hideInSpotlight: Bool {
        false
    }

    init(
        id: String,
        title: String,
        project: String,
        status: String,
        isCompleted: Bool,
        scheduledDate: String? = nil,
        scheduledTimeWindow: String? = nil,
        priority: String? = nil,
        tags: [String] = [],
        deadline: String? = nil,
        synchronizationStatus: String = "confirmed"
    ) {
        self.id = id
        self.title = title
        self.project = project
        self.status = status
        self.isCompleted = isCompleted
        self.scheduledDate = scheduledDate
        self.scheduledTimeWindow = scheduledTimeWindow
        self.priority = priority
        self.tags = tags
        self.deadline = deadline
        self.synchronizationStatus = synchronizationStatus
    }

    init(from task: TaskItem) {
        let taskID = task.stableID ?? task.id
        self.init(
            id: taskID,
            title: task.displayDescription,
            project: task.projectTitle,
            status: task.effectiveStatus.rawValue,
            isCompleted: task.isCompleted,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            priority: task.priority?.rawValue,
            tags: task.tags,
            deadline: task.deadline
        )
    }

    init(from projection: TaskProjection, projectTitle: String = "General") {
        var scheduledDate: String?
        if let due = projection.content.due {
            switch due {
            case let .date(d):
                scheduledDate = d.rawValue
            case let .instant(i):
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd"
                scheduledDate = f.string(from: i.date)
            }
        }
        self.init(
            id: projection.id.rawValue,
            title: projection.content.title,
            project: projectTitle,
            status: projection.content.status.rawValue,
            isCompleted: projection.content.status == .completed,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: nil,
            priority: projection.content.priority?.rawValue,
            tags: [],
            deadline: nil,
            synchronizationStatus: projection.pendingState?.rawValue ?? "confirmed"
        )
    }
}

struct TaskEntityQuery: EntityQuery, EnumerableEntityQuery, EntityStringQuery {
    private let repositoryProvider: any RepositoryProviding

    init() {
        self.repositoryProvider = AppGroupRepositoryProvider.shared
    }

    init(repositoryProvider: any RepositoryProviding) {
        self.repositoryProvider = repositoryProvider
    }

    init(repository: any TaskRepository) {
        self.repositoryProvider = StaticRepositoryProvider(repository: repository)
    }

    func entities(for ids: [String]) async throws -> [TaskEntity] {
        let all = try await allEntities()
        let idSet = Set(ids)
        return all.filter { idSet.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [TaskEntity] {
        let all = try await allEntities()
        let query = string.lowercased()
        return all.filter {
            $0.title.lowercased().contains(query) ||
            $0.project.lowercased().contains(query) ||
            $0.tags.contains { $0.lowercased().contains(query) }
        }
    }

    func allEntities() async throws -> [TaskEntity] {
        guard let session = try? await IntentRepositorySession.open(repositoryProvider) else { return [] }
        let snapshot = session.snapshot

        var projectTitles: [DomainID: String] = [:]
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                projectTitles[entity.id] = content.title
            }
        }

        try session.validate()
        return snapshot.taskProjections.map { projection in
            let project = projection.content.projectId.flatMap { projectTitles[$0] } ?? "General"
            return TaskEntity(from: projection, projectTitle: project)
        }
    }
}

enum TaskIntentError: Error, CustomLocalizedStringResourceConvertible, LocalizedError, Sendable, Equatable {
    case missingBookmark
    case taskNotFound
    case writeConflict
    case invalidTaskTitle
    case repositoryUnavailable
    case titleExceedsLengthLimit(count: Int, maximum: Int)
    case deviceLockedOrUnavailable
    case invalidDate(String)
    case invalidTime(String)
    case invalidPriority(String)
    case invalidTag(String)
    case tooManyTags(count: Int, maximum: Int)
    case malformedBatchPayload(String)
    case validationFailed(String)
    case emptyBatch
    case storageUnavailable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .missingBookmark:
            return "The Next repository is not accessible."
        case .taskNotFound:
            return "The specified task could not be found."
        case .writeConflict:
            return "The task was modified concurrently. Please try again."
        case .invalidTaskTitle:
            return "Task title cannot be empty."
        case .repositoryUnavailable:
            return "The Next task repository could not be opened."
        case .titleExceedsLengthLimit(let count, let max):
            return "Task title is too long (\(count) characters). The maximum allowed is \(max) characters."
        case .deviceLockedOrUnavailable:
            return "Next cannot access your tasks while the device is locked. Please unlock your device."
        case .invalidDate(let date):
            return "Scheduled date '\(date)' is invalid (expected format YYYY-MM-DD)."
        case .invalidTime(let time):
            return "Scheduled time '\(time)' is invalid (expected format HH:MM or HH:MM-HH:MM)."
        case .invalidPriority(let prio):
            return "The priority '\(prio)' is invalid. Expected P1, P2, P3, or P4."
        case .invalidTag(let tag):
            return "The tag '\(tag)' contains invalid characters. Use alphanumeric, hyphen or underscore."
        case .tooManyTags(let count, let max):
            return "Too many tags specified (\(count)). Maximum allowed is \(max)."
        case .malformedBatchPayload(let detail):
            return "The batch update payload is invalid: \(detail)"
        case .validationFailed(let reason):
            return "Task input validation failed: \(reason)"
        case .emptyBatch:
            return "No operations were provided in the batch update payload."
        case .storageUnavailable:
            return "Next storage is temporarily unavailable. Please try again."
        }
    }

    var errorDescription: String? {
        String(localized: localizedStringResource)
    }

    static func mapVaultError(_ error: Error) -> TaskIntentError {
        if let taskErr = error as? TaskIntentError {
            return taskErr
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == 257 {
            return .deviceLockedOrUnavailable
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == 13 || nsError.code == 1) {
            return .deviceLockedOrUnavailable
        }
        let errorDesc = nsError.localizedDescription.lowercased()
        if errorDesc.contains("locked") || errorDesc.contains("permission") {
            return .deviceLockedOrUnavailable
        }
        return .deviceLockedOrUnavailable
    }
}
