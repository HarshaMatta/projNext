import XCTest
import FoundationModels
@testable import Next

final class AITierRouterTests: XCTestCase {
    func testExecutionModeIsUnavailableWhenSourcePreferenceIsUnset() {
        withIsolatedDefaults { defaults in
            XCTAssertEqual(
                executionMode(defaults: defaults),
                .unavailable
            )
        }
    }

    func testExecutionModeUsesSelectedCloudProviderWhenOwnKeyIsValid() {
        withIsolatedDefaults { defaults in
            AIServiceFactory.setSourcePreference(.ownKey, defaults: defaults)
            AIServiceFactory.setSelectedProvider(.gemini, defaults: defaults)

            XCTAssertEqual(
                executionMode(defaults: defaults, apiKey: " valid-key "),
                .cloud(.gemini)
            )
        }
    }

    func testExecutionModeIsUnavailableWhenOwnKeyIsMissing() {
        withIsolatedDefaults { defaults in
            AIServiceFactory.setSourcePreference(.ownKey, defaults: defaults)

            XCTAssertEqual(
                executionMode(defaults: defaults, apiKey: nil),
                .unavailable
            )
        }
    }

    func testExecutionModeIsUnavailableWhenOwnKeyIsEmpty() {
        withIsolatedDefaults { defaults in
            AIServiceFactory.setSourcePreference(.ownKey, defaults: defaults)

            XCTAssertEqual(
                executionMode(defaults: defaults, apiKey: ""),
                .unavailable
            )
        }
    }

    func testExecutionModeIsUnavailableWhenOwnKeyIsWhitespaceOnly() {
        withIsolatedDefaults { defaults in
            AIServiceFactory.setSourcePreference(.ownKey, defaults: defaults)

            XCTAssertEqual(
                executionMode(defaults: defaults, apiKey: " \n\t "),
                .unavailable
            )
        }
    }

    func testExecutionModeUsesOnDeviceAppleIntelligenceWhenEligible() {
        withIsolatedDefaults { defaults in
            AIServiceFactory.setSourcePreference(.appleIntelligence, defaults: defaults)

            XCTAssertEqual(
                executionMode(defaults: defaults, isAppleIntelligenceEligible: true),
                .appleIntelligence(.onDevice)
            )
        }
    }

