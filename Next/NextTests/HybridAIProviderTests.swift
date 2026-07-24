import XCTest
@testable import Next

final class HybridAIProviderTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    func testRequestBodyPlacesStaticPromptBeforeContextAndChatTail() async throws {
        let session = makeMockSession { request in
            let body = try XCTUnwrap(request.httpBodyString)
            let staticRange = try XCTUnwrap(body.range(of: "NEXT_AI_SYSTEM_PROMPT_V1"))
            let flaggedRange = try XCTUnwrap(body.range(of: "flagged task"))
            let activeRange = try XCTUnwrap(body.range(of: "active task"))
            let tailRange = try XCTUnwrap(body.range(of: "message-10"))

            XCTAssertLessThan(staticRange.lowerBound, flaggedRange.lowerBound)
            XCTAssertLessThan(flaggedRange.lowerBound, activeRange.lowerBound)
            XCTAssertLessThan(activeRange.lowerBound, tailRange.lowerBound)
            XCTAssertFalse(body.contains("message-0"))
            XCTAssertTrue(body.contains("message-1"))

            return .subscriptionCommentary()
        }

        let provider = HybridAIProvider(
            config: .subscriptionProxy(sessionToken: "session-token"),
            subscriptionProxyEndpoint: URL(string: "https://example.invalid/proxy")!,
            session: session,
            budgetTracker: TokenBudgetTracker()
        )

