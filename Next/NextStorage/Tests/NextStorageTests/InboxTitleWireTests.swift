import Foundation
import NextDomain
import NextStorage
import Testing

/// Supplies the captured HTTP body unchanged. URLSessionSyncTransport parses the complete page.
private final class CapturedSnapshotProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "snapshot.invalid" && request.url?.path == "/v2/snapshot"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let source: URL
            if let path = ProcessInfo.processInfo.environment["NEXT_TITLE_SNAPSHOT"] {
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
