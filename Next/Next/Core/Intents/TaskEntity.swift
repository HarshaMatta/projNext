import AppIntents
import CoreSpotlight
import Foundation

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

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(project) • \(status)"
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
        scheduledTimeWindow: String? = nil
    ) {
        self.id = id
        self.title = title
        self.project = project
        self.status = status
        self.isCompleted = isCompleted
        self.scheduledDate = scheduledDate
        self.scheduledTimeWindow = scheduledTimeWindow
    }

    init(from task: TaskItem) {
        let taskID = task.stableID ?? task.id
        self.init(
            id: taskID,
            title: task.displayDescription,
            project: task.projectTitle,
            status: task.effectiveStatus.rawValue,
            isCompleted: task.isCompletedCheckbox || task.effectiveStatus == .completed,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow
        )
    }
}

struct TaskEntityQuery: EntityQuery, EnumerableEntityQuery, EntityStringQuery {
    private let worker: any VaultWorkering
    private let bookmarkResolver: any BookmarkResolving

    init() {
        self.worker = BackgroundVaultWorker()
        self.bookmarkResolver = UserDefaultsBookmarkResolver()
    }

    init(
        worker: any VaultWorkering,
        bookmarkResolver: any BookmarkResolving = UserDefaultsBookmarkResolver()
    ) {
        self.worker = worker
        self.bookmarkResolver = bookmarkResolver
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
            $0.project.lowercased().contains(query)
        }
    }

    func allEntities() async throws -> [TaskEntity] {
        guard let rootURL = try? bookmarkResolver.resolvedVaultURL() else {
            return []
        }
        let (tasks, _, _) = try await worker.loadSnapshotAndParse(rootURL: rootURL)
        return tasks.compactMap { task in
            // Per design confirmation: require stableID for intent entity identity.
            // Tasks without stableID are sanitized on load path, but if one lacks stableID it is skipped.
            guard task.stableID != nil else { return nil }
            return TaskEntity(from: task)
        }
    }
}

enum TaskIntentError: Error, CustomLocalizedStringResourceConvertible, LocalizedError {
    case missingBookmark
    case taskNotFound
    case writeConflict
    case invalidTaskTitle

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .missingBookmark:
            return "The Next vault is not linked or accessible."
        case .taskNotFound:
            return "The specified task could not be found in the vault."
        case .writeConflict:
            return "The task file was modified concurrently. Please try again."
        case .invalidTaskTitle:
            return "Task title cannot be empty."
        }
    }

    var errorDescription: String? {
        String(localized: localizedStringResource)
    }
}
