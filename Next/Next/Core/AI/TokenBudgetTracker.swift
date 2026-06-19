import Foundation

nonisolated struct TokenUsage: Equatable, Sendable {
    let inputTokens: Int
    let outputTokens: Int

    var totalTokens: Int {
        inputTokens + outputTokens
    }
}

nonisolated final class TokenBudgetTracker {
    static let shared = TokenBudgetTracker()

    enum BudgetError: Error, Equatable {
        case overDailyLimit(used: Int, limit: Int)
        case burstRateExceeded
    }

    private static let defaultDailyTokenLimit = 100_000
    private static let defaultMaxRequestsPerMinute = 20

    private let dailyTokenLimit: Int
    private let maxRequestsPerMinute: Int
    private let now: () -> Date
    private var requestTimestamps: [Date] = []

    private(set) var dailyUsage: Int

    init(
        dailyTokenLimit: Int = defaultDailyTokenLimit,
        maxRequestsPerMinute: Int = defaultMaxRequestsPerMinute,
        dailyUsage: Int = 0,
        now: @escaping () -> Date = Date.init
    ) {
        self.dailyTokenLimit = dailyTokenLimit
        self.maxRequestsPerMinute = maxRequestsPerMinute
        self.dailyUsage = dailyUsage
        self.now = now
    }

    func estimateTokens(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) -> Int {
        let messageCharacters = messages.reduce(0) { $0 + $1.text.count }
        let activeContextCharacters = context.activeLines.reduce(0) { $0 + $1.count }
        let flaggedContextCharacters = context.flaggedLines.reduce(0) { $0 + $1.count }

        return (messageCharacters + activeContextCharacters + flaggedContextCharacters) / 4
    }

    func assertWithinBudget(_ estimate: Int, config: AIServiceConfiguration) throws {
        if case .subscriptionProxy = config {
            guard dailyUsage + estimate <= dailyTokenLimit else {
                throw BudgetError.overDailyLimit(used: dailyUsage, limit: dailyTokenLimit)
            }
        }

        let currentDate = now()
        requestTimestamps = requestTimestamps.filter { currentDate.timeIntervalSince($0) < 60 }
        guard requestTimestamps.count < maxRequestsPerMinute else {
            throw BudgetError.burstRateExceeded
        }

        requestTimestamps.append(currentDate)
    }

    func reconcile(actual: TokenUsage, config: AIServiceConfiguration) {
        if case .subscriptionProxy = config {
            dailyUsage += actual.totalTokens
        }
    }
}