    func testExecutionModeIsUnavailableWhenAppleIntelligenceIsIneligible() {
        withIsolatedDefaults { defaults in
            AIServiceFactory.setSourcePreference(.appleIntelligence, defaults: defaults)

            XCTAssertEqual(
                executionMode(defaults: defaults, isAppleIntelligenceEligible: false),
                .unavailable
            )
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    func testFoundationModelEligibilityMapsAvailableToTrue() {
        XCTAssertTrue(
            AppleIntelligenceProvider.isEligible(availability: .available)
        )
    }

    @available(iOS 26.0, macOS 26.0, *)
    func testFoundationModelEligibilityMapsEveryUnavailableReasonToFalse() {
        let reasons: [SystemLanguageModel.Availability.UnavailableReason] = [
            .deviceNotEligible,
            .appleIntelligenceNotEnabled,
            .modelNotReady
        ]

        for reason in reasons {
            XCTAssertFalse(
                AppleIntelligenceProvider.isEligible(
                    availability: .unavailable(reason)
                )
            )
        }
    }

    func testUnavailableRouterThrowsTypedFailure() async {
        let router = AITierRouter(executionModeResolver: { .unavailable })

        do {
            _ = try await router.generateResponse(for: [], context: emptyContext, kind: .conversation)
            XCTFail("Expected unavailable router to throw")
        } catch {
            XCTAssertEqual(error as? AITierRouter.RouterError, .unavailable)
        }
    }

    func testCloudProviderFailurePropagatesWithoutMockFallback() async {
        let expectedError = TestProviderError.failed
        let router = AITierRouter(
            executionModeResolver: { .cloud(.anthropic) },
            cloudProviderFactory: { _ in ThrowingAIProvider(error: expectedError) }
        )

        do {
            _ = try await router.generateResponse(
                for: [ChatMessage(sender: .user, text: "hello")],
                context: emptyContext,
                kind: .conversation
            )
            XCTFail("Expected cloud provider failure to propagate")
        } catch {
            XCTAssertEqual(error as? TestProviderError, expectedError)
        }
    }

    func testAppleIntelligenceModeDispatchesToAppleProvider() async throws {
        let expected = AITaskProposal(
            id: UUID(),
            displayText: "File taxes",
            proposedTaskLine: "- [ ] File taxes [status: active]",
            preferredProjectTitle: "General"
        )
        let router = AITierRouter(
            executionModeResolver: { .appleIntelligence(.onDevice) },
            appleProviderFactory: {
                StaticAIProvider(response: .proposal(expected))
            }
        )

        let response = try await router.generateResponse(
            for: [ChatMessage(sender: .user, text: "File taxes")],
            context: emptyContext,
            kind: .taskExtraction
        )

        guard case let .proposal(proposal) = response else {
            return XCTFail("Expected the injected Apple provider response")
        }
        XCTAssertEqual(proposal, expected)
    }

    func testCloudRouterForwardsOriginalMessagesAndContextWithoutComposingDuplicateContext() async throws {
        let provider = CapturingAIProvider(
            response: .commentary(
                #"{"tasks":[{"title":"File taxes","project":null,"date":null,"timeWindow":null}]}"#
            )
        )
        let router = AITierRouter(
            executionModeResolver: { .cloud(.openAI) },
            cloudProviderFactory: { _ in provider }
        )
        let messages = [ChatMessage(sender: .user, text: "File taxes")]

        _ = try await router.generateResponse(
            for: messages,
            context: emptyContext,
            kind: .taskExtraction
        )

        XCTAssertEqual(provider.messages, messages)
        XCTAssertEqual(provider.context, emptyContext)
        XCTAssertEqual(provider.kind, .taskExtraction)
    }

    func testOpenAIAndGeminiExtractionRetainTextJSONCompatibility() async throws {
        let json = #"{"tasks":[{"title":"File taxes","project":null,"date":null,"timeWindow":null}]}"#
        for provider in [AIProvider.openAI, .gemini] {
            let router = AITierRouter(
                executionModeResolver: { .cloud(provider) },
                cloudProviderFactory: { _ in StaticAIProvider(response: .commentary(json)) }
            )

            let response = try await router.generateResponse(
                for: [ChatMessage(sender: .user, text: "File taxes")],
                context: emptyContext,
                kind: .taskExtraction
            )
            guard case let .proposal(proposal) = response else {
                return XCTFail("Expected text JSON extraction for \(provider)")
            }
            XCTAssertEqual(proposal.items.first?.operation, .create)
            XCTAssertEqual(proposal.items.first?.displayText, "File taxes")
        }
    }

    func testCloudConversationRemainsCommentaryWithoutStructuredDecoding() async throws {
        let router = AITierRouter(
            executionModeResolver: { .cloud(.openAI) },
            cloudProviderFactory: { _ in StaticAIProvider(response: .commentary("plain commentary")) }
        )

        let response = try await router.generateResponse(
            for: [ChatMessage(sender: .user, text: "Explain the plan")],
            context: emptyContext,
            kind: .conversation
        )

        guard case let .commentary(text) = response else {
            return XCTFail("Expected commentary response")
        }
        XCTAssertEqual(text, "plain commentary")
    }

    @available(iOS 26.0, macOS 26.0, *)
    func testAppleExtractionPromptContainsRequestAndContextOnce() {
        let request = "Create the launch brief"
        let context = MarkdownTaskParser.CompactedContext(
            projectTitle: "Workspace",
            activeLines: ["active-context-line"],
            flaggedLines: ["flagged-context-line"],
            droppedArchiveCount: 0
        )
        let base = AppleIntelligenceProvider.modelPrompt(
            messages: [ChatMessage(sender: .user, text: request)],
            context: context
        )
        let prompt = AppleIntelligenceProvider.taskExtractionPrompt(basePrompt: base)

        XCTAssertEqual(prompt.components(separatedBy: request).count - 1, 1)
        XCTAssertEqual(prompt.components(separatedBy: "active-context-line").count - 1, 1)
        XCTAssertEqual(prompt.components(separatedBy: "flagged-context-line").count - 1, 1)
        XCTAssertTrue(prompt.contains("Vault context:"))
        XCTAssertFalse(prompt.contains("Workspace context:"))
    }

    private var emptyContext: MarkdownTaskParser.CompactedContext {
        MarkdownTaskParser.CompactedContext(
            projectTitle: "Test",
            activeLines: [],
            flaggedLines: [],
            droppedArchiveCount: 0
        )
    }

    private func executionMode(
        defaults: UserDefaults,
        apiKey: String? = nil,
        isAppleIntelligenceEligible: Bool = false
    ) -> AITierRouter.ExecutionMode {
        AITierRouter.executionMode(
            defaults: defaults,
            apiKeyLoader: { _ in apiKey },
            appleIntelligenceEligibility: { isAppleIntelligenceEligible }
        )
    }

    private func withIsolatedDefaults(_ body: (UserDefaults) -> Void) {
        let suiteName = "AITierRouterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        body(defaults)
    }
}

private enum TestProviderError: Error, Equatable {
    case failed
}

private struct ThrowingAIProvider: AIProviding {
    let error: TestProviderError

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        throw error
    }
}

private struct StaticAIProvider: AIProviding {
    let response: AIProviderResponse

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        response
    }
}

private final class CapturingAIProvider: AIProviding {
    let response: AIProviderResponse
    private(set) var messages: [ChatMessage] = []
    private(set) var context: MarkdownTaskParser.CompactedContext?
    private(set) var kind: AIRequestKind?

    init(response: AIProviderResponse) {
        self.response = response
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        self.messages = messages
        self.context = context
        self.kind = kind
        return response
    }
}
