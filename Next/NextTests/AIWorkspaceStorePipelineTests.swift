import XCTest
@testable import Next

@MainActor
final class AIWorkspaceStorePipelineTests: XCTestCase {
    func testCreateProjectProposalIsLocalAndRequiresApproval() async throws {
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [])
        var contextBuilderCallCount = 0
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults()),
            contextBuilder: { _, _, _, _ in
                contextBuilderCallCount += 1
                return .init(projectTitle: "Workspace", activeLines: [], flaggedLines: [], droppedArchiveCount: 0)
            }
        )

        let startedConversationID = await store.startConversation(
            initialPrompt: "Create a new project called Product Launch",
            using: router
        )
        let conversationID = try XCTUnwrap(startedConversationID)
        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)

        XCTAssertEqual(proposal.items.first?.operation, .createProject)
        XCTAssertEqual(proposal.items.first?.destinationProjectTitle, "Product Launch")
        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertEqual(contextBuilderCallCount, 0)
        XCTAssertTrue(router.resolvedProjectNames.isEmpty)

        let confirmed = await store.confirmProposal(proposal, in: conversationID, using: router)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(router.resolvedProjectNames, ["Product Launch"])
        XCTAssertEqual(store.selectedConversation?.messages.compactMap(\.proposal).last?.disposition, .approved)
    }

    func testRenameAndDeleteProjectProposalsCallExplicitRouterOperations() async throws {
        let task = try makeTask(
            rawLine: "- [ ] Launch [status: active]",
            fileURL: URL(fileURLWithPath: "/tmp/Product Launch.tasks.md"),
            projectTitle: "Product Launch"
        )
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        let startedRenameConversation = await store.startConversation(
            initialPrompt: "Rename Product Launch to Release",
            using: router
        )
        let renameConversation = try XCTUnwrap(startedRenameConversation)
        let renameProposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        let renameConfirmed = await store.confirmProposal(renameProposal, in: renameConversation, using: router)
        XCTAssertTrue(renameConfirmed)
        XCTAssertEqual(router.renamedProjects.first?.0, "Product Launch")
        XCTAssertEqual(router.renamedProjects.first?.1, "Release")

        let startedDeleteConversation = await store.startConversation(
            initialPrompt: "Delete Product Launch, move its tasks to General",
            using: router
        )
        let deleteConversation = try XCTUnwrap(startedDeleteConversation)
        let deleteProposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        let deleteConfirmed = await store.confirmProposal(deleteProposal, in: deleteConversation, using: router)
        XCTAssertTrue(deleteConfirmed)
        XCTAssertEqual(router.deletedProjects.first?.0, "Product Launch")
        XCTAssertEqual(router.deletedProjects.first?.1, "General")
    }

    func testDeleteProjectWithoutDestinationClarifiesWithoutProvider() async throws {
        let task = try makeTask(
            rawLine: "- [ ] Launch [status: active]",
            fileURL: URL(fileURLWithPath: "/tmp/Product Launch.tasks.md"),
            projectTitle: "Product Launch"
        )
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "Delete Product Launch", using: router)

        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertNil(store.selectedConversation?.messages.last?.proposal)
        XCTAssertTrue(store.selectedConversation?.messages.last?.text.contains("requires a task destination") == true)
    }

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

    func testBatchScheduleGenerationAvoidsExternalCalendarBusyTime() async throws {
        let stableID = "11111111-1111-1111-1111-111111111112"
        let task = try makeTask(
            rawLine: "- [ ] Focus work [status: active] [estimate: 30m] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        router.externalBusyBlocks = [
            "2026-08-03": [ScheduleBlock(
                id: "calendar-meeting",
                title: "Calendar meeting",
                interval: TimeIntervalBlock(rawValue: "09:00-10:00"),
                palette: .slate,
                isCompleted: false,
                isGhost: true
            )]
        ]
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "plan my week", using: router)

        let item = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal?.items.first)
        XCTAssertTrue(item.proposedTaskLine.contains("[date: 2026-08-03]"))
        XCTAssertTrue(item.proposedTaskLine.contains("[time: 10:00-10:30]"))
        XCTAssertEqual(router.requestedExternalCalendarDates, [["2026-08-01", "2026-08-02", "2026-08-03"]])
    }

    func testSchedulingApprovalRechecksLatestNextAndExternalConflicts() async throws {
        let stableID = "11111111-1111-1111-1111-111111111113"
        let task = try makeTask(
            rawLine: "- [ ] Focus work [status: active] [estimate: 30m] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "plan my week", using: router)
        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        let item = try XCTUnwrap(proposal.items.first)
        let parsed = try XCTUnwrap(MarkdownTaskParser().parseTaskLine(
            rawLine: item.proposedTaskLine,
            fileURL: task.sourceFileURL,
            lineNumber: 0,
            fileModificationDate: nil,
            projectTitle: "General",
            isGeneralTask: true
        ))
        let date = try XCTUnwrap(parsed.scheduledDate)
        let interval = try XCTUnwrap(parsed.scheduledTimeBlock)
        router.scheduledBlocksByDate = [date: [ScheduleBlock(
            id: "new-next-task",
            title: "Newly scheduled task",
            interval: interval,
            palette: .slate,
            isCompleted: false,
            isGhost: false
        )]]
        router.externalBusyBlocks = [date: [ScheduleBlock(
            id: "new-calendar-event",
            title: "New calendar event",
            interval: interval,
            palette: .slate,
            isCompleted: false,
            isGhost: true
        )]]
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        let confirmed = await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertFalse(confirmed)
        XCTAssertTrue(router.appliedBatchRequests.isEmpty)
        XCTAssertTrue(router.banners.last?.contains("conflicts with busy or protected time") == true)
        XCTAssertEqual(store.selectedConversation?.messages.compactMap(\.proposal).last?.disposition, .pending)
    }

    func testModelCreatedScheduledTasksCannotOverlapEachOther() async throws {
        let proposal = AITaskProposal(items: [
            AITaskProposalItem(
                displayText: "First",
                proposedTaskLine: "- [ ] First [status: scheduled] [date: 2026-08-03] [time: 09:00-10:00]",
                preferredProjectTitle: "General",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: "Second",
                proposedTaskLine: "- [ ] Second [status: scheduled] [date: 2026-08-03] [time: 09:30-10:30]",
                preferredProjectTitle: "General",
                operation: .create
            )
        ])
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create scheduled tasks", using: router)
        let persisted = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        let confirmed = await store.confirmProposal(persisted, in: conversationID, using: router)

        XCTAssertFalse(confirmed)
        XCTAssertEqual(router.batchInjectionCallCount, 0)
        XCTAssertTrue(router.banners.last?.contains("Second at 2026-08-03 09:30-10:30 conflicts") == true)
        XCTAssertEqual(store.selectedConversation?.messages.compactMap(\.proposal).last?.disposition, .pending)
    }

    func testScopedSchedulePromptUsesSolverAndSkipsProviderAndContextBuilder() async throws {
        let stableID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        let task = try makeTask(
            rawLine: "- [ ] Review launch [status: active] [estimate: 30m] <!-- id: \(stableID) -->",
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

        _ = await store.startConversation(
            initialPrompt: "can you schedule all the unscheduled activities in workspace",
            using: router
        )

        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertEqual(contextBuilderCallCount, 0)
        XCTAssertEqual(proposal.items.map(\.operation), [.scheduleExisting])
        XCTAssertEqual(proposal.items.map(\.sourceStableID), [stableID])
    }

    func testProjectScopedCountSchedulesOnlyRequestedWorkspaceTasks() async throws {
        let fileURL = URL(fileURLWithPath: "/tmp/Scoped.tasks.md")
        let workspaceTasks = try (0..<3).map { index in
            try makeTask(
                rawLine: "- [ ] Workspace \(index) [status: active] [priority: P\(index + 1)] <!-- id: 10000000-0000-0000-0000-00000000000\(index) -->",
                fileURL: fileURL,
                lineNumber: index,
                projectTitle: "Workspace"
            )
        }
        let otherTasks = try (0..<4).map { index in
            try makeTask(
                rawLine: "- [ ] Other \(index) [status: active] <!-- id: 20000000-0000-0000-0000-00000000000\(index) -->",
                fileURL: fileURL,
                lineNumber: index + 10,
                projectTitle: "Other"
            )
        }
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: workspaceTasks + otherTasks)
        var contextBuilderCallCount = 0
        var solverCallCount = 0
        var capturedProject: String?
        var capturedMaximum: Int?
        var capturedTaskProjects: [String] = []
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults()),
            weekPlanProposer: { tasks, dates, schedule, availability, project, maximum in
                solverCallCount += 1
                capturedProject = project
                capturedMaximum = maximum
                capturedTaskProjects = tasks.map(\.projectTitle)
                return SchedulingConstraintSolver.proposeWeekPlan(
                    stagingTasks: tasks,
                    targetDates: dates,
                    existingSchedule: schedule,
                    availability: availability,
                    projectTitle: project,
                    maximumTasks: maximum
                )
            },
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

        _ = await store.startConversation(
            initialPrompt: "Schedule the two unscheduled things in Workspace",
            using: router
        )

        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(solverCallCount, 1)
        XCTAssertEqual(capturedProject, "Workspace")
        XCTAssertEqual(capturedMaximum, 2)
        XCTAssertEqual(Set(capturedTaskProjects), ["Workspace"])
        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertEqual(contextBuilderCallCount, 0)
        XCTAssertEqual(proposal.items.count, 2)
        XCTAssertTrue(proposal.items.allSatisfy { $0.operation == .scheduleExisting })
        XCTAssertEqual(
            proposal.scopeMetadata,
            AITaskProposalScopeMetadata(
                scope: .project("Workspace"),
                requestedCount: 2,
                resolvedCount: 2
            )
        )
        XCTAssertEqual(store.selectedConversation?.messages.last?.text, "Scheduling 2 task(s) in Workspace.")
    }

    func testCountMismatchAndUnknownProjectSkipSolverProviderAndContext() async throws {
        let task = try makeTask(
            rawLine: "- [ ] Only task [status: active] <!-- id: 30000000-0000-0000-0000-000000000001 -->",
            fileURL: URL(fileURLWithPath: "/tmp/Workspace.tasks.md"),
            projectTitle: "Workspace"
        )
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        var solverCallCount = 0
        var contextBuilderCallCount = 0
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults()),
            weekPlanProposer: { _, _, _, _, _, _ in
                solverCallCount += 1
                return []
            },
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

        _ = await store.startConversation(
            initialPrompt: "Schedule 2 unscheduled tasks in Workspace",
            using: router
        )
        XCTAssertNil(store.selectedConversation?.messages.last?.proposal)
        XCTAssertTrue(store.selectedConversation?.messages.last?.text.contains("found only 1") == true)

        await store.sendMessage("Schedule all tasks in Missing Project", using: router)
        XCTAssertNil(store.selectedConversation?.messages.last?.proposal)
        XCTAssertTrue(store.selectedConversation?.messages.last?.text.contains("Missing Project") == true)
        XCTAssertEqual(solverCallCount, 0)
        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertEqual(contextBuilderCallCount, 0)
    }

    func testBatchCompleteAndReopenUseStableIDAtomicProposals() async throws {
        let fileURL = URL(fileURLWithPath: "/tmp/Workspace.tasks.md")
        let active = try makeTask(
            rawLine: "- [ ] Active [status: active] <!-- id: 40000000-0000-0000-0000-000000000001 -->",
            fileURL: fileURL,
            projectTitle: "Workspace"
        )
        let completed = try makeTask(
            rawLine: "- [x] Completed [status: completed] <!-- id: 40000000-0000-0000-0000-000000000002 -->",
            fileURL: fileURL,
            lineNumber: 1,
            projectTitle: "Workspace"
        )

        let completeRouter = RecordingAIWorkspaceRouter(tasks: [active, completed])
        let completeStore = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await completeStore.startConversation(initialPrompt: "Complete all tasks in Workspace", using: completeRouter)
        let completeProposal = try XCTUnwrap(completeStore.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(completeProposal.items.map(\.operation), [.completeExisting])
        XCTAssertEqual(completeProposal.items.map(\.sourceStableID), ["40000000-0000-0000-0000-000000000001"])
        let completeConversationID = try XCTUnwrap(completeStore.selectedConversation?.id)
        let didComplete = await completeStore.confirmProposal(
            completeProposal,
            in: completeConversationID,
            using: completeRouter
        )
        XCTAssertTrue(didComplete)
        XCTAssertEqual(completeRouter.calls.filter { $0 == "applyBatch" }.count, 1)
        XCTAssertEqual(completeRouter.appliedBatchRequests.count, 1)
        XCTAssertTrue(completeRouter.appliedBatchRequests[0].isCompletedCheckbox)

        let reopenRouter = RecordingAIWorkspaceRouter(tasks: [active, completed])
        let reopenStore = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await reopenStore.startConversation(initialPrompt: "Reopen all tasks in Workspace", using: reopenRouter)
        let reopenProposal = try XCTUnwrap(reopenStore.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(reopenProposal.items.map(\.operation), [.reopenExisting])
        XCTAssertEqual(reopenProposal.items.map(\.sourceStableID), ["40000000-0000-0000-0000-000000000002"])
        let reopenConversationID = try XCTUnwrap(reopenStore.selectedConversation?.id)
        let didReopen = await reopenStore.confirmProposal(
            reopenProposal,
            in: reopenConversationID,
            using: reopenRouter
        )
        XCTAssertTrue(didReopen)
        XCTAssertEqual(reopenRouter.calls.filter { $0 == "applyBatch" }.count, 1)
        XCTAssertFalse(reopenRouter.appliedBatchRequests[0].isCompletedCheckbox)
    }

    func testBatchCompletionConflictStaysPendingAndRecurringTaskIsExcluded() async throws {
        let fileURL = URL(fileURLWithPath: "/tmp/Workspace.tasks.md")
        let active = try makeTask(
            rawLine: "- [ ] Active [status: active] <!-- id: 50000000-0000-0000-0000-000000000001 -->",
            fileURL: fileURL,
            projectTitle: "Workspace"
        )
        let recurring = try makeTask(
            rawLine: "- [ ] Recurring [status: active] [repeat: weekly] <!-- id: 50000000-0000-0000-0000-000000000002 -->",
            fileURL: fileURL,
            lineNumber: 1,
            projectTitle: "Workspace"
        )
        let router = RecordingAIWorkspaceRouter(tasks: [active, recurring])
        router.batchResult = .conflict
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "Complete all tasks in Workspace", using: router)
        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)
        XCTAssertEqual(proposal.items.map(\.displayText), ["Active"])
        XCTAssertTrue(store.selectedConversation?.messages.last?.text.contains("left out 1 recurring") == true)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let didComplete = await store.confirmProposal(proposal, in: conversationID, using: router)
        XCTAssertFalse(didComplete)
        XCTAssertEqual(store.selectedConversation?.messages.compactMap(\.proposal).first?.disposition, .pending)
    }

    func testExactReopenUsesExplicitCompletionSetterLocally() async throws {
        let completed = try makeTask(
            rawLine: "- [x] Send collaborator update [status: completed] <!-- id: 60000000-0000-0000-0000-000000000001 -->",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let provider = RecordingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [completed])
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "reopen Send collaborator update", using: router)

        XCTAssertEqual(router.explicitCompletionStates.count, 1)
        XCTAssertEqual(router.explicitCompletionStates.first?.0, "Send collaborator update")
        XCTAssertEqual(router.explicitCompletionStates.first?.1, false)
        XCTAssertEqual(provider.generateResponseCallCount, 0)
        XCTAssertEqual(store.selectedConversation?.messages.last?.text, "Reopened Send collaborator update.")
    }

    func testCreateApprovalDeduplicatesNormalizedTitlesPerProject() async throws {
        let alphaURL = URL(fileURLWithPath: "/tmp/Alpha.tasks.md")
        let active = try makeTask(
            rawLine: "- [ ] Review   design [status: active]",
            fileURL: alphaURL,
            projectTitle: "Alpha"
        )
        let completed = try makeTask(
            rawLine: "- [x] Repeat report [status: completed]",
            fileURL: alphaURL,
            lineNumber: 2,
            projectTitle: "Alpha"
        )
        let proposal = AITaskProposal(items: [
            AITaskProposalItem(
                displayText: " review design ",
                proposedTaskLine: "- [ ] review design [status: active]",
                preferredProjectTitle: "alpha",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: "Review design",
                proposedTaskLine: "- [ ] Review design [status: active]",
                preferredProjectTitle: "Beta",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: "Repeat report",
                proposedTaskLine: "- [ ] Repeat report [status: active]",
                preferredProjectTitle: "Alpha",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: "New item",
                proposedTaskLine: "- [ ] New item [status: active]",
                preferredProjectTitle: "Alpha",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: " new   item ",
                proposedTaskLine: "- [ ] new item [status: active]",
                preferredProjectTitle: "alpha",
                operation: .create
            )
        ])
        let router = RecordingAIWorkspaceRouter(tasks: [active, completed])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        let didSucceed = await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertTrue(didSucceed)
        XCTAssertEqual(router.injectedLinesByProject["Alpha"]?.count, 2)
        XCTAssertEqual(router.injectedLinesByProject["Beta"]?.count, 1)
        XCTAssertEqual(router.banners.last, "Skipped 2 already-existing task(s)")
        XCTAssertEqual(store.selectedConversation?.messages.last?.text, "Added 3 task(s); skipped 2 already-existing task(s)")
    }

    func testAllDuplicateApprovalWritesNothingAndIsHandled() async throws {
        let task = try makeTask(
            rawLine: "- [ ] Existing [status: active]",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
        let proposal = AITaskProposal(items: [
            AITaskProposalItem(
                displayText: " existing ",
                proposedTaskLine: "- [ ] existing [status: active]",
                preferredProjectTitle: "General",
                operation: .create
            )
        ])
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        let didSucceed = await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertTrue(didSucceed)
        XCTAssertEqual(router.rebuildCallCount, 0)
        XCTAssertEqual(router.batchInjectionCallCount, 0)
        XCTAssertEqual(store.selectedConversation?.messages.last?.text, "Added 0 task(s); skipped 1 already-existing task(s)")
    }

    func testSchedulingApprovalWithMissingStableIDAbortsEntireSelection() async throws {
        let stableID = "22222222-2222-2222-2222-222222222222"
        let task = try makeTask(
            rawLine: "- [ ] Existing [status: active] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/General.tasks.md")
        )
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
        let router = RecordingAIWorkspaceRouter(tasks: [task])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertTrue(router.appliedBatchRequests.isEmpty)
        XCTAssertTrue(router.injectedLines.isEmpty)
        XCTAssertEqual(router.banners, ["Schedule changed — regenerate the week plan before approving"])
    }

    func testSchedulingIdentityValidatorReturnsSpecificReasons() throws {
        let missingID = AITaskProposalItem(
            displayText: "Missing ID",
            proposedTaskLine: "- [ ] Missing ID [status: scheduled]",
            preferredProjectTitle: "General",
            operation: .scheduleExisting
        )
        XCTAssertEqual(
            SchedulingProposalIdentityValidator.issue(for: [missingID], currentTasks: []),
            .missingStableID
        )

        let stableID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
        let identified = AITaskProposalItem(
            displayText: "Identified",
            proposedTaskLine: "- [ ] Identified [status: scheduled] <!-- id: \(stableID) -->",
            preferredProjectTitle: "General",
            operation: .scheduleExisting,
            sourceStableID: stableID
        )
        XCTAssertEqual(
            SchedulingProposalIdentityValidator.issue(for: [identified], currentTasks: []),
            .missingTask
        )

        let first = try makeTask(
            rawLine: "- [ ] First [status: active] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/One.tasks.md")
        )
        let second = try makeTask(
            rawLine: "- [ ] Second [status: active] <!-- id: \(stableID) -->",
            fileURL: URL(fileURLWithPath: "/tmp/Two.tasks.md")
        )
        XCTAssertEqual(
            SchedulingProposalIdentityValidator.issue(for: [identified], currentTasks: [first, second]),
            .ambiguousTask
        )
    }

    func testConfirmProposalResolvesProjectsThenRebuildsOnceAndInjectsOneBatch() async throws {
        let proposal = AITaskProposal(
            items: [
                AITaskProposalItem(
                    displayText: "Alpha one",
                    proposedTaskLine: "- [ ] Alpha one [status: active]",
                    preferredProjectTitle: "Alpha",
                    operation: .create
                ),
                AITaskProposalItem(
                    displayText: "Alpha two",
                    proposedTaskLine: "- [ ] Alpha two [status: active]",
                    preferredProjectTitle: "alpha",
                    operation: .create
                ),
                AITaskProposalItem(
                    displayText: "Beta one",
                    proposedTaskLine: "- [ ] Beta one [status: active]",
                    preferredProjectTitle: "Beta",
                    operation: .create
                )
            ]
        )
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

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
        let proposal = AITaskProposal(
            items: [
                AITaskProposalItem(
                    displayText: "Fallback",
                    proposedTaskLine: "- [ ] Fallback [status: active]",
                    preferredProjectTitle: "Broken",
                    operation: .create
                ),
                AITaskProposalItem(
                    displayText: "General",
                    proposedTaskLine: "- [ ] General [status: active]",
                    preferredProjectTitle: "general",
                    operation: .create
                )
            ]
        )
        let router = RecordingAIWorkspaceRouter(tasks: [])
        router.projectsThatFailResolution = ["Broken"]
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertEqual(router.injectedLinesByProject["General"]?.count, 2)
        XCTAssertEqual(
            router.banners,
            ["Some tasks were added to General because their project could not be created."]
        )
        XCTAssertEqual(Array(router.calls.suffix(2)), ["injectBatch", "banner"])
    }

    func testConfirmProposalSurfacesInjectionFailureAndDoesNotAppendSuccess() async throws {
        let proposal = AITaskProposal(
            displayText: "Will fail",
            proposedTaskLine: "- [ ] Will fail [status: active]",
            preferredProjectTitle: "General"
        )
        let router = RecordingAIWorkspaceRouter(tasks: [])
        router.shouldFailBatchInjection = true
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create tasks", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let messageCountBeforeConfirmation = try XCTUnwrap(store.selectedConversation).messages.count

        await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertEqual(router.banners, ["Unable to inject tasks"])
        XCTAssertEqual(store.selectedConversation?.messages.count, messageCountBeforeConfirmation)
    }

    func testApprovedAndDiscardedProposalDispositionPersists() async throws {
        let defaults = makeIsolatedDefaults()
        let approvedSeed = AITaskProposal(
            displayText: "Approved task",
            proposedTaskLine: "- [ ] Approved task [status: active]",
            preferredProjectTitle: "General"
        )
        let approvedStore = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(approvedSeed)),
            conversationStore: AIConversationStore(defaults: defaults)
        )
        let approvedRouter = RecordingAIWorkspaceRouter(tasks: [])
        _ = await approvedStore.startConversation(initialPrompt: "Create approved task", using: approvedRouter)
        let approvedConversationID = try XCTUnwrap(approvedStore.selectedConversation?.id)
        let approvedProposal = try XCTUnwrap(approvedStore.selectedConversation?.messages.last?.proposal)
        let didApprove = await approvedStore.confirmProposal(
            approvedProposal,
            in: approvedConversationID,
            using: approvedRouter
        )
        XCTAssertTrue(didApprove)

        let discardSeed = AITaskProposal(
            displayText: "Discarded task",
            proposedTaskLine: "- [ ] Discarded task [status: active]",
            preferredProjectTitle: "General"
        )
        let discardStore = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(discardSeed)),
            conversationStore: AIConversationStore(defaults: defaults)
        )
        let discardRouter = RecordingAIWorkspaceRouter(tasks: [])
        _ = await discardStore.startConversation(initialPrompt: "Create discarded task", using: discardRouter)
        let discardConversationID = try XCTUnwrap(discardStore.selectedConversation?.id)
        let discardedProposal = try XCTUnwrap(discardStore.selectedConversation?.messages.last?.proposal)
        discardStore.discardProposal(id: discardedProposal.id, in: discardConversationID)

        let reloaded = AIWorkspaceStore(
            provider: RecordingAIProvider(),
            conversationStore: AIConversationStore(defaults: defaults)
        )
        let dispositions = reloaded.conversations.flatMap(\.messages).compactMap(\.proposal).map(\.disposition)
        XCTAssertTrue(dispositions.contains(.approved))
        XCTAssertTrue(dispositions.contains(.discarded))
    }

    func testFailedApprovalLeavesPersistedProposalPending() async throws {
        let proposalSeed = AITaskProposal(
            displayText: "Will fail",
            proposedTaskLine: "- [ ] Will fail [status: active]",
            preferredProjectTitle: "General"
        )
        let router = RecordingAIWorkspaceRouter(tasks: [])
        router.shouldFailBatchInjection = true
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposalSeed)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create failing task", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)

        let didApprove = await store.confirmProposal(proposal, in: conversationID, using: router)
        XCTAssertFalse(didApprove)
        XCTAssertEqual(store.selectedConversation?.messages.last?.proposal?.disposition, .pending)
    }

    func testSuccessfulApprovalPersistsSelectionAndCannotBeApprovedTwice() async throws {
        let proposal = AITaskProposal(items: [
            AITaskProposalItem(
                displayText: "Selected",
                proposedTaskLine: "- [ ] Selected [status: active]",
                preferredProjectTitle: "General",
                operation: .create
            ),
            AITaskProposalItem(
                displayText: "Disabled",
                proposedTaskLine: "- [ ] Disabled [status: active]",
                preferredProjectTitle: "General",
                isSelected: false,
                operation: .create
            )
        ])
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(response: .proposal(proposal)),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )
        _ = await store.startConversation(initialPrompt: "Create selected task", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)

        let firstApproval = await store.confirmProposal(proposal, in: conversationID, using: router)
        let secondApproval = await store.confirmProposal(proposal, in: conversationID, using: router)

        XCTAssertTrue(firstApproval)
        XCTAssertFalse(secondApproval)
        XCTAssertEqual(router.batchInjectionCallCount, 1)
        let persisted = try XCTUnwrap(
            store.selectedConversation?.messages.compactMap(\.proposal).first
        )
        XCTAssertEqual(persisted.disposition, .approved)
        XCTAssertEqual(persisted.items.map(\.isSelected), [true, false])
    }

    func testRetryPersistsTypedFailureAndDoesNotDuplicateUserMessage() async throws {
        let defaults = makeIsolatedDefaults()
        let provider = FlakyAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: defaults)
        )

        _ = await store.startConversation(initialPrompt: "Create retry task", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let failedMessage = try XCTUnwrap(store.selectedConversation?.messages.last)
        XCTAssertEqual(failedMessage.failure?.kind, .connectivity)
        XCTAssertTrue(failedMessage.failure?.allowsRetry == true)

        let reloaded = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: defaults)
        )
        XCTAssertEqual(
            reloaded.conversations.first(where: { $0.id == conversationID })?.messages.last?.failure?.kind,
            .connectivity
        )

        await reloaded.retryFailedMessage(id: failedMessage.id, in: conversationID, using: router)

        let messages = try XCTUnwrap(reloaded.conversations.first(where: { $0.id == conversationID })?.messages)
        XCTAssertEqual(messages.filter { $0.sender == .user }.count, 1)
        XCTAssertFalse(messages.contains { $0.failure != nil })
        XCTAssertNotNil(messages.last?.proposal)
    }

    func testProviderFailuresMapToPersistedActionableCategories() async throws {
        let cases: [(any Error, AIRequestFailureKind, Bool)] = [
            (HybridAIProvider.ProviderError.unacceptableStatusCode(401), .authentication, false),
            (HybridAIProvider.ProviderError.unacceptableStatusCode(403), .authentication, false),
            (HybridAIProvider.ProviderError.unacceptableStatusCode(429), .rateLimited, true),
            (HybridAIProvider.ProviderError.unacceptableStatusCode(503), .providerRejected, true),
            (HybridAIProvider.ProviderError.invalidToolResponse, .malformedResponse, true),
            (TokenBudgetTracker.BudgetError.overDailyLimit(used: 10, limit: 10), .budgetExceeded, false),
            (AITierRouter.RouterError.unavailable, .unavailableModel, false)
        ]

        for (error, expectedKind, expectedRetry) in cases {
            let store = AIWorkspaceStore(
                provider: ThrowingAIProvider(error: error),
                conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
            )
            _ = await store.startConversation(
                initialPrompt: "Explain the current plan",
                using: RecordingAIWorkspaceRouter(tasks: [])
            )

            let failure = try XCTUnwrap(store.selectedConversation?.messages.last?.failure)
            XCTAssertEqual(failure.kind, expectedKind)
            XCTAssertEqual(failure.allowsRetry, expectedRetry)
            XCTAssertEqual(failure.originalPrompt, "Explain the current plan")
        }
    }

    func testStructuredCommentaryFallbackIsVisibleRetryableAndDoesNotMutateWorkspace() async throws {
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: RecordingAIProvider(
                response: .commentaryFallback(
                    text: "I can help outline that task.",
                    originalIntent: .taskExtraction
                )
            ),
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "Add file taxes", using: router)

        let message = try XCTUnwrap(store.selectedConversation?.messages.last)
        XCTAssertTrue(message.text.contains("I couldn’t turn this into a task proposal"))
        XCTAssertTrue(message.text.contains("I can help outline that task."))
        XCTAssertEqual(message.failure?.kind, .malformedResponse)
        XCTAssertTrue(message.failure?.allowsRetry == true)
        XCTAssertNil(message.proposal)
        XCTAssertEqual(router.batchInjectionCallCount, 0)
        XCTAssertTrue(router.appendedAIContexts.isEmpty)
    }

    func testRegenerateProposalDismissesOldProposalWithoutDuplicatingUserTurn() async throws {
        let seed = AITaskProposal(
            displayText: "Draft launch brief",
            proposedTaskLine: "- [ ] Draft launch brief [status: active]",
            preferredProjectTitle: "General"
        )
        let provider = RecordingAIProvider(response: .proposal(seed))
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "Create a launch brief", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let firstProposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)

        let regenerated = await store.regenerateProposal(
            id: firstProposal.id,
            in: conversationID,
            using: router
        )

        let messages = try XCTUnwrap(store.selectedConversation?.messages)
        let proposals = messages.compactMap(\.proposal)
        XCTAssertTrue(regenerated)
        XCTAssertEqual(provider.generateResponseCallCount, 2)
        XCTAssertEqual(messages.filter { $0.sender == .user }.count, 1)
        XCTAssertEqual(proposals.map(\.disposition), [.discarded, .pending])
        XCTAssertNotEqual(proposals[0].id, proposals[1].id)
        XCTAssertEqual(provider.lastMessages.filter { $0.sender == .user }.count, 1)
    }

    func testRegenerateProposalKeepsFailureVisibleAndOldProposalDismissed() async throws {
        let provider = ProposalThenFailingAIProvider()
        let router = RecordingAIWorkspaceRouter(tasks: [])
        let store = AIWorkspaceStore(
            provider: provider,
            conversationStore: AIConversationStore(defaults: makeIsolatedDefaults())
        )

        _ = await store.startConversation(initialPrompt: "Create a launch brief", using: router)
        let conversationID = try XCTUnwrap(store.selectedConversation?.id)
        let proposal = try XCTUnwrap(store.selectedConversation?.messages.last?.proposal)

        let regenerated = await store.regenerateProposal(
            id: proposal.id,
            in: conversationID,
            using: router
        )

        let messages = try XCTUnwrap(store.selectedConversation?.messages)
        XCTAssertFalse(regenerated)
        XCTAssertEqual(messages.filter { $0.sender == .user }.count, 1)
        XCTAssertEqual(messages.compactMap(\.proposal).first?.disposition, .discarded)
        XCTAssertEqual(messages.last?.failure?.kind, .connectivity)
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
    private let response: AIProviderResponse

    init(response: AIProviderResponse = .commentary("provider response")) {
        self.response = response
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        generateResponseCallCount += 1
        lastMessages = messages
        lastContext = context
        return response
    }
}

