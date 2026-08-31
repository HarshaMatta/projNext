import Combine
import Foundation
import SwiftUI

@MainActor
final class AIWorkspaceStore: ObservableObject {
    typealias WeekPlanProposer = (
        _ tasks: [TaskItem],
        _ targetDates: [String],
        _ existingSchedule: [String: [ScheduleBlock]],
        _ availability: AvailabilityModel,
        _ projectTitle: String?,
        _ maximumTasks: Int?
    ) -> [BatchTaskMutationRequest]

    @Published private(set) var conversations: [Conversation]
    @Published var selectedConversationID: UUID?
    @Published private(set) var respondingConversationID: UUID?
    @Published private(set) var executionMode: AITierRouter.ExecutionMode

    private let provider: AIProviding
    private let executionModeResolver: () -> AITierRouter.ExecutionMode
    private let enforcesExecutionModeAvailability: Bool
    private let conversationStore: AIConversationStore
    private let intentRouter: IntentRouter
    private let projectMutationRouter: ProjectMutationIntentRouter
    private let scopeResolver: BatchTaskScopeResolver
    private let weekPlanProposer: WeekPlanProposer
    private let contextBuilder: (
        _ projectTitle: String,
        _ rawLines: [String],
        _ referencedDates: Set<String>,
        _ referencedKeywords: Set<String>
    ) -> MarkdownTaskParser.CompactedContext

    var selectedConversation: Conversation? {
        guard let selectedConversationID else { return nil }
        return conversations.first { $0.id == selectedConversationID }
    }

    var isAIAvailable: Bool {
        !enforcesExecutionModeAvailability || executionMode != .unavailable
    }

    var pendingProposalCount: Int {
        conversations.reduce(into: 0) { count, conversation in
            count += conversation.messages.reduce(into: 0) { messageCount, message in
                if message.proposal?.disposition == .pending {
                    messageCount += 1
                }
            }
        }
    }

    init(
        provider: AIProviding? = nil,
        conversationStore: AIConversationStore? = nil,
        intentRouter: IntentRouter = IntentRouter(),
        projectMutationRouter: ProjectMutationIntentRouter = ProjectMutationIntentRouter(),
        scopeResolver: BatchTaskScopeResolver = BatchTaskScopeResolver(),
        executionModeResolver: @escaping () -> AITierRouter.ExecutionMode = AITierRouter.executionMode,
        weekPlanProposer: WeekPlanProposer? = nil,
        contextBuilder: ((
            _ projectTitle: String,
            _ rawLines: [String],
            _ referencedDates: Set<String>,
            _ referencedKeywords: Set<String>
        ) -> MarkdownTaskParser.CompactedContext)? = nil
    ) {
        self.provider = provider ?? ModelProviderRouter(boundaryResolver: {
            switch executionModeResolver() {
            case .appleIntelligence: return .localOnly
            case .appleModels: return .appleModels
            case .cloud(let selected): return .byok(selected)
            case .unavailable: return nil
            }
        })
        self.executionModeResolver = executionModeResolver
        self.enforcesExecutionModeAvailability = provider == nil
        self.conversationStore = conversationStore ?? AIConversationStore()
        self.intentRouter = intentRouter
        self.projectMutationRouter = projectMutationRouter
        self.scopeResolver = scopeResolver
        self.weekPlanProposer = weekPlanProposer ?? { tasks, targetDates, existingSchedule, availability, projectTitle, maximumTasks in
            SchedulingConstraintSolver.proposeWeekPlan(
                stagingTasks: tasks,
                targetDates: targetDates,
                existingSchedule: existingSchedule,
                availability: availability,
                projectTitle: projectTitle,
                maximumTasks: maximumTasks
            )
        }
        self.contextBuilder = contextBuilder ?? { projectTitle, rawLines, referencedDates, referencedKeywords in
            MarkdownTaskParser().compactedContext(
                for: projectTitle,
                rawLines: rawLines,
                referencedDates: referencedDates,
                referencedKeywords: referencedKeywords
            )
        }
        self.conversations = self.conversationStore.loadConversations()
        self.selectedConversationID = nil
        self.executionMode = executionModeResolver()
    }

    func createNewConversation(initialPrompt: String) -> UUID {
        let prompt = initialPrompt.normalizedWhitespace()
        let initialMessage = ChatMessage(sender: .user, text: prompt)
        let conversation = Conversation(
            title: synthesizedTitle(from: prompt),
            messages: [initialMessage],
            updatedAt: initialMessage.timestamp
        )

        conversations.insert(conversation, at: 0)
        selectedConversationID = conversation.id
        persistConversations()
        return conversation.id
    }

    /// Creates a draft conversation for the compact chat flow. It remains hidden from
    /// the chat list until a user message gives it a title and preview.
    func createEmptyConversation() -> UUID {
        let conversation = Conversation(title: "New Chat", messages: [], updatedAt: .now)
        conversations.insert(conversation, at: 0)
        selectedConversationID = conversation.id
        persistConversations()
        return conversation.id
    }

    func discardConversationIfEmpty(id: UUID) {
        guard let conversation = conversations.first(where: { $0.id == id }), conversation.messages.isEmpty else { return }
        conversations.removeAll { $0.id == id }
        if selectedConversationID == id {
            selectedConversationID = nil
        }
        persistConversations()
    }

    func deleteConversation(id: UUID) {
        conversations.removeAll { $0.id == id }

        if selectedConversationID == id {
            selectedConversationID = conversations.first?.id
        }

        persistConversations()
    }

    func selectConversation(id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        selectedConversationID = id
    }

    func prepareForNewConversation() {
        selectedConversationID = nil
    }

    func cancelResponse() {
        respondingConversationID = nil
    }

    func startConversation(initialPrompt: String, using workspaceRouter: any AIWorkspaceRouting) async -> UUID? {
        let prompt = initialPrompt.normalizedWhitespace()
        guard !prompt.isEmpty else { return nil }
        if !canSubmitAIRequest(), !canHandleLocally(prompt, using: workspaceRouter) {
            return nil
        }

        let conversationID = createNewConversation(initialPrompt: prompt)
        await requestResponse(for: prompt, in: conversationID, using: workspaceRouter)
        return conversationID
    }

    func sendMessage(_ prompt: String, using workspaceRouter: any AIWorkspaceRouting) async {
        let normalizedPrompt = prompt.normalizedWhitespace()
        guard !normalizedPrompt.isEmpty else { return }

        guard let selectedConversationID else {
            _ = await startConversation(initialPrompt: normalizedPrompt, using: workspaceRouter)
            return
        }

        await sendMessage(normalizedPrompt, in: selectedConversationID, using: workspaceRouter)
    }

