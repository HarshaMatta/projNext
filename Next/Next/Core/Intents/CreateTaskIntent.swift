import AppIntents
import CoreSpotlight
import Foundation
import NextCore
import WidgetKit

struct CreateTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Create Task"
    static var description = IntentDescription("Creates a new task in the Next markdown vault.")

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Project")
    var projectTitle: String?

    @Parameter(title: "Scheduled Date")
    var scheduledDate: String?

    @Parameter(title: "Scheduled Time")
    var scheduledTimeWindow: String?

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

    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw TaskIntentError.invalidTaskTitle
        }

        let rootURL: URL
        do {
            rootURL = try bookmarkResolver.resolvedVaultURL()
        } catch {
            throw TaskIntentError.missingBookmark
        }

        let resolvedProject: String
        let targetURL: URL

        if let pTitle = projectTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pTitle.isEmpty,
           pTitle.caseInsensitiveCompare("General") != .orderedSame {
            resolvedProject = pTitle
            targetURL = rootURL
                .appendingPathComponent("01_Projects", isDirectory: true)
                .appendingPathComponent("\(pTitle).tasks.md")
        } else {
            resolvedProject = "General"
            targetURL = rootURL.appendingPathComponent("General.tasks.md")
        }

        let trimmedDate = scheduledDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTime = scheduledTimeWindow?.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination: TaskDestination = resolvedProject == "General" ? .inbox : .project(resolvedProject)
        let taskWriter = NextCore.TaskWriter(
            ledger: VaultTaskLedgerAdapter(worker: worker, targetURL: targetURL)
        )
        let created = try await taskWriter.createTask(
            title: trimmedTitle,
            destination: destination,
            scheduledDate: trimmedDate,
            scheduledTimeWindow: trimmedTime
        )

        let effectiveStatusString = (trimmedDate != nil && !trimmedDate!.isEmpty) ? "scheduled" : "active"
        let entity = TaskEntity(
            id: created.id,
            title: trimmedTitle,
            project: resolvedProject,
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
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.today.rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.quickCapture.rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.todayGlance.rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.taskProgressLockScreen.rawValue)

        return .result(value: entity)
    }
}
