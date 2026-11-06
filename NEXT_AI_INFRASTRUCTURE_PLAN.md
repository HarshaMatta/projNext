> **V2 planning update (2026-11-03):** For the structured-storage and assistant-integration rebuild, start at [the Next V2 delivery hub](planning/next-v2/README.md). This document is retained as historical context; its checkboxes are not the live V2 progress tracker.

# Next — Hybrid AI Infrastructure: Implementation Plan
*(Quality-first revision of Artifact 4)*

## 0. Operating Principle

The model is not a "last resort." It is the right tool for anything that requires judgment, and code is the right tool for anything that doesn't. Streamlining only applies to the second category.

Two failure modes are explicitly disallowed in everything below:

1. **Wasting tokens on work code already does well** — re-parsing markdown the model doesn't need to see raw, re-deriving structure the parser already knows, sending whitespace and historical noise that carries zero decision-relevant information.
2. **Degrading correctness to save cost** — truncating context under budget pressure, caching mutation-bearing responses, pruning "statistically unlikely" task records, or routing ambiguous requests to a cheaper model because they *look* simple.

If there's ever a tradeoff between the two, quality wins. Every component below is built so that the deterministic shortcut only fires when there is no interpretive ambiguity at all — otherwise it falls through to a full-context model call.

---

## 1. Architectural Flow

```
User types in AI chat tab
        │
        ▼
IntentRouter.resolve()  ── confidence-gated, structural-only ──┐
        │                                                       │
   exact, unambiguous                                  anything ambiguous,
   command match                                       judgment-bearing,
        │                                               or multi-task
        ▼                                                       │
TaskMutationService                                              ▼
(direct vault write,                                  MarkdownTaskParser
 zero model calls)                                    .compactedContext()
        │                                              (lossless w.r.t. anything
        ▼                                               referenced or flagged)
   UI updates instantly                                          │
                                                                  ▼
                                                   PromptBuilder
                                                   static system block (cached)
                                                   + flagged/active context
                                                   + last 10 chat turns (tail)
                                                                  │
                                                                  ▼
                                                   TokenBudgetTracker
                                                   (pre-flight estimate,
                                                    never truncates content —
                                                    surfaces budget errors instead)
                                                                  │
                                                                  ▼
                                                   HybridAIProvider
                                                   ┌────────────┴────────────┐
                                                   ▼                          ▼
                                              BYOK (Keychain)         SubscriptionProxy
                                              direct to provider      → Next's secure proxy
                                                   │                          │
                                                   └────────────┬─────────────┘
                                                                ▼
                                                   Structured AIResponse
                                                   (commentary or AITaskProposal)
                                                                │
                                                                ▼
                                                   User reviews/confirms
                                                                │
                                                                ▼
                                                   Vault write (markdown)
```

The only branch point that skips the model entirely is the `IntentRouter`, and it's deliberately narrow: it resolves things like "mark X done" or "move X to tomorrow" when there's an exact title match and an unambiguous verb. Anything with multiple candidate tasks, relative priority language, "should," "why," or "help me think through" goes to the model with full context — no partial credit for "probably fine."

---

## 2. Local Optimization Seam: `MarkdownTaskParser` Extension

This strips formatting noise and genuinely inert history. It never makes a relevance judgment call — anything the user's own query plausibly references is kept regardless of age.

```swift
import Foundation

extension MarkdownTaskParser {

    /// Compacted, AI-context-ready view of a project's state.
    /// Drops formatting and dead history only — never live decision-relevant data.
    struct CompactedContext {
        let projectTitle: String
        let activeLines: [String]      // dense, metadata-preserving lines
        let flaggedLines: [String]     // overdue / due-today / explicitly referenced
        let droppedArchiveCount: Int   // transparency over silence
    }

    func compactedContext(
        for projectTitle: String,
        rawLines: [String],
        referencedDates: Set<String> = [],
        referencedKeywords: Set<String> = []
    ) -> CompactedContext {

        var active: [String] = []
        var flagged: [String] = []
        var droppedArchive = 0

        for line in rawLines {
            guard let task = parseTaskLine(line) else { continue }

            let isOldCompleted = task.isComplete && task.daysSinceCompletion > 30

            // Guardrail: never drop a line the query plausibly references,
            // even if it's technically archived.
            let isExplicitlyReferenced =
                referencedDates.contains(task.dateString ?? "") ||
                referencedKeywords.contains { task.rawText.localizedCaseInsensitiveContains($0) }

            if isOldCompleted && !isExplicitlyReferenced {
                droppedArchive += 1
                continue
            }

            let dense = densify(task)
            active.append(dense)

            if task.isOverdue || task.isDueToday || isExplicitlyReferenced {
                flagged.append(dense)
            }
        }

        return CompactedContext(
            projectTitle: projectTitle,
            activeLines: active,
            flaggedLines: flagged,
            droppedArchiveCount: droppedArchive
        )
    }

    /// Pure formatting compression — strips markdown/whitespace, keeps every
    /// semantic token (priority, effort, tag, date). Never a content decision.
    private func densify(_ task: ParsedTask) -> String {
        var parts: [String] = [task.title]
        if let p = task.priority { parts.append("[p:\(p)]") }
        if let e = task.effortMinutes { parts.append("[e:\(e)m]") }
        if let t = task.tag { parts.append("[t:\(t)]") }
        if let d = task.dateString { parts.append("[d:\(d)]") }
        return parts.joined(separator: " ")
    }
}
```