private final class FlakyAIProvider: AIProviding {
    private var callCount = 0

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        callCount += 1
        if callCount == 1 {
            throw URLError(.notConnectedToInternet)
        }
        return .proposal(
            AITaskProposal(
                displayText: "Retry task",
                proposedTaskLine: "- [ ] Retry task [status: active]",
                preferredProjectTitle: "General"
            )
        )
    }
}

private final class ThrowingAIProvider: AIProviding {
    private let error: any Error

    init(error: any Error) {
        self.error = error
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        throw error
    }
}

private final class ProposalThenFailingAIProvider: AIProviding {
    private var callCount = 0

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        callCount += 1
        if callCount > 1 { throw URLError(.notConnectedToInternet) }
        return .proposal(
            AITaskProposal(
                displayText: "Draft launch brief",
                proposedTaskLine: "- [ ] Draft launch brief [status: active]",
                preferredProjectTitle: "General"
            )
        )
    }
}

@MainActor
private final class RecordingAIWorkspaceRouter: AIWorkspaceRouting {
    let aiRoutableTasks: [TaskItem]
    let stagingBacklogTasks: [TaskItem]
    private(set) var completedTaskTitles: [String] = []
    private(set) var explicitCompletionStates: [(String, Bool)] = []
    private(set) var appendedAIContexts: [String] = []
    private(set) var injectedPrompts: [String] = []
    private(set) var injectedLines: [String] = []
    private(set) var injectedLinesByProject: [String: [String]] = [:]
    private(set) var resolvedProjectNames: [String] = []
    private(set) var renamedProjects: [(String, String)] = []
    private(set) var deletedProjects: [(String, String)] = []
    private(set) var rebuildCallCount = 0
    private(set) var batchInjectionCallCount = 0
    private(set) var banners: [String] = []
    private(set) var calls: [String] = []
    private(set) var appliedBatchRequests: [BatchTaskMutationRequest] = []
    var batchResult: ConflictSafeWriteResult = .success
    var schedulingAvailability: AvailabilityModel = .default
    var externalBusyBlocks: [String: [ScheduleBlock]] = [:]
    private(set) var requestedExternalCalendarDates: [[String]] = []
    var projectsThatFailResolution: Set<String> = []
    var shouldFailBatchInjection = false

