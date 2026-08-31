import XCTest
@testable import Next

final class NextModelProviderTests: XCTestCase {
    override func tearDown() {
        ModelProviderURLProtocol.handler = nil
        super.tearDown()
    }

    func testTaskExtractionRequestRequiresStructuredOutputAndCarriesBoundary() {
        let request = ModelRequestFactory.makeRequest(
            messages: [ChatMessage(sender: .user, text: "Add file taxes")],
            context: emptyContext,
            kind: .taskExtraction,
            privacyBoundary: .byok(.anthropic)
        )

        XCTAssertEqual(request.privacyBoundary, .byok(.anthropic))
        XCTAssertEqual(request.requiredCapabilities, [.structuredOutput])
        XCTAssertEqual(request.context.first?.role, .system)
        XCTAssertEqual(request.context.first?.cachePolicy, .ephemeralBreakpoint)
        XCTAssertTrue(request.context.first?.text.contains("Date rules:") == true)
        XCTAssertTrue(request.context.first?.text.contains("Scheduling rules:") == true)
        XCTAssertTrue(request.context.first?.text.contains("verify that the resulting YYYY-MM-DD is the requested weekday") == true)
        guard case .structured(let name, _) = request.output else {
            return XCTFail("Expected a structured contract")
        }
        XCTAssertEqual(name, "task_proposals")
    }

    func testConversationRequestKeepsTaskExtractionRulesOutOfGenericChat() {
        let request = ModelRequestFactory.makeRequest(
            messages: [ChatMessage(sender: .user, text: "What should I focus on?")],
            context: emptyContext,
            kind: .conversation,
            privacyBoundary: .localOnly
        )

        XCTAssertEqual(request.context.first?.text, PromptBuilder.staticSystemPrompt)
        XCTAssertFalse(request.context.first?.text.contains("Scheduling rules:") == true)
    }

    func testBufferedStreamEmitsNormalizedEventsInOrder() async throws {
        let provider = MockModelProvider()
        let request = ModelRequest(
            deduplicationHash: "hash",
            context: [ModelContextBlock(role: .user, text: "Explain this")],
            privacyBoundary: .mock
        )

        var events: [String] = []
        for try await chunk in provider.streamResponse(to: request) {
            switch chunk {
            case .textDelta: events.append("text")
            case .usage: events.append("usage")
            case .completed: events.append("completed")
            case .structuredSnapshot: events.append("structured")
            case .toolCall: events.append("tool")
            }
        }
        XCTAssertEqual(events, ["text", "usage", "completed"])
    }

    func testRegistryNeverCrossesSelectedBYOKBoundary() async throws {
        let anthropic = RecordingModelProvider(id: .anthropic)
        let openAI = RecordingModelProvider(id: .openAI)
        let registry = ModelProviderRegistry(cloudFactories: [
            .anthropic: { anthropic },
            .openAI: { openAI }
        ])
        let request = ModelRequest(
            deduplicationHash: "hash",
            context: [],
            privacyBoundary: .byok(.openAI)
        )

        let selected = try await registry.provider(for: request)
        XCTAssertEqual(selected.identity.id, .openAI)
    }

