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
        let scheduler = AccountNotificationScheduler(delivery: io, preferences: { _ in options }, now: { now.date }, zone: { _ in .gmt })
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

    func testReauthenticationRejectsADifferentSubjectBeforeRequestingItsWorkspace() async throws {
        let expected = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("existing-workspace"))
        let other = UUID()
        var calls: [String] = []
        let identity = try XCTUnwrap(URL(string: "https://synthetic.example.invalid"))
        let client = NativeAccountClient(project: identity, publishableKey: "synthetic") { request in
            calls.append(request.url?.path ?? "")
            return try JSONSerialization.data(withJSONObject: [
                "access_token": "fixture-access", "refresh_token": "fixture-refresh", "expires_in": 3600,
                "user": ["id": other.uuidString],
            ])
        }
        do {
            _ = try await client.signIn(idToken: "fixture-apple", nonce: "fixture-nonce", expecting: expected)
            XCTFail("The active workspace requires the original subject")
        } catch {
            XCTAssertEqual(error as? NativeAccountError, .accountMismatch)
        }
        XCTAssertEqual(calls, ["/auth/v1/token"])
    }

    func testOwnerConnectionsValidateScopeAndClearOnRetirement() async throws {
        let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("owner-workspace"))
        let model = RepositoryWorkspaceModel(repository: InMemoryRepository(binding: binding), accountWorkspace: true)
        await model.refresh()
        XCTAssertTrue(model.connectionSummaries.isEmpty)
        let row = #"{"id":"assistant","provider":"chatgpt","workspaceId":"owner-workspace","status":"active","revokedAt":null,"grant":{"capabilities":["read"],"projects":{"includeInbox":false,"projectIds":["private"]}}}"#
        var response = row
        var serviceError: Error?
        let client = NativeAccountClient(project: try XCTUnwrap(URL(string: "https://fixture.invalid")), publishableKey: "public") { request in
            XCTAssertEqual(request.url?.path, "/functions/v1/v2/connections")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertTrue(request.url?.query?.contains("workspaceId=owner-workspace") == true)
            if let serviceError { throw serviceError }
            return Data("{\"items\":[\(response)],\"nextPageToken\":null}".utf8)
        }
        model.loadConnections = { try await client.connections(binding: binding, token: "fixture") }
        await model.refreshConnections()
        XCTAssertEqual(model.ownerConnections?.first?.grant.projects.includeInbox, false)
        XCTAssertEqual(model.ownerConnections?.first?.grant.projects.projectIds.first?.rawValue, "private")
        XCTAssertEqual(model.ownerConnections?.first?.active, true)
        response = row.replacingOccurrences(of: "\"active\"", with: "\"revoked\"")
        await model.refreshConnections()
        XCTAssertEqual(model.ownerConnections?.first?.active, false)
        serviceError = URLError(.notConnectedToInternet)
        await model.refreshConnections()
        XCTAssertNil(model.ownerConnections)
        XCTAssertTrue(model.connectionsUnavailable)
        serviceError = nil
        for invalid in [row + "," + row, row.replacingOccurrences(of: "owner-workspace", with: "other")] {
            response = invalid
            await model.refreshConnections()
            XCTAssertNil(model.ownerConnections)
            XCTAssertTrue(model.connectionsUnavailable)
        }
        response = ""
        await model.refreshConnections()
        XCTAssertEqual(model.ownerConnections?.count, 0)
        response = row
        model.loadConnections = {
            let list = try await client.connections(binding: binding, token: "fixture")
            model.retire()
            return list
        }
        await model.refreshConnections()
        XCTAssertNil(model.ownerConnections)
    }

    func testRefreshErrorsDistinguishExpiredCredentialsFromServiceFailure() {
        let expired = Data(#"{"code":400,"error_code":"refresh_token_not_found","msg":"Sensitive diagnostic"}"#.utf8)
        XCTAssertEqual(NativeAccountClient.refreshError(status: 400, bytes: expired), .sessionExpired)
        XCTAssertEqual(NativeAccountClient.refreshError(status: 401, bytes: Data()), .sessionExpired)
        XCTAssertEqual(NativeAccountClient.refreshError(status: 429, bytes: expired), .response)
        XCTAssertEqual(NativeAccountClient.refreshError(status: 503, bytes: expired), .response)
        XCTAssertEqual(NativeAccountClient.refreshError(status: 400, bytes: Data()), .response)
    }

    func testWorkspaceLaunchActionsValidateDatesAndPreservePendingIntent() throws {
        func route(_ string: String) throws -> WorkspaceLaunchAction? {
            WorkspaceLaunchAction(url: try XCTUnwrap(URL(string: string)))
        }
        XCTAssertEqual(try route("next://capture"), .capture)
        XCTAssertEqual(try route("next://todo?filter=today&category=focus"), .today)
        XCTAssertEqual(try route("next://schedule?date=2026-12-15"), .schedule(try DateOnly("2026-12-15")))
        XCTAssertNil(try route("next://schedule?date=2026-02-30"))
        XCTAssertNil(try route("next://capture?title=private"))
        XCTAssertNil(try route("next://todo?filter=today&filter=today"))
        XCTAssertNil(try route("next://capture/extra"))
        let mailbox = WorkspaceIntentMailbox()
        mailbox.offer(.weekPlanning)
        let request = try XCTUnwrap(mailbox.request)
        XCTAssertNil(mailbox.take(UUID()))
        XCTAssertEqual(mailbox.take(request.id), .weekPlanning)
        XCTAssertNil(mailbox.take(request.id))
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