    var projectTitles: [String] {
        Array(Set(aiRoutableTasks.map(\.projectTitle))).sorted()
    }

    var scheduledBlocksByDate: [String: [ScheduleBlock]] = [:]

    func defaultStagingVisibleDates() -> [String] {
        ["2026-08-01", "2026-08-02", "2026-08-03"]
    }

    func externalCalendarBlocks(for dates: [String]) async -> [String: [ScheduleBlock]] {
        requestedExternalCalendarDates.append(dates)
        return externalBusyBlocks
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
        return batchResult
    }

    func ensureProjectExists(named name: String) async throws -> String {
        calls.append("ensure:\(name)")
        resolvedProjectNames.append(name)
        if projectsThatFailResolution.contains(name) {
            throw CocoaError(.fileWriteNoPermission)
        }
        return projectTitles.first {
            $0.caseInsensitiveCompare(name) == .orderedSame
        } ?? name
    }

    func renameProject(from sourceName: String, to destinationName: String) async throws -> Bool {
        calls.append("rename:\(sourceName):\(destinationName)")
        renamedProjects.append((sourceName, destinationName))
        return true
    }

    func deleteProject(named sourceName: String, reassigningTasksTo destinationName: String) async throws -> Bool {
        calls.append("delete:\(sourceName):\(destinationName)")
        deletedProjects.append((sourceName, destinationName))
        return true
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

    func setTaskCompletion(_ task: TaskItem, isCompleted: Bool) {
        explicitCompletionStates.append((task.displayDescription, isCompleted))
        if isCompleted {
            completedTaskTitles.append(task.displayDescription)
        }
    }
}
