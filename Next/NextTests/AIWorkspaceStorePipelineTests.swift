import XCTest
@testable import Next

@MainActor
final class AIWorkspaceStorePipelineTests: XCTestCase {
    func testIneligibleAppleIntelligenceRejectsMessageBeforeCreatingConversation() async {
        let defaults = makeIsolatedDefaults()
        AIServiceFactory.setSourcePreference(.appleIntelligence, defaults: defaults)
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            conversationStore: AIConversationStore(defaults: defaults),
            executionModeResolver: {
                AITierRouter.executionMode(
                    defaults: defaults,
                    apiKeyLoader: { _ in nil },
                    appleIntelligenceEligibility: { false }
                )
            }
        )

        let conversationID = await store.startConversation(
            initialPrompt: "Schedule a task tomorrow",
            using: router
        )

        XCTAssertNil(conversationID)
        XCTAssertTrue(store.conversations.isEmpty)
        XCTAssertNil(store.selectedConversationID)
    }

    func testExactCompletionIntentMutatesLocallyAndSkipsProviderAndContextBuilder() async throws {
        let task = try makeTask(
            rawLine: "- [ ] File taxes [status: active]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        var contextBuilderCallCount = 0
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults()),
            contextBuilder: { _, _, _, _ in
                contextBuilderCallCount += 1
                return MarkdownTaskParser.CompactedContext(
                    projectTitle: "Workspace",
                    activeLines: [],
                    flaggedLines: [],
                    droppedArchiveCount: 0
                )
            }
        )

        _ = await store.startConversation(initialPrompt: "mark File taxes done", using: router)

        XCTAssertEqual(router.completedTaskTitles, ["File taxes"])
        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertEqual(contextBuilderCallCount, 0)
        XCTAssertEqual(store.selectedConversation?.messages.last?.text, "Marked File taxes complete.")
    }

    func testAmbiguousMessageBuildsContextAndCallsProvider() async throws {
        let task = try makeTask(
            rawLine: "- [ ] File taxes [status: active] [date: 2026-06-19]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        var capturedRawLines: [String] = []
        var capturedReferencedKeywords: Set<String> = []
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults()),
            contextBuilder: { projectTitle, rawLines, referencedDates, referencedKeywords in
                capturedRawLines = rawLines
                capturedReferencedKeywords = referencedKeywords
                return MarkdownTaskParser().compactedContext(
                    for: projectTitle,
                    rawLines: rawLines,
                    referencedDates: referencedDates,
                    referencedKeywords: referencedKeywords
                )
            }
        )

        _ = await store.startConversation(initialPrompt: "help me think about File taxes", using: router)

        XCTAssertEqual(router.completedTaskTitles, [])
        XCTAssertEqual(provider.generateResponseCallCount, 1)
        XCTAssertEqual(capturedRawLines, [task.rawLine])
        XCTAssertTrue(capturedReferencedKeywords.contains("File taxes"))
        XCTAssertEqual(provider.lastContext?.projectTitle, "Workspace")
        XCTAssertTrue(provider.lastContext?.activeLines.contains { $0.contains("File taxes") } == true)
    }

    func testSchedulingProposalUsesCleanTitle() async throws {
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: MockAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(
            initialPrompt: "Can you schedule an event tomorrow from 5-6 called flying",
            using: router
        )

        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(proposal.displayText, "Flying")
        XCTAssertEqual(proposal.proposedTaskLine, "- [ ] Flying [status: active]")

        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        store.confirmProposal(proposal, in: conversationID, using: router)
        XCTAssertEqual(router.injectedLines, ["- [ ] Flying [status: active]"])
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "AIWorkspaceStorePipelineTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}

private final class RecordingAIProvider: AIProviding {
    private(set) var generateResponseCallCount = 0
    private(set) var lastMessages: [ChatMessage] = []
    private(set) var lastContext: MarkdownTaskParser.CompactedContext?

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        generateResponseCallCount += 1
        lastMessages = messages
        lastContext = context
        return .commentary("provider response")
    }
}

@MainActor
private final class RecordingAIWorkspaceRouter: AIWorkspaceRouting {
    let aiRoutableTasks: [TaskItem]
    private(set) var completedTaskTitles: [String] = []
    private(set) var appendedAIContexts: [String] = []
    private(set) var injectedPrompts: [String] = []
    private(set) var injectedLines: [String] = []

    var projectTitles: [String] {
        Array(Set(aiRoutableTasks.map(\.projectTitle))).sorted()
    }

    init(tasks: [TaskItem]) {
        aiRoutableTasks = tasks
    }

    func appendAIContext(_ text: String, matching prompt: String) {
        appendedAIContexts.append(prompt)
    }

    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?) {
        injectedLines.append(line)
        injectedPrompts.append(prompt)
    }

    func completeTask(_ task: TaskItem) {
        completedTaskTitles.append(task.displayDescription)
    }
}
