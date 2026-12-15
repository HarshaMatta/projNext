import Foundation
import NextDomain
import XCTest
@testable import Next

@MainActor final class WorkspaceReminderSettingsTests: XCTestCase {
    func testOptOutAndSelectionsArePartitionedByAccountAndWorkspace() throws {
        let key = "next-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let settings = WorkspaceReminderSettings(defaults: defaults)
        let subject = UUID()
        let a = WorkspaceBinding(subject: subject, workspaceId: try DomainID("a"))
        let b = WorkspaceBinding(subject: UUID(), workspaceId: a.workspaceId)
        let c = WorkspaceBinding(subject: subject, workspaceId: try DomainID("b"))
        XCTAssertNil(settings.preferences(for: a))
        settings.save(WorkspaceReminderPreferences(), for: a)
        XCTAssertEqual(settings.preferences(for: a)?.enabled, false)
        var chosen = WorkspaceReminderPreferences()
        chosen.mornings = true
        settings.save(chosen, for: b)
        XCTAssertEqual(settings.preferences(for: b), chosen)
        XCTAssertEqual(settings.preferences(for: a)?.enabled, false)
        XCTAssertNil(settings.preferences(for: c))
    }

    func testDeniedRemindersAndSignOutPreserveUnrelatedNotifications() async throws {
        let workspace = try DomainID("workspace")
        let identity = WorkspaceBinding(subject: UUID(), workspaceId: workspace)
        let repo = InMemoryRepository(binding: identity)
        let now = try Instant("2026-12-15T13:00:00Z")
        let task = try DomainID("private-id")
        func records(_ due: String, revision: Int64) throws -> [DomainRecord] {
            try [.task(TaskRecord(metadata: RecordMetadata(id: task, workspaceId: workspace, revision: revision, createdAt: now, updatedAt: now),
                 content: TaskContent(title: "Private title", due: .instant(Instant(due)))))]
        }
        try await repo.cacheConfirmed(records("2026-12-15T14:00:00Z", revision: 1))
        var options = WorkspaceReminderPreferences()
        options.deadlines = true
        var pending: [String: DateComponents] = ["unrelated": .init(hour: 1)]
        var delivered = ["unrelated"]
        var scheduled: [String] = []
        var authorized = false
        let io = ReminderDelivery(allowed: { authorized }, pending: { pending },
            remove: { keys in for key in keys { pending.removeValue(forKey: key) } },
            delivered: { delivered }, removeDelivered: { keys in delivered.removeAll { keys.contains($0) } },
            schedule: { id, body, time in
                XCTAssertFalse(body.contains("Private title"))
                pending[id] = time
                scheduled.append(id)
                delivered.append(id)
            })
        let scheduler = AccountNotificationScheduler(delivery: io, preferences: { _ in options }, now: { now.date }, zone: { .gmt })
        let initial = await repo.snapshot()
        await scheduler.reconcile(initial)
        XCTAssertTrue(scheduled.isEmpty)
        authorized = true
        await scheduler.reconcile(initial)
        await scheduler.reconcile(initial)
        XCTAssertEqual(scheduled.count, 1)
        let key = try XCTUnwrap(scheduled.first)
        XCTAssertFalse(key.contains(task.rawValue))

        try await repo.cacheConfirmed(records("2026-12-15T15:00:00Z", revision: 2))
        await scheduler.reconcile(repo.snapshot())
        XCTAssertEqual(scheduled, [key, key])
        XCTAssertEqual(pending[key]?.hour, 15)

        await scheduler.reconcile(nil)
        XCTAssertEqual(Array(pending.keys), ["unrelated"])
        XCTAssertEqual(delivered, ["unrelated"])
    }

    func testStableProjectLinkRejectsUnexpectedPathComponents() throws {
        let id = try DomainID("local:project:stable")
        let url = try XCTUnwrap(WorkspaceProjectLink.url(for: id))
        XCTAssertEqual(WorkspaceProjectLink.project(in: url), id)
        XCTAssertNil(WorkspaceProjectLink.project(in: try XCTUnwrap(URL(string: "next://project/local%2Fother"))))
        XCTAssertNil(WorkspaceProjectLink.project(in: try XCTUnwrap(URL(string: "next://project/local?account=other"))))
        XCTAssertNil(WorkspaceProjectLink.project(in: try XCTUnwrap(URL(string: "next://other/local"))))
    }
}
