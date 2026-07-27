import AppIntents
import CoreSpotlight
import Foundation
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

        try await worker.ensureFileExists(at: targetURL)

        let newStableID = UUID().uuidString.lowercased()
        let trimmedDate = scheduledDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTime = scheduledTimeWindow?.trimmingCharacters(in: .whitespacesAndNewlines)

        var line = "- [ ] \(trimmedTitle)"
        if let trimmedDate, !trimmedDate.isEmpty {
            line += " [date: \(trimmedDate)] [status: scheduled]"
        } else {
            line += " [status: active]"
        }
        if let trimmedTime, !trimmedTime.isEmpty {
            line += " [time: \(trimmedTime)]"
        }

        let sanitizedLine = parser.sanitizedTaskLine(from: line, stableID: newStableID) ?? "\(line) <!-- id: \(newStableID) -->"
        let writeResult = try await worker.appendLine(sanitizedLine, to: targetURL, expectedModificationDate: nil)

        if case .conflict = writeResult {
            throw TaskIntentError.writeConflict
        }

        let effectiveStatusString = (trimmedDate != nil && !trimmedDate!.isEmpty) ? "scheduled" : "active"
        let entity = TaskEntity(
            id: newStableID,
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
        WidgetCenter.shared.reloadAllTimelines()

        return .result(value: entity)
    }
}