### Confidence-gated intent resolution

```swift
import Foundation

/// Unambiguous, structural requests resolved locally with zero model calls.
/// The bar is strict — this is a confidence gate, not a coverage-maximizing
/// classifier. A false-positive local resolution is worse than an
/// unnecessary model call, so ties always go to the model.
enum LocalIntent {
    case markComplete(taskID: String)
    case reschedule(taskID: String, to: Date)
    case none  // explicit: route to the model with full context
}

struct IntentRouter {

    private let exactCommandPatterns:
        [(NSRegularExpression, (NSTextCheckingResult, String) -> LocalIntent?)] = [
        // e.g. "mark <exact task title> done", "complete <exact task title>"
        // Deliberately small set — exact verbs, exact title matches only.
    ]

    func resolve(_ input: String, knownTaskTitles: [String]) -> LocalIntent {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)

        for (regex, handler) in exactCommandPatterns {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = regex.firstMatch(in: trimmed, range: range),
               let intent = handler(match, trimmed) {
                return intent
            }
        }

        // Anything involving "should," "help," "why," relative priority,
        // multiple tasks, or no exact title match → always .none.
        return .none
    }
}
```

---

## 3. Hybrid System Architecture: Swift Blueprints

### 3a. `AIServiceConfiguration`

```swift
import Foundation

enum AIServiceConfiguration {
    case byok(provider: ExternalProvider, apiKey: String)
    case subscriptionProxy(sessionToken: String)
}

enum ExternalProvider {
    case anthropic
    case openAI

    var endpoint: URL {
        switch self {
        case .anthropic: return URL(string: "https://api.anthropic.com/v1/messages")!
        case .openAI:     return URL(string: "https://api.openai.com/v1/chat/completions")!
        }
    }

    var keychainAccount: String {
        switch self {
        case .anthropic: return "com.next.app.byok.anthropic"
        case .openAI:     return "com.next.app.byok.openai"
        }
    }
}
```

### 3b. `HybridAIProvider`

```swift
import Foundation

final class HybridAIProvider: AIProviding {

    private let config: AIServiceConfiguration
    private let session: URLSession
    private let budgetTracker: TokenBudgetTracker

    init(
        config: AIServiceConfiguration,
        session: URLSession = .shared,
        budgetTracker: TokenBudgetTracker = .shared
    ) {
        self.config = config
        self.session = session
        self.budgetTracker = budgetTracker
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIResponse {

        // 1. Pre-flight estimate — informs budget UX and gating only.
        //    Never used to truncate context.
        let estimate = budgetTracker.estimateTokens(messages: messages, context: context)
        try budgetTracker.assertWithinBudget(estimate, config: config)

        // 2. Static content (system instructions, schema, tool defs) goes
        //    first to hit provider-side prefix caches. Only the rolling
        //    chat turns and live context sit at the tail.
        let request = try buildRequest(messages: messages, context: context)

        // 3. Execute.
        let (data, response) = try await session.data(for: request)
        try validate(response)

        // 4. Reconcile actual usage once the provider reports it.
        let parsed = try AIResponse(decoding: data)
        budgetTracker.reconcile(actual: parsed.usage, config: config)

        return parsed
    }

    private func buildRequest(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) throws -> URLRequest {

        var request: URLRequest
        var headers: [String: String] = ["Content-Type": "application/json"]

        switch config {
        case .byok(let provider, let apiKey):
            request = URLRequest(url: provider.endpoint)
            headers["Authorization"] = "Bearer \(apiKey)"
        case .subscriptionProxy(let token):
            request = URLRequest(url: AppConfig.proxyEndpoint)
            headers["X-Next-App-Token"] = token
        }

        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpMethod = "POST"
        request.httpBody = try PromptBuilder.encode(
            staticSystemBlock: PromptBuilder.staticSystemPrompt,  // cache-aligned, fixed
            cacheBreakpoint: true,
            flaggedContext: context.flaggedLines,                 // always included, full fidelity
            activeContext: context.activeLines,
            chatHistory: messages.suffix(10)
        )
        return request
    }
}
```

### 3c. `TokenBudgetTracker`

