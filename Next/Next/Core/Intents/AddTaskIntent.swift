import AppIntents
import Foundation
import NextCore
import WidgetKit

struct AddTaskIntent: AppIntent, Sendable {
    static var title: LocalizedStringResource = "Add Task to Inbox"
    static var description = IntentDescription("Creates an Inbox task directly in the Next markdown vault.")

    @Parameter(title: "Task Title")
    var taskTitle: String

    private let worker: any VaultWorkering
    private let bookmarkResolver: any BookmarkResolving

    init() {
        worker = BackgroundVaultWorker()
        bookmarkResolver = UserDefaultsBookmarkResolver()
    }

    init(worker: any VaultWorkering, bookmarkResolver: any BookmarkResolving) {
        self.worker = worker
        self.bookmarkResolver = bookmarkResolver
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let rootURL: URL
        do {
            rootURL = try bookmarkResolver.resolvedVaultURL()
        } catch {
            throw TaskIntentError.missingBookmark
        }

        let targetURL = rootURL.appendingPathComponent("General.tasks.md")
        let writer = NextCore.TaskWriter(
            ledger: VaultTaskLedgerAdapter(worker: worker, targetURL: targetURL)
        )
        let created = try await writer.createTask(title: taskTitle, destination: .inbox)

        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.today.rawValue)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.quickCapture.rawValue)

        return .result(value: created.id)
    }
}