    func testLegacyProposalDecodingGetsDeterministicVerifiedDefault() throws {
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","items":[{"id":"\(id.uuidString)","displayText":"File taxes","proposedTaskLine":"- [ ] File taxes [status: active]","preferredProjectTitle":null}]}
        """
        let proposal = try JSONDecoder().decode(AITaskProposal.self, from: Data(json.utf8))
        XCTAssertEqual(proposal.validationState, .verified)
        XCTAssertEqual(proposal.disposition, .pending)
        XCTAssertNil(proposal.provenance)
    }

    func testAuditSchemaCannotEncodePromptResponseOrCredentialFields() throws {
        let record = AIAuditRecord(
            timestamp: .now,
            event: .failure,
            requestID: UUID(),
            requestHash: "request-hash",
            responseHash: nil,
            providerID: "byok.anthropic",
            modelName: "model",
            validationState: nil,
            usage: nil,
            errorCategory: "authentication"
        )
        let keys = Set(try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any]
        ).keys)
        XCTAssertFalse(keys.contains("prompt"))
        XCTAssertFalse(keys.contains("response"))
        XCTAssertFalse(keys.contains("apiKey"))
    }

    func testActiveOpenAIProviderExtractsWrappedStructuredText() async throws {
        let payload = #"{"tasks":[{"title":"File taxes","project":null,"date":null,"timeWindow":null}]}"#
        let session = makeProviderSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            let body = try XCTUnwrap(
                JSONSerialization.jsonObject(with: try self.requestBodyData(request)) as? [String: Any]
            )
            XCTAssertNotNil(body["prompt_cache_key"])
            XCTAssertNil(body["prompt_cache_options"])
            let input = try XCTUnwrap(body["input"] as? [[String: Any]])
            let content = input.flatMap { $0["content"] as? [[String: Any]] ?? [] }
            XCTAssertTrue(content.allSatisfy { $0["prompt_cache_breakpoint"] == nil })
            return [
                "id": "response-1",
                "status": "completed",
                "output": [[
                    "type": "message",
                    "content": [["type": "output_text", "text": "Note {status}\n```json\n\(payload)\n```"]]
                ]]
            ]
        }
        let provider = OpenAIModelProvider(session: session, apiKeyLoader: { "key" })
        let messages = [ChatMessage(sender: .user, text: "Add file taxes")]
        let response = try await provider.respond(to: ModelRequestFactory.makeRequest(
            messages: messages,
            context: emptyContext,
            kind: .taskExtraction,
            privacyBoundary: .byok(.openAI)
        ))

        let legacy = try NextModelLegacyAdapter.legacyResponse(
            from: response,
            kind: .taskExtraction,
            messages: messages
        )
        guard case .proposal = legacy else { return XCTFail("Expected active OpenAI proposal") }
    }

    func testActiveOpenAIProviderSkipsMalformedFunctionArgumentsAndPreservesFallbackText() async throws {
        let session = makeProviderSession { _ in
            [
                "id": "response-2",
                "status": "completed",
                "output": [
                    [
                        "type": "function_call",
                        "name": "propose_tasks",
                        "arguments": "{\"tasks\":["
                    ],
                    [
                        "type": "message",
                        "content": [["type": "output_text", "text": "I could not structure this request."]]
                    ]
                ]
            ]
        }
        let provider = OpenAIModelProvider(session: session, apiKeyLoader: { "key" })
        let messages = [ChatMessage(sender: .user, text: "Add file taxes")]
        let response = try await provider.respond(to: ModelRequestFactory.makeRequest(
            messages: messages,
            context: emptyContext,
            kind: .taskExtraction,
            privacyBoundary: .byok(.openAI)
        ))

        XCTAssertTrue(response.toolCalls.isEmpty)
        let legacy = try NextModelLegacyAdapter.legacyResponse(
            from: response,
            kind: .taskExtraction,
            messages: messages
        )
        guard case let .commentaryFallback(text, intent) = legacy else {
            return XCTFail("Expected active OpenAI fallback")
        }
        XCTAssertEqual(text, "I could not structure this request.")
        XCTAssertEqual(intent, .taskExtraction)
    }

    func testActiveGeminiProviderExtractsFencedStructuredText() async throws {
        let payload = #"{"tasks":[{"title":"File taxes","project":null,"date":null,"timeWindow":null}]}"#
        let session = makeProviderSession { request in
            XCTAssertTrue(request.url?.absoluteString.contains("generativelanguage.googleapis.com") == true)
            return [
                "candidates": [[
                    "finishReason": "STOP",
                    "content": ["parts": [["text": "```json\n\(payload)\n```"]]]
                ]]
            ]
        }
        let provider = GeminiModelProvider(session: session, apiKeyLoader: { "key" })
        let messages = [ChatMessage(sender: .user, text: "Add file taxes")]
        let response = try await provider.respond(to: ModelRequestFactory.makeRequest(
            messages: messages,
            context: emptyContext,
            kind: .taskExtraction,
            privacyBoundary: .byok(.gemini)
        ))

        let legacy = try NextModelLegacyAdapter.legacyResponse(
            from: response,
            kind: .taskExtraction,
            messages: messages
        )
        guard case .proposal = legacy else { return XCTFail("Expected active Gemini proposal") }
    }

    func testTaskExtractionWithoutStructuredOrTextContentStillFails() {
        let response = ModelResponse(
            text: nil,
            structuredOutput: nil,
            toolCalls: [],
            stopReason: .completed,
            provider: ModelProviderIdentity(
                id: .openAI,
                displayName: "OpenAI",
                modelName: "test",
                kind: .bringYourOwnKey
            ),
            usage: .zero,
            continuationMetadata: [:]
        )
        XCTAssertThrowsError(try NextModelLegacyAdapter.legacyResponse(
            from: response,
            kind: .taskExtraction,
            messages: [ChatMessage(sender: .user, text: "Add file taxes")]
        ))
    }

    private var emptyContext: MarkdownTaskParser.CompactedContext {
        .init(projectTitle: "Workspace", activeLines: [], flaggedLines: [], droppedArchiveCount: 0)
    }

    private func makeProviderSession(
        handler: @escaping (URLRequest) throws -> [String: Any]
    ) -> URLSession {
        ModelProviderURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelProviderURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func requestBodyData(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
            if count == 0 { break }
            result.append(buffer, count: count)
        }
        return result
    }
}

private final class ModelProviderURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> [String: Any])?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let object = try handler(request)
            let data = try JSONSerialization.data(withJSONObject: object)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private nonisolated final class RecordingModelProvider: NextModelProvider, @unchecked Sendable {
    let identity: ModelProviderIdentity
    let capabilities = ModelCapabilities(
        streaming: .buffered,
        features: [.structuredOutput],
        contextWindowTokens: 10_000,
        maximumOutputTokens: 1_000
    )

    init(id: ModelProviderID) {
        identity = ModelProviderIdentity(
            id: id,
            displayName: id.rawValue,
            modelName: "test",
            kind: .bringYourOwnKey
        )
    }

    func availability() async -> ModelProviderAvailability { .available }

    func respond(to request: ModelRequest) async throws -> ModelResponse {
        ModelResponse(
            text: "ok",
            structuredOutput: nil,
            toolCalls: [],
            stopReason: .completed,
            provider: identity,
            usage: .zero,
            continuationMetadata: [:]
        )
    }
}