    func sendMessage(_ prompt: String, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        let normalizedPrompt = prompt.normalizedWhitespace()
        guard !normalizedPrompt.isEmpty else { return }

        appendMessage(ChatMessage(sender: .user, text: normalizedPrompt), to: conversationID)
        await requestResponse(for: normalizedPrompt, in: conversationID, using: workspaceRouter)
    }

    @discardableResult
    func confirmProposal(
        _ proposal: AITaskProposal,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) async -> Bool {
        let selectedItems = proposal.items.filter(\.isSelected)
        guard !selectedItems.isEmpty,
              proposal.disposition == .pending,
              let persistedProposal = self.proposal(id: proposal.id, in: conversationID),
              persistedProposal.disposition == .pending else { return false }

        let approvalIssues = AIProposalValidator.validate(
            items: selectedItems,
            knownProjects: workspaceRouter.projectTitles,
            currentTasks: workspaceRouter.aiRoutableTasks
        )
        if let blocking = approvalIssues.first(where: { $0.severity == .blocking }) {
            if selectedItems.allSatisfy({ $0.operation == .scheduleExisting }),
               (blocking.code == "stale_task_identity" || blocking.code == "missing_task_identity") {
                workspaceRouter.emitBanner("Schedule changed — regenerate the week plan before approving")
            } else {
                workspaceRouter.emitBanner(blocking.message)
            }
            return false
        }

        let operations = Set(selectedItems.map(\.operation))
        guard operations.count == 1, let operation = operations.first else {
            workspaceRouter.emitBanner("Different proposal operations must be approved separately")
            return false
        }

        if operation.isProjectMutation {
            guard selectedItems.count == 1, let item = selectedItems.first else { return false }
            do {
                let succeeded: Bool
                let systemText: String
                switch operation {
                case .createProject:
                    guard let destination = item.destinationProjectTitle else { return false }
                    let created = try await workspaceRouter.ensureProjectExists(named: destination)
                    succeeded = true
                    systemText = "Created project \(created)"
                case .renameProject:
                    guard let source = item.sourceProjectTitle,
                          let destination = item.destinationProjectTitle else { return false }
                    succeeded = try await workspaceRouter.renameProject(from: source, to: destination)
                    systemText = "Renamed \(source) to \(destination)"
                case .deleteProject:
                    guard let source = item.sourceProjectTitle,
                          let destination = item.destinationProjectTitle else { return false }
                    succeeded = try await workspaceRouter.deleteProject(named: source, reassigningTasksTo: destination)
                    systemText = "Deleted \(source); moved its tasks to \(destination)"
                default:
                    return false
                }
                guard succeeded else { return false }
                updateProposal(proposal, disposition: .approved, in: conversationID)
                appendMessage(ChatMessage(sender: .system, text: systemText), to: conversationID)
                await auditProposalTransition(proposal, event: .proposalApproved)
                return true
            } catch {
                workspaceRouter.emitBanner(error.localizedDescription)
                return false
            }
        }

        if operation != .create {
            let requests: [BatchTaskMutationRequest]?
            switch operation {
            case .scheduleExisting:
                requests = schedulingRequests(for: selectedItems, currentTasks: workspaceRouter.aiRoutableTasks)
            case .completeExisting:
                requests = completionRequests(
                    for: selectedItems,
                    currentTasks: workspaceRouter.aiRoutableTasks,
                    isCompleted: true
                )
            case .reopenExisting:
                requests = completionRequests(
                    for: selectedItems,
                    currentTasks: workspaceRouter.aiRoutableTasks,
                    isCompleted: false
                )
            case .create:
                requests = nil
            case .createProject, .renameProject, .deleteProject:
                requests = nil
            }
            guard let requests else {
                let message = operation == .scheduleExisting
                    ? "Schedule changed — regenerate the week plan before approving"
                    : "Tasks changed — regenerate the proposal before approving"
                workspaceRouter.emitBanner(message)
                return false
            }

            do {
                if operation == .scheduleExisting {
                    switch try await workspaceRouter.applySchedulingBatchAndWait(requests) {
                    case .success:
                        break
                    case .writeConflict:
                        workspaceRouter.emitBanner("Schedule changed outside Next — nothing was written")
                        return false
                    case let .schedulingConflict(message):
                        workspaceRouter.emitBanner(message)
                        return false
                    }
                } else if try await workspaceRouter.applyBatchAndWait(requests) != .success {
                    let message = operation == .scheduleExisting
                        ? "Schedule changed outside Next — nothing was written"
                        : "Tasks changed outside Next — nothing was written"
                    workspaceRouter.emitBanner(message)
                    return false
                }
            } catch {
                let message = operation == .scheduleExisting
                    ? "Unable to apply schedule — nothing was written"
                    : "Unable to apply task changes — nothing was written"
                workspaceRouter.emitBanner(message)
                return false
            }

            updateProposal(proposal, disposition: .approved, in: conversationID)
            let action = switch operation {
            case .scheduleExisting: "Scheduled"
            case .completeExisting: "Completed"
            case .reopenExisting: "Reopened"
            case .create: "Updated"
            case .createProject, .renameProject, .deleteProject: "Updated"
            }
            appendMessage(
                ChatMessage(sender: .system, text: "\(action) \(selectedItems.count) existing task(s)"),
                to: conversationID
            )
            await auditProposalTransition(proposal, event: .proposalApproved)
            return true
        }

        switch createSchedulingPlacements(for: selectedItems) {
        case let .failure(message):
            workspaceRouter.emitBanner(message)
            return false
        case let .success(placements):
            if let issue = await schedulingConflict(for: placements, using: workspaceRouter) {
                workspaceRouter.emitBanner(issue.message)
                return false
            }
        }

        var groupedLines: [String: [String]] = [:]
        var resolvedProjectsByLowercaseName: [String: String] = [:]
        var usedGeneralFallback = false
        var duplicateCount = 0
        var knownTaskKeys = Set(
            workspaceRouter.aiRoutableTasks.compactMap { task -> String? in
                guard !task.isCompletedCheckbox, task.effectiveStatus != .completed else { return nil }
                return taskDeduplicationKey(project: task.projectTitle, title: task.displayDescription)
            }
        )

        for item in selectedItems {
            let requestedProject = item.preferredProjectTitle?.normalizedWhitespace()
            let targetProject: String
            if let requestedProject,
               !requestedProject.isEmpty,
               requestedProject.caseInsensitiveCompare("General") != .orderedSame {
                let projectKey = requestedProject.lowercased()
                if let resolvedProject = resolvedProjectsByLowercaseName[projectKey] {
                    targetProject = resolvedProject
                } else {
                    do {
                        let resolvedProject = try await workspaceRouter.ensureProjectExists(named: requestedProject)
                        resolvedProjectsByLowercaseName[projectKey] = resolvedProject
                        targetProject = resolvedProject
                    } catch {
                        targetProject = "General"
                        usedGeneralFallback = true
                    }
                }
            } else {
                targetProject = "General"
            }
            let key = taskDeduplicationKey(project: targetProject, title: item.displayText)
            guard knownTaskKeys.insert(key).inserted else {
                duplicateCount += 1
                continue
            }
            groupedLines[targetProject, default: []].append(item.proposedTaskLine)
        }

        let addedCount = groupedLines.values.reduce(0) { $0 + $1.count }
        if addedCount > 0 {
            workspaceRouter.rebuildDerivedState()
            do {
                try await workspaceRouter.injectApprovedTasks(groupedLines)
            } catch {
                workspaceRouter.emitBanner("Unable to inject tasks")
                return false
            }
        }

        if usedGeneralFallback {
            workspaceRouter.emitBanner("Some tasks were added to General because their project could not be created.")
        }
        if duplicateCount > 0 {
            workspaceRouter.emitBanner("Skipped \(duplicateCount) already-existing task(s)")
        }

        updateProposal(proposal, disposition: .approved, in: conversationID)
        let completionText = duplicateCount > 0
            ? "Added \(addedCount) task(s); skipped \(duplicateCount) already-existing task(s)"
            : "Confirm & Inject completed for: \(addedCount) task(s)"
        appendMessage(
            ChatMessage(
                sender: .system,
                text: completionText
            ),
            to: conversationID
        )
        await auditProposalTransition(proposal, event: .proposalApproved)
        return true
    }

