import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct CreateTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Create Task"
    static var description = IntentDescription("Creates a new task in Next.")

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Project")
    var projectTitle: String?

    @Parameter(title: "Scheduled Date")
    var scheduledDate: String?

    @Parameter(title: "Scheduled Time")
    var scheduledTimeWindow: String?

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

    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw TaskIntentError.invalidTaskTitle
        }

        guard let repo = try? await repositoryProvider.repository(),
              let snapshot = try? await repo.snapshot()
        else {
            throw TaskIntentError.repositoryUnavailable
        }

        var resolvedProjectId: DomainID?
        var resolvedProjectName = "General"

        if let pTitle = projectTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pTitle.isEmpty,
           pTitle.caseInsensitiveCompare("General") != .orderedSame,
           pTitle.caseInsensitiveCompare("Inbox") != .orderedSame {
            // Find existing project in snapshot
            for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
                if case let .project(content) = entity.visibleContent,
                   content.title.caseInsensitiveCompare(pTitle) == .orderedSame {
                    resolvedProjectId = entity.id
                    resolvedProjectName = content.title
                    break
                }
            }
            if resolvedProjectId == nil {
                resolvedProjectName = pTitle
            }
        }

        let trimmedDate = scheduledDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTime = scheduledTimeWindow?.trimmingCharacters(in: .whitespacesAndNewlines)

        var dueJSON: JSONValue?
        if let trimmedDate, !trimmedDate.isEmpty {
            dueJSON = .object(["kind": .string("date"), "date": .string(trimmedDate)])
        }

        let newTaskId = try DomainID("local:task:\(UUID().uuidString)")
        let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
        let entryId = try DomainID("local:outbox:\(UUID().uuidString)")
        let nowInstant = try Instant(ISO8601DateFormatter().string(from: Date()))

        var taskData: JSONObject = [
            "title": .string(trimmedTitle),
            "descriptionMarkdown": .string(""),
            "projectId": resolvedProjectId.map { .string($0.rawValue) } ?? .null,
            "due": dueJSON ?? .null
        ]

        let request = try MutationRequest(
            mutationId: mutationId,
            workspaceId: snapshot.binding.workspaceId,
            entityId: newTaskId,
            action: "create_task",
            expectedRevision: 0,
            data: taskData
        )

        try await repo.stage(request, entryId: entryId, createdAt: nowInstant)

        let effectiveStatusString = (trimmedDate != nil && !trimmedDate!.isEmpty) ? "scheduled" : "active"
        let entity = TaskEntity(
            id: newTaskId.rawValue,
            title: trimmedTitle,
            project: resolvedProjectName,
            status: effectiveStatusString,
            isCompleted: false,
            scheduledDate: (trimmedDate?.isEmpty == false) ? trimmedDate : nil,
            scheduledTimeWindow: (trimmedTime?.isEmpty == false) ? trimmedTime : nil
        )

        #if canImport(CoreSpotlight)
        Task {
            try? await CSSearchableIndex.default().indexAppEntities([entity])
        }
        #endif

        await AppWidgetSnapshotCoordinator.refreshWidgets(from: repo)

        return .result(value: entity)
    }
}