        let messages = (0...10).map { ChatMessage(sender: .user, text: "message-\($0)") }
        _ = try await provider.generateResponse(for: messages, context: makeContext())
    }

    func testBYOKUsesAuthorizationHeaderFromKeychain() async throws {
        let providerAccount = AIProvider.testOnly(account: UUID().uuidString)
        defer { KeychainService.delete(for: providerAccount) }
        try KeychainService.store(apiKey: "keychain-key", for: providerAccount)

        let session = makeMockSession { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer keychain-key")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Next-App-Token"))
            return .openAICommentary()
        }

        let provider = HybridAIProvider(
            config: .byok(provider: providerAccount, apiKey: "ignored-inline-key"),
            session: session,
            budgetTracker: TokenBudgetTracker()
        )

        _ = try await provider.generateResponse(
            for: [ChatMessage(sender: .user, text: "hello")],
            context: makeContext()
        )
    }

    func testAnthropicBYOKUsesProviderHeadersAndRequestShape() async throws {
        let session = makeMockSession { request in
            XCTAssertEqual(request.url, AIProvider.anthropic.endpoint)
            XCTAssertEqual(request.timeoutInterval, 30)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "anthropic-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))

            let body = try XCTUnwrap(request.httpBodyString)
            XCTAssertTrue(body.contains(#""model":"claude-sonnet-5""#))
            XCTAssertTrue(body.contains(#""max_tokens":1024"#))
            XCTAssertTrue(body.contains("NEXT_AI_SYSTEM_PROMPT_V1"))
            return .anthropicCommentary()
        }

        let provider = HybridAIProvider(
            config: .byok(provider: .anthropic, apiKey: "ignored-inline-key"),
            session: session,
            budgetTracker: TokenBudgetTracker(),
            apiKeyLoader: { _ in "anthropic-key" }
        )

        let response = try await provider.generateResponse(
            for: [ChatMessage(sender: .user, text: "hello")],
            context: makeContext()
        )
        guard case let .commentary(text) = response else {
            return XCTFail("Expected Anthropic commentary response")
        }
        XCTAssertEqual(text, "anthropic-ok")
    }

    func testGeminiBYOKUsesProviderHeadersRequestShapeAndDecoder() async throws {
        let session = makeMockSession { request in
            XCTAssertEqual(request.url, AIProvider.gemini.endpoint)
            XCTAssertEqual(request.timeoutInterval, 30)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "gemini-key")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))

            let body = try XCTUnwrap(request.httpBodyString)
            XCTAssertTrue(body.contains(#""systemInstruction""#))
            XCTAssertTrue(body.contains(#""contents""#))
            XCTAssertTrue(body.contains("NEXT_AI_SYSTEM_PROMPT_V1"))
            return .geminiCommentary()
        }

        let provider = HybridAIProvider(
            config: .byok(provider: .gemini, apiKey: "ignored-inline-key"),
            session: session,
            budgetTracker: TokenBudgetTracker(),
            apiKeyLoader: { _ in "gemini-key" }
        )

        let response = try await provider.generateResponse(
            for: [ChatMessage(sender: .user, text: "hello")],
            context: makeContext()
        )
        guard case let .commentary(text) = response else {
            return XCTFail("Expected Gemini commentary response")
        }
        XCTAssertEqual(text, "gemini-ok")
    }

    func testBYOKRejectsNonSuccessHTTPStatus() async throws {
        let session = makeMockSession { _ in
            MockResponse(statusCode: 401, data: Data())
        }
        let provider = HybridAIProvider(
            config: .byok(provider: .openAI, apiKey: "ignored-inline-key"),
            session: session,
            budgetTracker: TokenBudgetTracker(),
            apiKeyLoader: { _ in "openai-key" }
        )

        do {
            _ = try await provider.generateResponse(
                for: [ChatMessage(sender: .user, text: "hello")],
                context: makeContext()
            )
            XCTFail("Expected an HTTP status error")
        } catch {
            XCTAssertEqual(
                error as? HybridAIProvider.ProviderError,
                .unacceptableStatusCode(401)
            )
        }
    }

    func testSubscriptionProxyUsesSessionTokenWithoutAuthorizationHeader() async throws {
        let session = makeMockSession { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Next-App-Token"), "session-token")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return .subscriptionCommentary()
        }

        let provider = HybridAIProvider(
            config: .subscriptionProxy(sessionToken: "session-token"),
            subscriptionProxyEndpoint: URL(string: "https://example.invalid/proxy")!,
            session: session,
            budgetTracker: TokenBudgetTracker()
        )

        _ = try await provider.generateResponse(
            for: [ChatMessage(sender: .user, text: "hello")],
            context: makeContext()
        )
    }

    func testTokenBudgetErrorPropagatesAndSkipsNetworkRequest() async throws {
        let session = makeMockSession { _ in
            XCTFail("Network request should not be made after a budget failure.")
            return .subscriptionCommentary()
        }
        let provider = HybridAIProvider(
            config: .subscriptionProxy(sessionToken: "session-token"),
            subscriptionProxyEndpoint: URL(string: "https://example.invalid/proxy")!,
            session: session,
            budgetTracker: TokenBudgetTracker(dailyTokenLimit: 0)
        )

        do {
            _ = try await provider.generateResponse(
                for: [ChatMessage(sender: .user, text: "non-empty request")],
                context: makeContext()
            )
            XCTFail("Expected budget error.")
        } catch {
            XCTAssertEqual(
                error as? TokenBudgetTracker.BudgetError,
                .overDailyLimit(used: 0, limit: 0)
            )
            XCTAssertEqual(MockURLProtocol.requestCount, 0)
        }
    }

    private func makeContext() -> MarkdownTaskParser.CompactedContext {
        MarkdownTaskParser.CompactedContext(
            projectTitle: "General",
            activeLines: ["active task"],
            flaggedLines: ["flagged task"],
            droppedArchiveCount: 2
        )
    }

    private func makeMockSession(
        handler: @escaping (URLRequest) throws -> MockResponse
    ) -> URLSession {
        MockURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> MockResponse)?
    static var requestCount = 0

    static func reset() {
        handler = nil
        requestCount = 0
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.requestCount += 1
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: HybridAIProvider.ProviderError.invalidResponse)
            return
        }

        do {
            let mockResponse = try handler(request)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: mockResponse.statusCode,
                httpVersion: nil,
                headerFields: nil
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: mockResponse.data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private struct MockResponse {
    let statusCode: Int
    let data: Data

    static func subscriptionCommentary() -> MockResponse {
        MockResponse(
            statusCode: 200,
            data: Data(
                """
                {"type":"commentary","text":"ok","usage":{"inputTokens":3,"outputTokens":4}}
                """.utf8
            )
        )
    }

    static func openAICommentary() -> MockResponse {
        MockResponse(
            statusCode: 200,
            data: Data(
                """
                {"choices":[{"message":{"content":"ok"}}],"usage":{"prompt_tokens":3,"completion_tokens":4}}
                """.utf8
            )
        )
    }

    static func anthropicCommentary() -> MockResponse {
        MockResponse(
            statusCode: 200,
            data: Data(
                """
                {
                  "content":[{"text":"anthropic-ok"}],
                  "usage":{"input_tokens":3,"output_tokens":4}
                }
                """.utf8
            )
        )
    }

    static func geminiCommentary() -> MockResponse {
        MockResponse(
            statusCode: 200,
            data: Data(
                """
                {
                  "candidates":[{"content":{"parts":[{"text":"gemini-ok"}]}}],
                  "usageMetadata":{"promptTokenCount":3,"candidatesTokenCount":4}
                }
                """.utf8
            )
        )
    }
}

private extension URLRequest {
    var httpBodyString: String? {
        if let httpBody {
            return String(data: httpBody, encoding: .utf8)
        }

        guard let httpBodyStream else { return nil }
        httpBodyStream.open()
        defer { httpBodyStream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1_024)
        while httpBodyStream.hasBytesAvailable {
            let count = httpBodyStream.read(&buffer, maxLength: buffer.count)
            if count <= 0 {
                break
            }
            data.append(buffer, count: count)
        }

        return String(data: data, encoding: .utf8)
    }
}
