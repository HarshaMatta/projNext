import AppIntents
import Foundation

struct GetTasksForTodayIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Get Today's Tasks"
    static var description = IntentDescription("Returns today's scheduled tasks and active tasks from Next.")

    @Parameter(title: "Date")
    var targetDate: String?

    private let worker: any VaultWorkering
    private let bookmarkResolver: any BookmarkResolving

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    init() {
        self.worker = BackgroundVaultWorker()
        self.bookmarkResolver = UserDefaultsBookmarkResolver()
    }

    init(
        worker: any VaultWorkering,
        bookmarkResolver: any BookmarkResolving
    ) {
        self.worker = worker
        self.bookmarkResolver = bookmarkResolver
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[TaskEntity]> {
        let rootURL: URL
        do {
            rootURL = try bookmarkResolver.resolvedVaultURL()
        } catch {
            throw TaskIntentError.missingBookmark
        }

        let (tasks, _, _) = try await worker.loadSnapshotAndParse(rootURL: rootURL)
        let effectiveDate: String
        if let trimmed = targetDate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            effectiveDate = trimmed
        } else {
            effectiveDate = Self.dateFormatter.string(from: Date())
        }

        let matchingEntities: [TaskEntity] = tasks.compactMap { task in
            guard task.stableID != nil else { return nil }
            let isScheduledToday = task.scheduledDate == effectiveDate
            let isActive = task.effectiveStatus == .active && !task.isCompletedCheckbox
            if isScheduledToday || isActive {
                return TaskEntity(from: task)
            }
            return nil
        }

        return .result(value: matchingEntities)
    }
}