```swift
import Foundation

/// Tracks usage to inform UI and enforce plan limits — never to silently
/// shrink what's sent to the model. A request that needs more context than
/// the current plan allows surfaces that explicitly; it never gets a quietly
/// worse answer.
final class TokenBudgetTracker {
    static let shared = TokenBudgetTracker()

    enum BudgetError: Error {
        case overDailyLimit(used: Int, limit: Int)
        case burstRateExceeded
    }

    private var dailyUsage: Int = 0
    private var requestTimestamps: [Date] = []

    func estimateTokens(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) -> Int {
        let charCount = messages.reduce(0) { $0 + $1.content.count }
            + context.activeLines.reduce(0) { $0 + $1.count }
        return charCount / 4
    }

    func assertWithinBudget(_ estimate: Int, config: AIServiceConfiguration) throws {
        if case .subscriptionProxy = config {
            guard dailyUsage + estimate <= AppConfig.dailyTokenLimit else {
                throw BudgetError.overDailyLimit(used: dailyUsage, limit: AppConfig.dailyTokenLimit)
            }
        }
        // BYOK is never gated by Next's budget — it's the user's own spend.

        let recentRequests = requestTimestamps.filter { Date().timeIntervalSince($0) < 60 }
        guard recentRequests.count < AppConfig.maxRequestsPerMinute else {
            throw BudgetError.burstRateExceeded
        }
        requestTimestamps.append(Date())
    }

    func reconcile(actual: TokenUsage, config: AIServiceConfiguration) {
        if case .subscriptionProxy = config {
            dailyUsage += actual.totalTokens
        }
    }
}
```

### 3d. `KeychainService` (BYOK storage)

```swift
import Security
import Foundation

/// Thin wrapper over Keychain Services for BYOK credentials. Keys never
/// touch UserDefaults, disk-backed caches, or analytics.
struct KeychainService {

    enum KeychainError: Error {
        case storeFailed(OSStatus)
        case retrieveFailed(OSStatus)
    }

    static func store(apiKey: String, for provider: ExternalProvider) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: provider.keychainAccount,
            kSecValueData as String: Data(apiKey.utf8)
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.storeFailed(status) }
    }

    static func retrieve(for provider: ExternalProvider) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: provider.keychainAccount,
            kSecReturnData as String: true
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else {
            throw KeychainError.retrieveFailed(status)
        }
        return key
    }
}
```

---

## 4. Target Architecture Evolution Checklist

| File | Change |
|---|---|
| `MarkdownTaskParser.swift` | Add `compactedContext()` and `densify()` per §2 |
| `AIProviding.swift` | Extend `generateResponse` to accept `CompactedContext`; update `MockAIProvider` to match the new signature |
| `IntentRouter.swift` *(new)* | Confidence-gated local resolution per §2 |
| `AIServiceConfiguration.swift` *(new)* | Enum per §3a |
| `HybridAIProvider.swift` *(new)* | Main implementation per §3b |
| `TokenBudgetTracker.swift` *(new)* | Budget/rate logic per §3c |
| `KeychainService.swift` *(new)* | BYOK storage per §3d |
| `PromptBuilder.swift` *(new)* | Static system prompt template, cache-breakpoint insertion, request encoding |
| `AIWorkspaceStore.swift` | Call `IntentRouter` before composing a model request; on `.none`, build `CompactedContext` and call `HybridAIProvider` |
| `SettingsView.swift` | BYOK key entry (writes via `KeychainService`), subscription/plan toggle, budget-usage display |

---

## 5. Research Techniques Excluded or Constrained, and Why

The deep research reports surfaced a lot of techniques that are real and well-documented, but not all of them are a good fit once "quality first" is the actual constraint:

**Aggressive semantic caching (cosine similarity ~0.92–0.95)** is constrained to static, informational answers only ("how do streak counters work," "what does this metadata tag mean"). It is never used for anything that proposes a schedule or task change — a cached response to "what should I work on next" can be wrong the moment the vault state changes underneath it, and that's a worse outcome than an extra API call.

**Statistical/saliency-based pruning** (dropping "outlier" records that fall outside a key-value distribution) is rejected outright. An outlier task is frequently the overdue or unusual thing the user is actually asking about — pruning by statistical irrelevance is exactly the kind of silent quality loss this plan is built to avoid.

**Router-based downgrading to commodity models for "simple" queries** is not adopted for the conversational AI tab at all. Scheduling judgments that look simple often have second-order effects (conflict checking, priority cascades), so this plan keeps a single quality tier for anything that reaches the model. It may be worth revisiting later as an *opt-in* for a narrowly scoped feature like one-line quick-add parsing, but that's a separate decision, not a default.

**The "Compiled AI" static-workflow paradigm** is a poor fit for the AI chat tab generally, since the value there is flexible reasoning over a user's specific, changing context — not a repetitive, schema-bound transaction. It's a much better match for something like quick-add text parsing ("lunch w/ Sam tmrw 1pm" → structured task), which could be compiled once rather than re-interpreted every time.

What *is* adopted without reservation: prefix-cache alignment (static-first prompt ordering costs nothing and saves real money), context compaction that strips only formatting and provably dead history, transparent budget enforcement instead of silent truncation, and BYOK key isolation via the OS keychain.

---

## 6. Next Step

This is implementation-ready for a coding agent. The natural next artifact is a Codex prompt scoped to one slice at a time — likely starting with `MarkdownTaskParser` + `IntentRouter` (no networking, easy to test in isolation) before touching `HybridAIProvider` and the Settings UI. Want that prompt built next?