    func discardProposal(id proposalID: UUID, in conversationID: UUID) {
        guard let proposal = proposal(id: proposalID, in: conversationID),
              proposal.disposition == .pending else { return }
        updateProposal(proposal, disposition: .discarded, in: conversationID)
        Task { await auditProposalTransition(proposal, event: .proposalDiscarded) }
    }

    /// Replays the user request that produced a proposal without duplicating the
    /// user turn. The old proposal remains in the transcript as dismissed.
    @discardableResult
    func regenerateProposal(
        id proposalID: UUID,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) async -> Bool {
        guard respondingConversationID == nil,
              let conversation = conversations.first(where: { $0.id == conversationID }),
              let proposalMessageIndex = conversation.messages.firstIndex(where: { $0.proposal?.id == proposalID }),
              let proposal = conversation.messages[proposalMessageIndex].proposal,
              proposal.disposition == .pending,
              let userMessage = conversation.messages[..<proposalMessageIndex].last(where: { $0.sender == .user })
        else { return false }

        let existingMessageIDs = Set(conversation.messages.map(\.id))
        updateProposal(proposal, disposition: .discarded, in: conversationID)
        await auditProposalTransition(proposal, event: .proposalDiscarded)
        await requestResponse(for: userMessage.text, in: conversationID, using: workspaceRouter)

        guard let updatedConversation = conversations.first(where: { $0.id == conversationID }) else { return false }
        return updatedConversation.messages.contains { message in
            !existingMessageIDs.contains(message.id) && message.proposal?.disposition == .pending
        }
    }

