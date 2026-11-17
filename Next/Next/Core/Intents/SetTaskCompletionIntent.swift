import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct SetTaskCompletionIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Set Task Completion"
    static var description = IntentDescription("Sets the completion status of a task in Next.")

    @Parameter(title: "Task")
    var task: TaskEntity?

    @Parameter(title: "Completed", default: true)
    var isCompleted: Bool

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

    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> & ProvidesDialog {
        let session = try await IntentRepositorySession.open(repositoryProvider)
        return try await perform(in: session)
    }

    func perform(in session: IntentRepositorySession) async throws -> some IntentResult & ReturnsValue<TaskEntity> & ProvidesDialog {
        try session.validate()
        let repo = session.repository, snapshot = session.snapshot

        let targetProjection: TaskProjection?
        if let targetID = task?.id {
            targetProjection = snapshot.taskProjections.first(where: { $0.id.rawValue == targetID })
        } else {
            targetProjection = snapshot.taskProjections.first(where: { $0.content.status != .completed })
                ?? snapshot.taskProjections.first
        }

        guard let currentTask = targetProjection else {
            throw TaskIntentError.taskNotFound
        }
        try session.requireInboxTask(currentTask)

        let currentCompleted = currentTask.content.status == .completed
        if currentCompleted == isCompleted {
            var projectTitles: [DomainID: String] = [:]
            for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
                if case let .project(content) = entity.visibleContent {
                    projectTitles[entity.id] = content.title
                }
            }
            let projectName = currentTask.content.projectId.flatMap { projectTitles[$0] } ?? "General"
            try session.validate()
            return .result(value: TaskEntity(from: currentTask, projectTitle: projectName),
                           dialog: currentTask.pendingState == nil ? "Already in that state." : "Saved locally; synchronization pending. Open Next to sync.")
        }

        let nowInstant = try Instant(ISO8601DateFormatter().string(from: Date()))

        if isCompleted {
            if let recurrence = currentTask.content.recurrence {
                let nextTaskId = try DomainID("local:task:\(UUID().uuidString)")
                let completeEntryId = try DomainID("local:outbox:\(UUID().uuidString)")
                let createEntryId = try DomainID("local:outbox:\(UUID().uuidString)")

                let ruleParams: RecurrenceRuleParameters
                switch recurrence {
                case let .legacyUnlinked(freq, anchor, tzId):
                    ruleParams = RecurrenceRuleParameters(frequency: freq, anchor: anchor, timeZoneIdentifier: tzId)
                case .linked:
                    ruleParams = RecurrenceRuleParameters(frequency: .daily, anchor: .scheduled, timeZoneIdentifier: "UTC")
                }

                _ = try await repo.completeRecurringTask(
                    taskId: currentTask.id,
                    completedAt: nowInstant,
                    nextTaskId: nextTaskId,
                    ruleParameters: ruleParams,
                    completeEntryId: completeEntryId,
                    createEntryId: createEntryId,
                    createdAt: nowInstant
                )
            } else {
                let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
                let entryId = try DomainID("local:outbox:\(UUID().uuidString)")
                let req = try MutationRequest(
                    mutationId: mutationId,
                    workspaceId: snapshot.binding.workspaceId,
                    entityId: currentTask.id,
                    action: "complete_task",
                    expectedRevision: currentTask.confirmedRevision ?? 1,
                    data: nil
                )
                try await session.stage(req, entryId: entryId, createdAt: nowInstant)
            }
        } else {
            let mutationId = try DomainID("local:mutation:\(UUID().uuidString)")
            let entryId = try DomainID("local:outbox:\(UUID().uuidString)")
            let req = try MutationRequest(
                mutationId: mutationId,
                workspaceId: snapshot.binding.workspaceId,
                entityId: currentTask.id,
                action: "reopen_task",
                expectedRevision: currentTask.confirmedRevision ?? 1,
                data: nil
            )
            try await session.stage(req, entryId: entryId, createdAt: nowInstant)
        }

        var projectTitles: [DomainID: String] = [:]
        for entity in snapshot.visibleEntities where !entity.isDeleted && entity.kind == .project {
            if case let .project(content) = entity.visibleContent {
                projectTitles[entity.id] = content.title
            }
        }
        let projectName = currentTask.content.projectId.flatMap { projectTitles[$0] } ?? "General"

        let updatedEntity = TaskEntity(
            id: currentTask.id.rawValue,
            title: currentTask.content.title,
            project: projectName,
            status: isCompleted ? "completed" : "open",
            isCompleted: isCompleted,
            scheduledDate: task?.scheduledDate,
            scheduledTimeWindow: task?.scheduledTimeWindow,
            synchronizationStatus: "pending"
        )

        try session.validate()
        await AppWidgetSnapshotCoordinator.refreshWidgets(from: repo, expectedScope: session.widgetScope)
        try session.validate()
        return .result(value: updatedEntity, dialog: "Saved locally; synchronization pending. Open Next to sync.")
    }
}
