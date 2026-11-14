import Foundation
import NextDomain
import NextStorage
import Testing

/// Supplies the captured HTTP body unchanged. URLSessionSyncTransport parses the complete page.
private final class CapturedSnapshotProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "snapshot.invalid" && ["/v2/snapshot", "/v2/changes"].contains(request.url?.path)
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let source: URL
            if request.url?.path == "/v2/changes" {
                let path = try #require(ProcessInfo.processInfo.environment["NEXT_MIXED_FEED"])
                source = URL(fileURLWithPath: path)
            } else if let path = ProcessInfo.processInfo.environment["NEXT_TITLE_SNAPSHOT"] {
                source = URL(fileURLWithPath: path)
            } else {
                source = try storageFixture("approved-inbox-snapshot", extension: "json")
            }
            let body = try Data(contentsOf: source)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Test func approvedInboxTitleFromServerSnapshot() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CapturedSnapshotProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://snapshot.invalid")!, session: session)
    let page = try await transport.fetchSnapshot(workspaceId: DomainID("workspace-a"), pageToken: nil,
                                                 limit: nil, bearerToken: "synthetic").get()
    let record = try #require(page.records.first { $0.metadata.id.rawValue == "task-inbox" })
    guard case let .task(task) = record else {
        Issue.record("Expected a canonical task")
        return
    }
    #expect(task.content.title == "Approved Inbox title")
    #expect(task.content.projectId == nil)
    #expect(task.metadata.revision == 3)
    let field = try #require(task.fieldStates.first { $0.field == .title })
    #expect(field.isProtected && field.lastWriterKind == .assistant)
    #expect(field.lastMutationId?.rawValue == "title-edit")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["NEXT_MIXED_FEED"] != nil))
func mixedInboxFeedFromPostgres() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CapturedSnapshotProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let transport = URLSessionSyncTransport(baseURL: URL(string: "https://snapshot.invalid")!, session: session)
    let page = try await transport.fetchChanges(workspaceId: DomainID("workspace-a"), cursor: "captured",
                                                limit: 100, bearerToken: "synthetic").get()
    let tasks = try page.changes.map { change -> TaskRecord in
        guard case let .task(task) = change.record, task.metadata.id == change.entityId,
              change.entityId.rawValue == "mixed-inbox" else {
            throw SyncError.invalidPayload("Unexpected mixed Inbox entity")
        }
        return task
    }
    #expect(tasks.map { $0.metadata.revision } == [1, 2, 3, 4])
    let dateOnly = try DateOnly("2026-11-19")
    #expect(tasks[0].content.due == .date(dateOnly))
    guard case let .instant(due) = tasks[1].content.due else {
        throw SyncError.invalidPayload("Expected an offset deadline")
    }
    let noon = try Instant("2026-11-19T12:00:00Z")
    #expect(due.date == noon.date)
    #expect(tasks[2].content.due == nil)
    #expect(page.changes.last?.kind == .tombstone)
    #expect(tasks[3].metadata.deletedAt != nil && tasks[3].metadata.purgeAfter != nil)
}
