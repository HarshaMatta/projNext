import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import WidgetKit

struct ToggleTaskIntent: SetValueIntent, Sendable {
    static var title: LocalizedStringResource = "Toggle Task Completion"
    static var description = IntentDescription("Toggles the completion status of a task in Next.")

    @Parameter(title: "Task")
    var task: TaskEntity?

    @Parameter(title: "Completed", default: false)
    var value: Bool

    private let worker: any VaultWorkering
    private let bookmarkResolver: any BookmarkResolving
    private let parser: any MarkdownTaskParsing

    init() {
        self.worker = BackgroundVaultWorker()
        self.bookmarkResolver = UserDefaultsBookmarkResolver()
        self.parser = MarkdownTaskParser()
    }

    init(
        worker: any VaultWorkering,
        bookmarkResolver: any BookmarkResolving,
        parser: any MarkdownTaskParsing = MarkdownTaskParser()
    ) {
        self.worker = worker
        self.bookmarkResolver = bookmarkResolver
        self.parser = parser
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> {
        let rootURL: URL
        do {
            rootURL = try bookmarkResolver.resolvedVaultURL()
        } catch {
            throw TaskIntentError.missingBookmark
        }

        // Re-resolve current on-disk state immediately before write to prevent stale snapshot conflicts
        let (tasks, _, _) = try await worker.loadSnapshotAndParse(rootURL: rootURL)
        let targetTask: TaskItem?
        if let targetID = task?.id {
            targetTask = tasks.first(where: { ($0.stableID ?? $0.id) == targetID })
        } else {
            targetTask = tasks.first(where: { !$0.isCompleted }) ?? tasks.first
        }
        guard let currentTask = targetTask else {
            throw TaskIntentError.taskNotFound
        }

        let shouldComplete = value || !currentTask.isCompleted
        let updatedLine = try parser.settingCompletion(
            shouldComplete,
            in: currentTask.rawLine
        )

        let mutation = ConflictSafeLineMutation(
            fileURL: currentTask.sourceFileURL,
            lineNumber: currentTask.sourceLineNumber,
            expectedLineHash: currentTask.sourceLineHash,
            expectedModificationDate: currentTask.sourceFileModificationDate,
            updatedLine: updatedLine
        )

        let result = try await worker.writeMutation(mutation: mutation)
        if case .conflict = result {
            throw TaskIntentError.writeConflict
        }

        let entityID = currentTask.stableID ?? currentTask.id
        let updatedEntity = TaskEntity(
            id: entityID,
            title: currentTask.displayDescription,
            project: currentTask.projectTitle,
            status: shouldComplete ? "completed" : "active",
            isCompleted: shouldComplete,
            scheduledDate: currentTask.scheduledDate,
            scheduledTimeWindow: currentTask.scheduledTimeWindow
        )

        #if canImport(CoreSpotlight)
        Task {
            try? await CSSearchableIndex.default().indexAppEntities([updatedEntity])
        }
        #endif
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.today.rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.todayGlance.rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.taskProgressLockScreen.rawValue)
        if currentTask.scheduledDate != nil {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.upNext.rawValue)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.nextEventLockScreen.rawValue)
        }

        return .result(value: updatedEntity)
    }
}
