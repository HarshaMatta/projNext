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
        await store.confirmProposal(proposal, in: conversationID, using: router)
        XCTAssertEqual(router.injectedLines, ["- [ ] Flying [status: active]"])
    }

    func testBatchScheduleApprovalMutatesExistingStableIDsWithoutInjectingTasks() async throws {
        let stableID = "11111111-1111-1111-1111-111111111111"
        let task = try makeTask(
            rawLine: "- [ ] Plan launch [status: active] [estimate: 30m] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "plan my week", using: router)

        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(proposal.items.count, 1)
        XCTAssertEqual(proposal.items[0].operation, .scheduleExisting)
        XCTAssertEqual(proposal.items[0].sourceStableID, stableID)

        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let staleLine = MarkdownTaskParser().removingToken(
            named: "estimate",
            in: proposal.items[0].proposedTaskLine
        )
        let staleProposal = AITaskProposal(
            id: proposal.id,
            items: [
                AITaskProposalItem(
                    id: proposal.items[0].id,
                    displayText: proposal.items[0].displayText,
                    proposedTaskLine: staleLine,
                    preferredProjectTitle: proposal.items[0].preferredProjectTitle,
                    operation: .scheduleExisting,
                    sourceStableID: stableID
                )
            ]
        )
        await store.confirmProposal(staleProposal, in: conversationID, using: router)

        XCTAssertTrue(router.injectedLines.isEmpty)
        XCTAssertEqual(router.appliedBatchRequests.count, 1)
        XCTAssertEqual(router.appliedBatchRequests[0].task.stableID, stableID)
        XCTAssertTrue(router.appliedBatchRequests[0].updatedLine.contains("[estimate: 30m]"))
        XCTAssertNotNil(router.appliedBatchRequests[0].scheduledDate)
        XCTAssertNotNil(router.appliedBatchRequests[0].scheduledTimeWindow)
    }

    func testSchedulingApprovalWithMissingStableIDAbortsEntireSelection() async throws {
        let stableID = "22222222-2222-2222-2222-222222222222"
        let task = try makeTask(
            rawLine: "- [ ] Existing [status: active] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let proposal = AITaskProposal(
            items: [
                AITaskProposalItem(
                    displayText: "Missing",
                    proposedTaskLine: "- [ ] Missing [status: scheduled] [date: 2026-08-03] [time: 09:00-09:30] <!-- id: missing -->",
                    preferredProjectTitle: "General",
                    operation: .scheduleExisting,
                    sourceStableID: "missing"
                )
            ]
        )

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertTrue(router.appliedBatchRequests.isEmpty)
        XCTAssertTrue(router.injectedLines.isEmpty)
        XCTAssertEqual(router.banners, ["Schedule changed — regenerate the week plan before approving"])
    }

    func testConfirmProposalResolvesProjectsThenRebuildsOnceAndInjectsOneBatch() async throws {
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: MockAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let proposal = AITaskProposal(
            items: [
                AITaskProposalItem(
                    displayText: "Alpha one",
                    proposedTaskLine: "- [ ] Alpha one [status: active]",
                    preferredProjectTitle: "Alpha"
                ),
                AITaskProposalItem(
                    displayText: "Alpha two",
                    proposedTaskLine: "- [ ] Alpha two [status: active]",
                    preferredProjectTitle: "alpha"
                ),
                AITaskProposalItem(
                    displayText: "Beta one",
                    proposedTaskLine: "- [ ] Beta one [status: active]",
                    preferredProjectTitle: "Beta"
                )
            ]
        )

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertEqual(router.resolvedProjectNames, ["Alpha", "Beta"])
        XCTAssertEqual(router.rebuildCallCount, 1)
        XCTAssertEqual(router.batchInjectionCallCount, 1)
        XCTAssertEqual(router.injectedLinesByProject["Alpha"]?.count, 2)
        XCTAssertEqual(router.injectedLinesByProject["Beta"]?.count, 1)
        XCTAssertEqual(
            router.calls,
            ["ensure:Alpha", "ensure:Beta", "rebuild", "injectBatch"]
        )
    }

    func testConfirmProposalFallsBackToGeneralAndShowsBannerAfterSuccessfulBatch() async throws {
        let router = RecordingAIWorkspaceRouter(tasks: [])
        router.projectsThatFailResolution = ["Broken"]
        let store = AIWorkspaceStore(
            provider: MockAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let proposal = AITaskProposal(
            items: [
                AITaskProposalItem(
                    displayText: "Fallback",
                    proposedTaskLine: "- [ ] Fallback [status: active]",
                    preferredProjectTitle: "Broken"
                ),
                AITaskProposalItem(
                    displayText: "General",
                    proposedTaskLine: "- [ ] General [status: active]",
                    preferredProjectTitle: "general"
                )
            ]
        )

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertEqual(router.injectedLinesByProject["General"]?.count, 2)
        XCTAssertEqual(
            router.banners,
            ["Some tasks were added to General because their project could not be created."]
        )
        XCTAssertEqual(Array(router.calls.suffix(2)), ["injectBatch", "banner"])
    }

    func testConfirmProposalSurfacesInjectionFailureAndDoesNotAppendSuccess() async throws {
        let router = RecordingAIWorkspaceRouter(tasks: [])
        router.shouldFailBatchInjection = true
        let store = AIWorkspaceStore(
            provider: MockAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let messageCountBeforeConfirmation = try XCTUnwrap(store.selectedConversation).messages.count
        let proposal = AITaskProposal(
            displayText: "Will fail",
            proposedTaskLine: "- [ ] Will fail [status: active]",
            preferredProjectTitle: "General"
        )

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertEqual(router.banners, ["Unable to inject tasks"])
        XCTAssertEqual(store.selectedConversation?.messages.count, messageCountBeforeConfirmation)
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
    let stagingBacklogTasks: [TaskItem]
    private(set) var completedTaskTitles: [String] = []
    private(set) var appendedAIContexts: [String] = []
    private(set) var injectedPrompts: [String] = []
    private(set) var injectedLines: [String] = []
    private(set) var injectedLinesByProject: [String: [String]] = [:]
    private(set) var resolvedProjectNames: [String] = []
    private(set) var rebuildCallCount = 0
    private(set) var batchInjectionCallCount = 0
    private(set) var banners: [String] = []
    private(set) var calls: [String] = []
    private(set) var appliedBatchRequests: [BatchTaskMutationRequest] = []
    var projectsThatFailResolution: Set<String> = []
    var shouldFailBatchInjection = false

    var projectTitles: [String] {
        Array(Set(aiRoutableTasks.map(\.projectTitle))).sorted()
    }

    var scheduledBlocksByDate: [String: [ScheduleBlock]] = [:]

    func defaultStagingVisibleDates() -> [String] {
        ["2026-08-01", "2026-08-02", "2026-08-03"]
    }

    init(tasks: [TaskItem]) {
        aiRoutableTasks = tasks
        stagingBacklogTasks = tasks
    }

    func appendAIContext(_ text: String, matching prompt: String) {
        appendedAIContexts.append(prompt)
    }

    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?) {
        injectedLines.append(line)
        injectedPrompts.append(prompt)
    }

    func injectApprovedTasks(_ linesByProject: [String: [String]]) async throws {
        calls.append("injectBatch")
        batchInjectionCallCount += 1
        if shouldFailBatchInjection {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        injectedLinesByProject = linesByProject
        injectedLines.append(contentsOf: linesByProject.values.flatMap { $0 })
    }

    func applyBatchAndWait(_ requests: [BatchTaskMutationRequest]) async throws -> ConflictSafeWriteResult {
        calls.append("applyBatch")
        appliedBatchRequests = requests
        return .success
    }

    func ensureProjectExists(named name: String) async throws -> String {
        calls.append("ensure:\(name)")
        resolvedProjectNames.append(name)
        if projectsThatFailResolution.contains(name) {
            throw CocoaError(.fileWriteNoPermission)
        }
        return name
    }

    func rebuildDerivedState() {
        calls.append("rebuild")
        rebuildCallCount += 1
    }

    func emitBanner(_ message: String) {
        calls.append("banner")
        banners.append(message)
    }

    func completeTask(_ task: TaskItem) {
        completedTaskTitles.append(task.displayDescription)
    }
}
