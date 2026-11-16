import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import NextDomain
import NextStorage
import WidgetKit

struct ToggleTaskIntent: SetValueIntent, Sendable {
    static var title: LocalizedStringResource = "Toggle Task Completion"
    static var description = IntentDescription("Toggles the completion status of a task in Next.")

    @Parameter(title: "Task")
    var task: TaskEntity?

    @Parameter(title: "Completed", default: false)
    var value: Bool

    var explicitValue: Bool? = nil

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
        let snapshot = session.snapshot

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

        let isCurrentCompleted = currentTask.content.status == .completed
        let shouldComplete = explicitValue ?? !isCurrentCompleted

        let setter = SetTaskCompletionIntent(repositoryProvider: repositoryProvider)
        setter.task = TaskEntity(from: currentTask)
        setter.isCompleted = shouldComplete
        try session.validate()
        let result = try await setter.perform(in: session)
        try session.validate()
        guard let updatedEntity = result.value else {
            throw TaskIntentError.taskNotFound
        }
        return .result(value: updatedEntity, dialog: updatedEntity.synchronizationStatus == "confirmed"
                       ? "Already in that state." : "Saved locally; synchronization pending. Open Next to sync.")
    }
}
