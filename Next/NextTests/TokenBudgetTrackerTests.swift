import XCTest
@testable import Next

final class TokenBudgetTrackerTests: XCTestCase {
    func testSubscriptionProxyThrowsWhenDailyLimitExceeded() {
        let tracker = TokenBudgetTracker(dailyTokenLimit: 100, dailyUsage: 90)

        XCTAssertThrowsError(
            try tracker.assertWithinBudget(11, config: .subscriptionProxy(sessionToken: "session"))
        ) { error in
            XCTAssertEqual(
                error as? TokenBudgetTracker.BudgetError,
                .overDailyLimit(used: 90, limit: 100)
            )
        }
    }

    func testSubscriptionProxyThrowsWhenBurstRateExceeded() throws {
        let clock = MutableClock()
        let tracker = TokenBudgetTracker(maxRequestsPerMinute: 2, now: clock.now)
        let config = AIServiceConfiguration.subscriptionProxy(sessionToken: "session")

        try tracker.assertWithinBudget(1, config: config)
        try tracker.assertWithinBudget(1, config: config)

        XCTAssertThrowsError(try tracker.assertWithinBudget(1, config: config)) { error in
            XCTAssertEqual(error as? TokenBudgetTracker.BudgetError, .burstRateExceeded)
        }
    }

    func testBYOKThrowsWhenBurstRateExceeded() throws {
        let clock = MutableClock()
        let tracker = TokenBudgetTracker(maxRequestsPerMinute: 1, now: clock.now)
        let config = AIServiceConfiguration.byok(provider: .anthropic, apiKey: "fake-key")

        try tracker.assertWithinBudget(1, config: config)

        XCTAssertThrowsError(try tracker.assertWithinBudget(1, config: config)) { error in
            XCTAssertEqual(error as? TokenBudgetTracker.BudgetError, .burstRateExceeded)
        }
    }

    func testBYOKBypassesDailyLimit() throws {
        let tracker = TokenBudgetTracker(dailyTokenLimit: 10, dailyUsage: 10)

        XCTAssertNoThrow(
            try tracker.assertWithinBudget(
                1_000,
                config: .byok(provider: .openAI, apiKey: "fake-key")
            )
        )
    }

    func testReconcileUpdatesDailyUsageOnlyForSubscriptionProxy() {
        let tracker = TokenBudgetTracker()
        let usage = TokenUsage(inputTokens: 7, outputTokens: 13)

        tracker.reconcile(actual: usage, config: .byok(provider: .anthropic, apiKey: "fake-key"))
        XCTAssertEqual(tracker.dailyUsage, 0)

        tracker.reconcile(actual: usage, config: .subscriptionProxy(sessionToken: "session"))
        XCTAssertEqual(tracker.dailyUsage, 20)
    }

    func testEstimateTokensIncludesMessagesActiveContextAndFlaggedContext() {
        let tracker = TokenBudgetTracker()
        let messages = [
            ChatMessage(sender: .user, text: "12345678"),
            ChatMessage(sender: .assistant, text: "1234")
        ]
        let context = MarkdownTaskParser.CompactedContext(
            projectTitle: "General",
            activeLines: ["123456789012"],
            flaggedLines: ["1234"],
            droppedArchiveCount: 0
        )

        XCTAssertEqual(tracker.estimateTokens(messages: messages, context: context), 7)
    }
}

private final class MutableClock {
    private let fixedDate = Date(timeIntervalSince1970: 1_000)

    func now() -> Date {
        fixedDate
    }
}
