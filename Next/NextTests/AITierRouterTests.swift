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

    func testFoundationModelEligibilityMapsAvailableToTrue() {
        XCTAssertTrue(
            AppleIntelligenceProvider.isEligible(availability: .available)
        )
    }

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
            _ = try await router.generateResponse(for: [], context: emptyContext)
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
                context: emptyContext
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
            context: emptyContext
        )

        guard case let .proposal(proposal) = response else {
            return XCTFail("Expected the injected Apple provider response")
        }
        XCTAssertEqual(proposal, expected)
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
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        throw error
    }
}

private struct StaticAIProvider: AIProviding {
    let response: AIProviderResponse

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        response
    }
}
