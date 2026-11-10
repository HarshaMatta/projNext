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
            isCompleted: task.isCompleted,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow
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
            scheduledTimeWindow: nil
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
            $0.project.lowercased().contains(query)
        }
    }

    func allEntities() async throws -> [TaskEntity] {
        guard let repo = try? await repositoryProvider.repository(),
              let snapshot = try? await repo.snapshot()
        else {
            return []
        }

        var projectTitles: [DomainID: String] = [:]
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                projectTitles[entity.id] = content.title
            }
        }

        return snapshot.taskProjections.map { projection in
            let project = projection.content.projectId.flatMap { projectTitles[$0] } ?? "General"
            return TaskEntity(from: projection, projectTitle: project)
        }
    }
}

enum TaskIntentError: Error, CustomLocalizedStringResourceConvertible, LocalizedError {
    case missingBookmark
    case taskNotFound
    case writeConflict
    case invalidTaskTitle
    case repositoryUnavailable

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
        }
    }

    var errorDescription: String? {
        String(localized: localizedStringResource)
    }
}