    func retryFailedMessage(
        id messageID: UUID,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) async {
        guard canSubmitAIRequest(),
              let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }),
              let failure = conversations[conversationIndex].messages[messageIndex].failure,
              failure.allowsRetry else { return }

        conversations[conversationIndex].messages.remove(at: messageIndex)
        persistConversations()
        await requestResponse(for: failure.originalPrompt, in: conversationID, using: workspaceRouter)
    }

    func isResponding(in conversationID: UUID) -> Bool {
        respondingConversationID == conversationID
    }

    func refreshExecutionMode() {
        executionMode = executionModeResolver()
    }

    private func canSubmitAIRequest() -> Bool {
        refreshExecutionMode()
        return isAIAvailable
    }

    private func canHandleLocally(
        _ prompt: String,
        using workspaceRouter: any AIWorkspaceRouting
    ) -> Bool {
        if intentRouter.resolve(
            prompt,
            knownTaskTitles: workspaceRouter.aiRoutableTasks.map(\.displayDescription)
        ) != .none {
            return true
        }
        switch projectMutationRouter.resolve(prompt, projectTitles: workspaceRouter.projectTitles) {
        case .clarification, .command:
            return true
        case .none:
            break
        }
        switch intentRouter.responseIntent(for: prompt) {
        case .batchSchedule, .batchComplete, .batchReopen, .queryVault:
            return true
        case .taskExtraction, .conversation:
            return false
        }
    }

    private func auditProposalTransition(
        _ proposal: AITaskProposal,
        event: AIAuditRecord.Event
    ) async {
        await AIAuditLedger.shared.append(AIAuditRecord(
            timestamp: .now,
            event: event,
            requestID: nil,
            requestHash: proposal.provenance?.requestHash,
            responseHash: nil,
            providerID: proposal.provenance?.providerID,
            modelName: proposal.provenance?.modelName,
            validationState: proposal.validationState,
            usage: nil,
            errorCategory: nil
        ))
    }

    private func handleVaultQuery(
        _ prompt: String,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) {
        let lower = prompt.lowercased()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let todayString = Self.isoDate(today)
        let allTasks = workspaceRouter.aiRoutableTasks
        let limit = 50

        var heading: String
        var matches: [TaskItem]
        if lower.contains("what did i accomplish") {
            heading = "Completed yesterday"
            matches = allTasks.filter {
                guard $0.isCompleted, let completedAt = $0.completedAt else { return false }
                return completedAt >= yesterday && completedAt < today
            }
        } else if lower.contains("standup") {
            let completed = allTasks.filter {
                guard $0.isCompleted, let completedAt = $0.completedAt else { return false }
                return completedAt >= yesterday && completedAt < today
            }
            let due = allTasks.filter {
                !$0.isCompleted && (($0.deadline ?? $0.scheduledDate).map { $0 <= todayString } ?? false)
            }
            let text = Self.vaultQueryText(
                heading: "Standup — completed yesterday",
                tasks: completed,
                limit: limit
            ) + "\n\n" + Self.vaultQueryText(
                heading: "Due or overdue today",
                tasks: due,
                limit: limit
            )
            appendMessage(ChatMessage(sender: .assistant, text: text), to: conversationID)
            return
        } else if lower.contains("overdue") {
            heading = "Overdue tasks"
            matches = allTasks.filter {
                !$0.isCompleted && (($0.deadline ?? $0.scheduledDate).map { $0 < todayString } ?? false)
            }
        } else if lower.contains("today") {
            heading = "Tasks for today"
            matches = workspaceRouter.queryTasks(TaskQuery(
                dateRange: DateInterval(start: today, end: tomorrow),
                limit: nil
            ))
        } else {
            heading = "Active tasks"
            matches = allTasks.filter { !$0.isCompleted && $0.effectiveStatus != .completed }
        }
        appendMessage(
            ChatMessage(sender: .assistant, text: Self.vaultQueryText(heading: heading, tasks: matches, limit: limit)),
            to: conversationID
        )
    }

    private static func vaultQueryText(heading: String, tasks: [TaskItem], limit: Int) -> String {
        guard !tasks.isEmpty else { return "\(heading): none." }
        let visible = tasks.prefix(limit)
        var lines = ["\(heading) (\(tasks.count)):"]
        lines.append(contentsOf: visible.map { task in
            let date = task.deadline ?? task.scheduledDate
            let suffix = date.map { " — \($0)" } ?? ""
            return "• \(task.displayDescription) [\(task.projectTitle)]\(suffix)"
        })
        if tasks.count > limit {
            lines.append("… \(tasks.count - limit) more result(s) omitted.")
        }
        return lines.joined(separator: "\n")
    }

    private static func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func requestResponse(for prompt: String, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        refreshExecutionMode()
        respondingConversationID = conversationID

        switch intentRouter.resolve(prompt, knownTaskTitles: workspaceRouter.aiRoutableTasks.map(\.displayDescription)) {
        case let .setCompletion(taskTitle, isCompleted):
            if let task = workspaceRouter.aiRoutableTasks.first(where: {
                $0.displayDescription.normalizedWhitespace().caseInsensitiveCompare(taskTitle) == .orderedSame
            }) {
                workspaceRouter.setTaskCompletion(task, isCompleted: isCompleted)
                let message = isCompleted ? "Marked \(taskTitle) complete." : "Reopened \(taskTitle)."
                appendMessage(ChatMessage(sender: .assistant, text: message), to: conversationID)
            }

            if respondingConversationID == conversationID {
                respondingConversationID = nil
            }
            return
        case .none:
            break
        }

        switch projectMutationRouter.resolve(prompt, projectTitles: workspaceRouter.projectTitles) {
        case let .clarification(message):
            appendMessage(ChatMessage(sender: .assistant, text: message), to: conversationID)
            finishResponding(in: conversationID)
            return
        case let .command(command):
            let item: AITaskProposalItem
            switch command {
            case let .create(name):
                item = AITaskProposalItem(
                    displayText: "Create project \(name)",
                    proposedTaskLine: "",
                    preferredProjectTitle: nil,
                    operation: .createProject,
                    destinationProjectTitle: name
                )
            case let .rename(source, destination):
                item = AITaskProposalItem(
                    displayText: "Rename \(source) to \(destination)",
                    proposedTaskLine: "",
                    preferredProjectTitle: nil,
                    operation: .renameProject,
                    sourceProjectTitle: source,
                    destinationProjectTitle: destination
                )
            case let .delete(source, destination):
                item = AITaskProposalItem(
                    displayText: "Delete \(source) and move its tasks to \(destination)",
                    proposedTaskLine: "",
                    preferredProjectTitle: nil,
                    operation: .deleteProject,
                    sourceProjectTitle: source,
                    destinationProjectTitle: destination
                )
            }
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "Project change ready for approval.",
                    proposal: AITaskProposal(items: [item])
                ),
                to: conversationID
            )
            finishResponding(in: conversationID)
            return
        case .none:
            break
        }

        let responseIntent = intentRouter.responseIntent(for: prompt)
        if responseIntent == .batchSchedule {
            await handleBatchSchedule(prompt, in: conversationID, using: workspaceRouter)
            finishResponding(in: conversationID)
            return
        }
        if responseIntent == .batchComplete || responseIntent == .batchReopen {
            handleBatchCompletion(
                prompt,
                isCompleted: responseIntent == .batchComplete,
                in: conversationID,
                using: workspaceRouter
            )
            finishResponding(in: conversationID)
            return
        }
        if responseIntent == .queryVault {
            handleVaultQuery(prompt, in: conversationID, using: workspaceRouter)
            finishResponding(in: conversationID)
            return
        }

        guard canSubmitAIRequest() else {
            let failure = AIRequestFailure(
                kind: .unavailableModel,
                originalPrompt: prompt
            )
            appendMessage(
                ChatMessage(sender: .assistant, text: failure.message, failure: failure),
                to: conversationID
            )
            finishResponding(in: conversationID)
            return
        }

        let referencedDates = extractReferencedDates(from: prompt)
        let referencedKeywords = extractReferencedKeywords(
            from: prompt,
            taskTitles: workspaceRouter.aiRoutableTasks.map(\.displayDescription)
        )
        let context = contextBuilder(
            "Workspace",
            workspaceRouter.aiRoutableTasks.map(\.rawLine),
            referencedDates,
            referencedKeywords
        )
        let messages = conversations.first { $0.id == conversationID }?.messages ?? [
            ChatMessage(sender: .user, text: prompt)
        ]

        let response: AIProviderResponse
        do {
            response = try await provider.generateResponse(
                for: messages,
                context: context,
                kind: responseIntent == .conversation ? .conversation : .taskExtraction
            )
        } catch {
            if Task.isCancelled {
                finishResponding(in: conversationID)
                return
            }
            let failure = requestFailure(from: error, originalPrompt: prompt)
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: failure.message,
                    failure: failure
                ),
                to: conversationID
            )
            if respondingConversationID == conversationID {
                respondingConversationID = nil
            }
            return
        }

        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            switch response {
            case let .commentary(text):
                appendMessage(ChatMessage(sender: .assistant, text: text), to: conversationID)
                workspaceRouter.appendAIContext(text, matching: prompt)
            case let .commentaryFallback(text, originalIntent):
                let failure = AIRequestFailure(
                    kind: .malformedResponse,
                    originalPrompt: prompt
                )
                let intentDescription = originalIntent == .taskExtraction
                    ? "task proposal"
                    : "structured response"
                appendMessage(
                    ChatMessage(
                        sender: .assistant,
                        text: "I couldn’t turn this into a \(intentDescription). Here’s the provider’s reply:\n\n\(text)",
                        failure: failure
                    ),
                    to: conversationID
                )
            case let .proposal(proposal):
                let normalizedProposal = normalizedProposal(
                    proposal,
                    for: prompt,
                    using: workspaceRouter
                )
                let persistedProposal = proposalWithUniqueIdentity(
                    normalizedProposal,
                    in: conversationID
                )
                appendMessage(
                    ChatMessage(
                        sender: .assistant,
                        text: "Task proposal ready for review.",
                        proposal: persistedProposal
                    ),
                    to: conversationID
                )
            }
        }

        if respondingConversationID == conversationID {
            respondingConversationID = nil
        }
    }

    private func handleBatchSchedule(
        _ prompt: String,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) async {
        guard let (scope, requestedCount) = resolvedBatchScope(
            for: prompt,
            in: conversationID,
            using: workspaceRouter
        ) else { return }

        let eligibleTasks = workspaceRouter.queryTasks(
            TaskQuery(projectTitle: scope.projectTitle, scheduled: false)
        ).filter { !$0.isCompletedCheckbox && $0.effectiveStatus != .completed }

        guard case .resolved = scopeResolver.validateCount(
            requestedCount,
            available: eligibleTasks.count,
            scope: scope
        ) else {
            appendCountMismatch(requestedCount: requestedCount, available: eligibleTasks.count, to: conversationID)
            return
        }

        let targetDates = workspaceRouter.defaultStagingVisibleDates()
        var conflictSchedule = workspaceRouter.scheduledBlocksByDate
        mergeSchedule(
            await workspaceRouter.externalCalendarBlocks(for: targetDates),
            into: &conflictSchedule
        )
        let requests = weekPlanProposer(
            eligibleTasks,
            targetDates,
            conflictSchedule,
            workspaceRouter.schedulingAvailability,
            scope.projectTitle,
            requestedCount
        )
        if let requestedCount, requests.count < requestedCount {
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "I found \(eligibleTasks.count) eligible task(s), but only \(requests.count) fit in the available schedule; no proposal was created."
                ),
                to: conversationID
            )
            return
        }
        guard !requests.isEmpty else {
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "I couldn't find any unscheduled tasks in \(scope.displayName) that fit into the available week."
                ),
                to: conversationID
            )
            return
        }

        let identifiedItems = requests.compactMap { request -> AITaskProposalItem? in
            guard let stableID = request.task.stableID?.normalizedWhitespace(), !stableID.isEmpty else {
                return nil
            }
            return AITaskProposalItem(
                displayText: request.task.displayDescription,
                proposedTaskLine: request.updatedLine,
                preferredProjectTitle: request.task.projectTitle,
                operation: .scheduleExisting,
                sourceStableID: stableID
            )
        }
        guard identifiedItems.count == requests.count else {
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "Some tasks are missing stable IDs, so I did not create an unsafe schedule proposal."
                ),
                to: conversationID
            )
            return
        }

        let metadata = AITaskProposalScopeMetadata(
            scope: scope,
            requestedCount: requestedCount,
            resolvedCount: identifiedItems.count
        )
        appendMessage(
            ChatMessage(
                sender: .assistant,
                text: scopeSummary(verb: "Scheduling", count: identifiedItems.count, scope: scope),
                proposal: AITaskProposal(items: identifiedItems, scopeMetadata: metadata)
            ),
            to: conversationID
        )
    }

    private func handleBatchCompletion(
        _ prompt: String,
        isCompleted: Bool,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) {
        guard let (scope, requestedCount) = resolvedBatchScope(
            for: prompt,
            in: conversationID,
            using: workspaceRouter
        ) else { return }

        var matchingTasks: [TaskItem]
        if isCompleted {
            matchingTasks = workspaceRouter.queryTasks(TaskQuery(projectTitle: scope.projectTitle))
                .filter { !$0.isCompletedCheckbox && $0.effectiveStatus != .completed }
        } else {
            matchingTasks = workspaceRouter.queryTasks(
                TaskQuery(projectTitle: scope.projectTitle, status: .completed)
            )
        }

        let excludedRecurringCount: Int
        if isCompleted {
            excludedRecurringCount = matchingTasks.filter { $0.recurrence != nil }.count
            matchingTasks.removeAll { $0.recurrence != nil }
        } else {
            excludedRecurringCount = 0
        }
        matchingTasks = SchedulingConstraintSolver.prioritizedTasks(matchingTasks)

        guard case .resolved = scopeResolver.validateCount(
            requestedCount,
            available: matchingTasks.count,
            scope: scope
        ) else {
            let suffix = excludedRecurringCount > 0
                ? " \(excludedRecurringCount) recurring task(s) require individual completion."
                : ""
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: countMismatchMessage(requestedCount: requestedCount, available: matchingTasks.count) + suffix
                ),
                to: conversationID
            )
            return
        }

        let selectedTasks = requestedCount.map { Array(matchingTasks.prefix($0)) } ?? matchingTasks
        guard !selectedTasks.isEmpty else {
            let action = isCompleted ? "active" : "completed"
            let recurringNote = excludedRecurringCount > 0
                ? " Recurring tasks must be completed individually so their next occurrence is preserved."
                : ""
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "I couldn't find any \(action) tasks in \(scope.displayName).\(recurringNote)"
                ),
                to: conversationID
            )
            return
        }

        let items = completionProposalItems(for: selectedTasks, isCompleted: isCompleted)
        guard items.count == selectedTasks.count else {
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "Some tasks could not be validated safely, so no batch proposal was created."
                ),
                to: conversationID
            )
            return
        }

        let metadata = AITaskProposalScopeMetadata(
            scope: scope,
            requestedCount: requestedCount,
            resolvedCount: items.count
        )
        let verb = isCompleted ? "Completing" : "Reopening"
        let recurringNote = excludedRecurringCount > 0
            ? " I left out \(excludedRecurringCount) recurring task(s), which must be completed individually."
            : ""
        appendMessage(
            ChatMessage(
                sender: .assistant,
                text: scopeSummary(verb: verb, count: items.count, scope: scope) + recurringNote,
                proposal: AITaskProposal(items: items, scopeMetadata: metadata)
            ),
            to: conversationID
        )
    }

    private func resolvedBatchScope(
        for prompt: String,
        in conversationID: UUID,
        using workspaceRouter: any AIWorkspaceRouting
    ) -> (ResolvedTaskScope, Int?)? {
        let projectTitles = Array(Set(
            workspaceRouter.projectTitles + workspaceRouter.aiRoutableTasks.map(\.projectTitle)
        ))
        switch scopeResolver.resolve(prompt, projectTitles: projectTitles) {
        case let .resolved(scope, requestedCount):
            return (scope, requestedCount)
        case let .unknownProject(project):
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "I couldn't find a project named \(project). Which project should I use?"
                ),
                to: conversationID
            )
        case let .ambiguousProjects(projects):
            appendMessage(
                ChatMessage(
                    sender: .assistant,
                    text: "That project scope is ambiguous between: \(projects.joined(separator: ", ")). Please name one project."
                ),
                to: conversationID
            )
        case let .countMismatch(requested, available):
            appendMessage(
                ChatMessage(sender: .assistant, text: countMismatchMessage(requestedCount: requested, available: available)),
                to: conversationID
            )
        }
        return nil
    }

    private func completionProposalItems(
        for tasks: [TaskItem],
        isCompleted: Bool
    ) -> [AITaskProposalItem] {
        let parser = MarkdownTaskParser()
        return tasks.compactMap { task in
            guard let stableID = task.stableID?.normalizedWhitespace(), !stableID.isEmpty,
                  let updatedLine = try? parser.settingCompletion(isCompleted, in: task.rawLine) else {
                return nil
            }
            return AITaskProposalItem(
                displayText: task.displayDescription,
                proposedTaskLine: updatedLine,
                preferredProjectTitle: task.projectTitle,
                operation: isCompleted ? .completeExisting : .reopenExisting,
                sourceStableID: stableID
            )
        }
    }

    private func appendCountMismatch(requestedCount: Int?, available: Int, to conversationID: UUID) {
        appendMessage(
            ChatMessage(sender: .assistant, text: countMismatchMessage(requestedCount: requestedCount, available: available)),
            to: conversationID
        )
    }

    private func countMismatchMessage(requestedCount: Int?, available: Int) -> String {
        guard let requestedCount else {
            return "I couldn't find any matching tasks."
        }
        return "You asked for \(requestedCount) task(s), but I found only \(available) eligible task(s); no proposal was created."
    }

    private func scopeSummary(verb: String, count: Int, scope: ResolvedTaskScope) -> String {
        switch scope {
        case .allProjects:
            "\(verb) \(count) task(s) across all projects."
        case let .project(title):
            "\(verb) \(count) task(s) in \(title)."
        }
    }

    private func finishResponding(in conversationID: UUID) {
        if respondingConversationID == conversationID {
            respondingConversationID = nil
        }
    }

    private func appendMessage(_ message: ChatMessage, to conversationID: UUID) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }) else { return }

        conversations[conversationIndex].messages.append(message)
        conversations[conversationIndex].updatedAt = message.timestamp

        if conversations[conversationIndex].title == "New Chat" || conversations[conversationIndex].messages.count == 1 {
            let seedText = conversations[conversationIndex].messages.first(where: { $0.sender == .user })?.text ?? message.text
            conversations[conversationIndex].title = synthesizedTitle(from: seedText)
        }

        sortConversations()
        persistConversations()
    }

    private func sortConversations() {
        conversations.sort { $0.updatedAt > $1.updatedAt }
    }

    private func persistConversations() {
        conversationStore.saveConversations(conversations)
    }

    private func synthesizedTitle(from text: String) -> String {
        let normalized = text.normalizedWhitespace()
        guard !normalized.isEmpty else { return "New Chat" }
        return normalized.count > 40 ? "\(normalized.prefix(40))..." : normalized
    }

    private func normalizedProposal(
        _ proposal: AITaskProposal,
        for prompt: String,
        using workspaceRouter: any AIWorkspaceRouting
    ) -> AITaskProposal {
        let items = proposal.items.map { item in
            guard item.operation == .create else { return item }
            let title = TaskRequestTitleExtractor.title(from: prompt, suggestedTitle: item.displayText)
            return AITaskProposalItem(
                id: item.id,
                displayText: title,
                proposedTaskLine: TaskRequestTitleExtractor.taskLine(
                    title: title,
                    preservingMetadataFrom: item.proposedTaskLine
                ),
                preferredProjectTitle: item.preferredProjectTitle,
                isSelected: item.isSelected,
                operation: item.operation,
                sourceStableID: item.sourceStableID
            )
        }
        return AITaskProposal(
            id: proposal.id,
            items: items,
            disposition: proposal.disposition,
            scopeMetadata: proposal.scopeMetadata,
            rationale: proposal.rationale,
            provenance: proposal.provenance,
            validationIssues: AIProposalValidator.validate(
                items: items,
                knownProjects: workspaceRouter.projectTitles,
                currentTasks: workspaceRouter.aiRoutableTasks
            ),
            createdAt: proposal.createdAt,
            updatedAt: .now
        )
    }

    private func proposalWithUniqueIdentity(
        _ proposal: AITaskProposal,
        in conversationID: UUID
    ) -> AITaskProposal {
        let existingIDs = Set(
            conversations.first(where: { $0.id == conversationID })?.messages.compactMap { $0.proposal?.id } ?? []
        )
        guard existingIDs.contains(proposal.id) else { return proposal }
        return AITaskProposal(
            id: UUID(),
            items: proposal.items,
            disposition: proposal.disposition,
            scopeMetadata: proposal.scopeMetadata,
            rationale: proposal.rationale,
            provenance: proposal.provenance,
            validationIssues: proposal.validationIssues,
            createdAt: .now,
            updatedAt: .now
        )
    }

    private func taskDeduplicationKey(project: String, title: String) -> String {
        "\(project.normalizedWhitespace().lowercased())|\(title.normalizedWhitespace().lowercased())"
    }

    private enum CreateSchedulingPlacementResult {
        case success([SchedulingPlacement])
        case failure(String)
    }

    private func createSchedulingPlacements(
        for items: [AITaskProposalItem]
    ) -> CreateSchedulingPlacementResult {
        let parser = MarkdownTaskParser()
        let sourceURL = URL(fileURLWithPath: "/AIProposal.tasks.md")
        var placements: [SchedulingPlacement] = []
        for (index, item) in items.enumerated() {
            guard let task = parser.parseTaskLine(
                rawLine: item.proposedTaskLine,
                fileURL: sourceURL,
                lineNumber: index,
                fileModificationDate: nil,
                projectTitle: item.targetProject,
                isGeneralTask: item.targetProject == "General"
            ) else {
                return .failure("A proposed task has malformed scheduling data — regenerate it before approving")
            }
            guard let interval = task.scheduledTimeBlock else { continue }
            guard let date = task.scheduledDate else {
                return .failure("\(item.displayText) has a time but no schedule date")
            }
            placements.append(.init(id: item.id.uuidString, title: item.displayText, date: date, interval: interval))
        }
        return .success(placements)
    }

    private func schedulingConflict(
        for placements: [SchedulingPlacement],
        using workspaceRouter: any AIWorkspaceRouting
    ) async -> SchedulingConflictIssue? {
        guard !placements.isEmpty else { return nil }
        let dates = Array(Set(placements.map(\.date))).sorted()
        var conflictSchedule = workspaceRouter.scheduledBlocksByDate
        mergeSchedule(
            await workspaceRouter.externalCalendarBlocks(for: dates),
            into: &conflictSchedule
        )
        return SchedulingConflictValidator.validate(
            placements,
            existingSchedule: conflictSchedule,
            availability: workspaceRouter.schedulingAvailability
        ).first
    }

    private func mergeSchedule(
        _ additions: [String: [ScheduleBlock]],
        into schedule: inout [String: [ScheduleBlock]]
    ) {
        for (date, blocks) in additions {
            schedule[date, default: []].append(contentsOf: blocks)
        }
    }


    private func proposal(id proposalID: UUID, in conversationID: UUID) -> AITaskProposal? {
        conversations.first(where: { $0.id == conversationID })?.messages
            .compactMap(\.proposal)
            .first(where: { $0.id == proposalID })
    }

    private func updateProposal(
        _ selectedProposal: AITaskProposal,
        disposition: AITaskProposalDisposition,
        in conversationID: UUID
    ) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: {
                  $0.proposal?.id == selectedProposal.id
              }) else { return }

        let message = conversations[conversationIndex].messages[messageIndex]
        conversations[conversationIndex].messages[messageIndex] = ChatMessage(
            id: message.id,
            sender: message.sender,
            text: message.text,
            timestamp: message.timestamp,
            proposal: AITaskProposal(
                id: selectedProposal.id,
                items: selectedProposal.items,
                disposition: disposition,
                scopeMetadata: selectedProposal.scopeMetadata,
                rationale: selectedProposal.rationale,
                provenance: selectedProposal.provenance,
                validationIssues: selectedProposal.validationIssues,
                createdAt: selectedProposal.createdAt,
                updatedAt: .now
            ),
            failure: message.failure
        )
        conversations[conversationIndex].updatedAt = .now
        sortConversations()
        persistConversations()
    }

    private func requestFailure(from error: any Error, originalPrompt: String) -> AIRequestFailure {
        if let modelError = error as? NextModelError {
            switch modelError {
            case .authentication:
                return AIRequestFailure(kind: .authentication, originalPrompt: originalPrompt)
            case .rateLimited:
                return AIRequestFailure(kind: .rateLimited, originalPrompt: originalPrompt)
            case .networkUnavailable, .timeout:
                return AIRequestFailure(kind: .connectivity, originalPrompt: originalPrompt)
            case .schemaValidationFailed, .invalidRequest, .unsupportedInput:
                return AIRequestFailure(kind: .malformedResponse, originalPrompt: originalPrompt)
            case .providerUnavailable, .unsupportedCapability, .concurrentRequest:
                return AIRequestFailure(kind: .unavailableModel, originalPrompt: originalPrompt)
            case .contextTooLarge:
                return AIRequestFailure(kind: .budgetExceeded, originalPrompt: originalPrompt)
            case .refusal, .guardrailViolation:
                return AIRequestFailure(kind: .providerRejected, originalPrompt: originalPrompt)
            case .providerFailure(let statusCode, _, _):
                return AIRequestFailure(
                    kind: statusCode == 429 ? .rateLimited : .providerRejected,
                    originalPrompt: originalPrompt,
                    statusCode: statusCode
                )
            }
        }
        if let providerError = error as? HybridAIProvider.ProviderError {
            switch providerError {
            case .invalidResponse, .invalidToolResponse:
                return AIRequestFailure(kind: .malformedResponse, originalPrompt: originalPrompt)
            case let .unacceptableStatusCode(statusCode):
                if statusCode == 401 || statusCode == 403 {
                    return AIRequestFailure(kind: .authentication, originalPrompt: originalPrompt, statusCode: statusCode)
                }
                if statusCode == 429 {
                    return AIRequestFailure(kind: .rateLimited, originalPrompt: originalPrompt, statusCode: statusCode)
                }
                return AIRequestFailure(kind: .providerRejected, originalPrompt: originalPrompt, statusCode: statusCode)
            }
        }
        if error is URLError {
            return AIRequestFailure(kind: .connectivity, originalPrompt: originalPrompt)
        }
        if error is TokenBudgetTracker.BudgetError {
            return AIRequestFailure(kind: .budgetExceeded, originalPrompt: originalPrompt)
        }
        if error is AITierRouter.RouterError {
            return AIRequestFailure(kind: .unavailableModel, originalPrompt: originalPrompt)
        }
        if #available(iOS 26.0, macOS 26.0, *),
           let providerError = error as? AppleIntelligenceProvider.ProviderError {
            switch providerError {
            case .unavailable:
                return AIRequestFailure(kind: .unavailableModel, originalPrompt: originalPrompt)
            case .missingUserMessage, .emptyTaskBatch:
                return AIRequestFailure(kind: .malformedResponse, originalPrompt: originalPrompt)
            }
        }
        if error is DecodingError {
            return AIRequestFailure(kind: .malformedResponse, originalPrompt: originalPrompt)
        }
        return AIRequestFailure(kind: .providerRejected, originalPrompt: originalPrompt)
    }

    private func schedulingRequests(
        for items: [AITaskProposalItem],
        currentTasks: [TaskItem]
    ) -> [BatchTaskMutationRequest]? {
        let tasksByStableID = Dictionary(grouping: currentTasks) { $0.stableID ?? "" }
        let selectedIDs = items.compactMap(\.sourceStableID)
        guard selectedIDs.count == items.count, Set(selectedIDs).count == selectedIDs.count else {
            return nil
        }

        let parser = MarkdownTaskParser()
        var requests: [BatchTaskMutationRequest] = []
        for item in items {
            guard item.operation == .scheduleExisting,
                  let stableID = item.sourceStableID,
                  let matches = tasksByStableID[stableID],
                  matches.count == 1,
                  let currentTask = matches.first,
                  !currentTask.isCompletedCheckbox,
                  currentTask.effectiveStatus != .completed,
                  currentTask.scheduledTimeBlock == nil,
                  let parsed = parser.parseTaskLine(
                      rawLine: item.proposedTaskLine,
                      fileURL: currentTask.sourceFileURL,
                      lineNumber: currentTask.sourceLineNumber,
                      fileModificationDate: currentTask.sourceFileModificationDate,
                      projectTitle: currentTask.projectTitle,
                      isGeneralTask: currentTask.isGeneralTask
                  ),
                  parsed.stableID == stableID,
                  parsed.displayDescription == currentTask.displayDescription,
                  parsed.effectiveStatus == .scheduled,
                  let scheduledDate = parsed.scheduledDate,
                  let scheduledTimeWindow = parsed.scheduledTimeWindow,
                  let scheduledTimeBlock = parsed.scheduledTimeBlock
            else {
                return nil
            }

            var mergedLine = currentTask.rawLine
            mergedLine = parser.upsertingToken(named: "status", value: "scheduled", in: mergedLine)
            mergedLine = parser.upsertingToken(named: "date", value: scheduledDate, in: mergedLine)
            mergedLine = parser.upsertingToken(named: "time", value: scheduledTimeWindow, in: mergedLine)
            guard let mergedTask = parser.parseTaskLine(
                rawLine: mergedLine,
                fileURL: currentTask.sourceFileURL,
                lineNumber: currentTask.sourceLineNumber,
                fileModificationDate: currentTask.sourceFileModificationDate,
                projectTitle: currentTask.projectTitle,
                isGeneralTask: currentTask.isGeneralTask
            ), mergedTask.scheduledTimeBlock == scheduledTimeBlock else {
                return nil
            }

            requests.append(
                BatchTaskMutationRequest(
                    task: currentTask,
                    updatedLine: mergedTask.rawLine,
                    isCompletedCheckbox: mergedTask.isCompletedCheckbox,
                    explicitStatus: mergedTask.explicitStatus,
                    effectiveStatus: mergedTask.effectiveStatus,
                    scheduledDate: scheduledDate,
                    scheduledTimeWindow: scheduledTimeWindow,
                    scheduledTimeBlock: scheduledTimeBlock,
                    rolledCount: mergedTask.rolledCount,
                    isRolled: mergedTask.isRolled,
                    priority: mergedTask.priority,
                    estimate: mergedTask.estimate
                )
            )
        }
        return requests
    }

    private func completionRequests(
        for items: [AITaskProposalItem],
        currentTasks: [TaskItem],
        isCompleted: Bool
    ) -> [BatchTaskMutationRequest]? {
        let tasksByStableID = Dictionary(grouping: currentTasks) { $0.stableID ?? "" }
        let selectedIDs = items.compactMap(\.sourceStableID)
        guard selectedIDs.count == items.count, Set(selectedIDs).count == selectedIDs.count else {
            return nil
        }

        let expectedOperation: AITaskProposalOperation = isCompleted ? .completeExisting : .reopenExisting
        let parser = MarkdownTaskParser()
        var requests: [BatchTaskMutationRequest] = []
        for item in items {
            guard item.operation == expectedOperation,
                  let stableID = item.sourceStableID,
                  let matches = tasksByStableID[stableID],
                  matches.count == 1,
                  let currentTask = matches.first,
                  currentTask.isCompleted == !isCompleted,
                  (isCompleted
                      ? currentTask.effectiveStatus != .completed
                      : currentTask.effectiveStatus == .completed),
                  (!isCompleted || currentTask.recurrence == nil),
                  let proposedTask = parser.parseTaskLine(
                      rawLine: item.proposedTaskLine,
                      fileURL: currentTask.sourceFileURL,
                      lineNumber: currentTask.sourceLineNumber,
                      fileModificationDate: currentTask.sourceFileModificationDate,
                      projectTitle: currentTask.projectTitle,
                      isGeneralTask: currentTask.isGeneralTask
                  ),
                  proposedTask.stableID == stableID,
                  proposedTask.displayDescription == currentTask.displayDescription,
                  proposedTask.isCompleted == isCompleted,
                  let updatedLine = try? parser.settingCompletion(isCompleted, in: currentTask.rawLine),
                  let updatedTask = parser.parseTaskLine(
                      rawLine: updatedLine,
                      fileURL: currentTask.sourceFileURL,
                      lineNumber: currentTask.sourceLineNumber,
                      fileModificationDate: currentTask.sourceFileModificationDate,
                      projectTitle: currentTask.projectTitle,
                      isGeneralTask: currentTask.isGeneralTask
                  ),
                  updatedTask.isCompleted == isCompleted else {
                return nil
            }

            requests.append(
                BatchTaskMutationRequest(
                    task: currentTask,
                    updatedLine: updatedTask.rawLine,
                    isCompletedCheckbox: updatedTask.isCompletedCheckbox,
                    explicitStatus: updatedTask.explicitStatus,
                    effectiveStatus: updatedTask.effectiveStatus,
                    scheduledDate: updatedTask.scheduledDate,
                    scheduledTimeWindow: updatedTask.scheduledTimeWindow,
                    scheduledTimeBlock: updatedTask.scheduledTimeBlock,
                    rolledCount: updatedTask.rolledCount,
                    isRolled: updatedTask.isRolled,
                    priority: updatedTask.priority,
                    estimate: updatedTask.estimate
                )
            )
        }
        return requests
    }

    private func extractReferencedDates(from prompt: String) -> Set<String> {
        let regex = try! NSRegularExpression(pattern: #"\b\d{4}-\d{2}-\d{2}\b"#)
        let range = NSRange(prompt.startIndex..<prompt.endIndex, in: prompt)
        return Set(
            regex.matches(in: prompt, range: range).compactMap { match in
                guard let dateRange = Range(match.range, in: prompt) else { return nil }
                return String(prompt[dateRange])
            }
        )
    }

    private func extractReferencedKeywords(from prompt: String, taskTitles: [String]) -> Set<String> {
        let normalizedPrompt = prompt.normalizedWhitespace()
        let lowercasedPrompt = normalizedPrompt.lowercased()
        var keywords = Set<String>()

        for taskTitle in taskTitles where lowercasedPrompt.contains(taskTitle.lowercased()) {
            keywords.insert(taskTitle)
        }

        let quotedPhraseRegex = try! NSRegularExpression(pattern: #""([^"]+)""#)
        let quotedRange = NSRange(normalizedPrompt.startIndex..<normalizedPrompt.endIndex, in: normalizedPrompt)
        for match in quotedPhraseRegex.matches(in: normalizedPrompt, range: quotedRange) {
            guard let phraseRange = Range(match.range(at: 1), in: normalizedPrompt) else { continue }
            let phrase = String(normalizedPrompt[phraseRange]).normalizedWhitespace()
            if !phrase.isEmpty {
                keywords.insert(phrase)
            }
        }

        let stopWords: Set<String> = [
            "about",
            "after",
            "before",
            "complete",
            "done",
            "help",
            "mark",
            "please",
            "should",
            "task",
            "that",
            "the",
            "think",
            "this",
            "what",
            "when",
            "why",
            "with"
        ]
        let wordRegex = try! NSRegularExpression(pattern: #"[A-Za-z0-9][A-Za-z0-9_-]{2,}"#)
        let wordRange = NSRange(normalizedPrompt.startIndex..<normalizedPrompt.endIndex, in: normalizedPrompt)
        for match in wordRegex.matches(in: normalizedPrompt, range: wordRange) {
            guard let matchRange = Range(match.range, in: normalizedPrompt) else { continue }
            let word = String(normalizedPrompt[matchRange]).normalizedWhitespace()
            if !stopWords.contains(word.lowercased()) {
                keywords.insert(word)
            }
        }

        return keywords
    }
}

struct MockAIProvider: AIProviding {
    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        // Brief pause so the UI doesn't flash instantaneously — local heuristics are
        // intentionally fast; we are transparent about this via the disclosure banner.
        try? await Task.sleep(nanoseconds: 150_000_000) // 150ms
        let prompt = messages.last?.text ?? ""
        if kind == .taskExtraction {
            let normalizedPrompt = prompt.lowercased()
            let preferredProject = normalizedPrompt.contains(context.projectTitle.lowercased()) ? context.projectTitle : nil
            let title = TaskRequestTitleExtractor.title(from: prompt)
            let proposalLine = TaskRequestTitleExtractor.taskLine(title: title, preservingMetadataFrom: "")
            return .proposal(
                AITaskProposal(
                    id: UUID(),
                    displayText: title,
                    proposedTaskLine: proposalLine,
                    preferredProjectTitle: preferredProject
                )
            )
        }

        return .commentary("Strategic note: \(prompt.normalizedWhitespace())")
    }
}
