import Foundation

nonisolated struct TokenUsage: Equatable, Sendable {
    let inputTokens: Int
    let outputTokens: Int

    var totalTokens: Int {
        inputTokens + outputTokens
    }
}

nonisolated final class TokenBudgetTracker: @unchecked Sendable {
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
    private let lock = NSLock()
    private var requestTimestamps: [Date] = []
    private var storedDailyUsage: Int

    var dailyUsage: Int { lock.withLock { storedDailyUsage } }

    init(
        dailyTokenLimit: Int = defaultDailyTokenLimit,
        maxRequestsPerMinute: Int = defaultMaxRequestsPerMinute,
        dailyUsage: Int = 0,
        now: @escaping () -> Date = Date.init
    ) {
        self.dailyTokenLimit = dailyTokenLimit
        self.maxRequestsPerMinute = maxRequestsPerMinute
        self.storedDailyUsage = dailyUsage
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
        try lock.withLock {
        if case .subscriptionProxy = config {
            guard storedDailyUsage + estimate <= dailyTokenLimit else {
                throw BudgetError.overDailyLimit(used: storedDailyUsage, limit: dailyTokenLimit)
            }
        }

        let currentDate = now()
        requestTimestamps = requestTimestamps.filter { currentDate.timeIntervalSince($0) < 60 }
        guard requestTimestamps.count < maxRequestsPerMinute else {
            throw BudgetError.burstRateExceeded
        }

        requestTimestamps.append(currentDate)
        }
    }

    func reconcile(actual: TokenUsage, config: AIServiceConfiguration) {
        lock.withLock {
            if case .subscriptionProxy = config {
                storedDailyUsage += actual.totalTokens
            }
        }
    }

    func preflight(_ request: ModelRequest, capabilities: ModelCapabilities) throws -> Int {
        let characters = request.context.reduce(0) { $0 + $1.text.count }
        let conservativeEstimate = max(1, characters / 3)
        if let limit = capabilities.contextWindowTokens, conservativeEstimate > limit {
            throw NextModelError.contextTooLarge(observedTokens: conservativeEstimate, limit: limit)
        }
        return conservativeEstimate
    }

    func reconcile(actual: ModelUsage) {
        lock.withLock {
            storedDailyUsage += actual.inputTokens + actual.outputTokens
        }
    }
}
