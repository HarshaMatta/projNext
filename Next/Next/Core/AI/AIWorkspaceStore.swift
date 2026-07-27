import Combine
import Foundation
import SwiftUI

@MainActor
final class AIWorkspaceStore: ObservableObject {
    @Published private(set) var conversations: [Conversation]
    @Published var selectedConversationID: UUID?
    @Published private(set) var respondingConversationID: UUID?
    @Published private(set) var executionMode: AITierRouter.ExecutionMode

    private let provider: AIProviding
    private let executionModeResolver: () -> AITierRouter.ExecutionMode
    private let enforcesExecutionModeAvailability: Bool
    private let conversationStore: AIConversationStore
    private let intentRouter: IntentRouter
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

    init(
        provider: AIProviding? = nil,
        conversationStore: AIConversationStore? = nil,
        intentRouter: IntentRouter = IntentRouter(),
        executionModeResolver: @escaping () -> AITierRouter.ExecutionMode = AITierRouter.executionMode,
        contextBuilder: ((
            _ projectTitle: String,
            _ rawLines: [String],
            _ referencedDates: Set<String>,
            _ referencedKeywords: Set<String>
        ) -> MarkdownTaskParser.CompactedContext)? = nil
    ) {
        self.provider = provider ?? AITierRouter(executionModeResolver: executionModeResolver)
        self.executionModeResolver = executionModeResolver
        self.enforcesExecutionModeAvailability = provider == nil
        self.conversationStore = conversationStore ?? AIConversationStore()
        self.intentRouter = intentRouter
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

    func startConversation(initialPrompt: String, using workspaceRouter: any AIWorkspaceRouting) async -> UUID? {
        let prompt = initialPrompt.normalizedWhitespace()
        guard !prompt.isEmpty else { return nil }
        guard canSubmitAIRequest() else { return nil }

        let conversationID = createNewConversation(initialPrompt: prompt)
        await requestResponse(for: prompt, in: conversationID, using: workspaceRouter)
        return conversationID
    }

    func sendMessage(_ prompt: String, using workspaceRouter: any AIWorkspaceRouting) async {
        let normalizedPrompt = prompt.normalizedWhitespace()
        guard !normalizedPrompt.isEmpty else { return }
        guard canSubmitAIRequest() else { return }

        guard let selectedConversationID else {
            _ = await startConversation(initialPrompt: normalizedPrompt, using: workspaceRouter)
            return
        }

        await sendMessage(normalizedPrompt, in: selectedConversationID, using: workspaceRouter)
    }

    func sendMessage(_ prompt: String, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        let normalizedPrompt = prompt.normalizedWhitespace()
        guard !normalizedPrompt.isEmpty else { return }
        guard canSubmitAIRequest() else { return }

        appendMessage(ChatMessage(sender: .user, text: normalizedPrompt), to: conversationID)
        await requestResponse(for: normalizedPrompt, in: conversationID, using: workspaceRouter)
    }

    func confirmProposal(_ proposal: AITaskProposal, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        let selectedItems = proposal.items.filter(\.isSelected)
        guard !selectedItems.isEmpty else { return }

        let operations = Set(selectedItems.map(\.operation))
        guard operations.count == 1, let operation = operations.first else {
            workspaceRouter.emitBanner("Create and scheduling proposals must be approved separately")
            return
        }

        if operation == .scheduleExisting {
            guard let requests = schedulingRequests(
                for: selectedItems,
                currentTasks: workspaceRouter.aiRoutableTasks
            ) else {
                workspaceRouter.emitBanner("Schedule changed — regenerate the week plan before approving")
                return
            }

            do {
                guard try await workspaceRouter.applyBatchAndWait(requests) == .success else {
                    workspaceRouter.emitBanner("Schedule changed outside Next — nothing was written")
                    return
                }
            } catch {
                workspaceRouter.emitBanner("Unable to apply schedule — nothing was written")
                return
            }

            appendMessage(
                ChatMessage(sender: .system, text: "Scheduled \(selectedItems.count) existing task(s)"),
                to: conversationID
            )
            return
        }

        var groupedLines: [String: [String]] = [:]
        var resolvedProjectsByLowercaseName: [String: String] = [:]
        var usedGeneralFallback = false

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
            groupedLines[targetProject, default: []].append(item.proposedTaskLine)
        }

        workspaceRouter.rebuildDerivedState()
        do {
            try await workspaceRouter.injectApprovedTasks(groupedLines)
        } catch {
            workspaceRouter.emitBanner("Unable to inject tasks")
            return
        }

        if usedGeneralFallback {
            workspaceRouter.emitBanner("Some tasks were added to General because their project could not be created.")
        }

        appendMessage(
            ChatMessage(
                sender: .system,
                text: "Confirm & Inject completed for: \(selectedItems.count) task(s)"
            ),
            to: conversationID
        )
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

    private func requestResponse(for prompt: String, in conversationID: UUID, using workspaceRouter: any AIWorkspaceRouting) async {
        refreshExecutionMode()
        respondingConversationID = conversationID

        switch intentRouter.resolve(prompt, knownTaskTitles: workspaceRouter.aiRoutableTasks.map(\.displayDescription)) {
        case let .markComplete(taskTitle):
            if let task = workspaceRouter.aiRoutableTasks.first(where: { $0.displayDescription == taskTitle }) {
                workspaceRouter.completeTask(task)
                appendMessage(ChatMessage(sender: .assistant, text: "Marked \(taskTitle) complete."), to: conversationID)
            }

            if respondingConversationID == conversationID {
                respondingConversationID = nil
            }
            return
        case .none:
            break
        }

        if intentRouter.responseIntent(for: prompt) == .batchSchedule {
            let requests = SchedulingConstraintSolver.proposeWeekPlan(
                stagingTasks: workspaceRouter.stagingBacklogTasks,
                targetDates: workspaceRouter.defaultStagingVisibleDates(),
                existingSchedule: workspaceRouter.scheduledBlocksByDate
            )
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

            if requests.isEmpty {
                appendMessage(
                    ChatMessage(
                        sender: .assistant,
                        text: "I couldn't find any unscheduled tasks that fit into the available week."
                    ),
                    to: conversationID
                )
            } else if identifiedItems.count != requests.count {
                appendMessage(
                    ChatMessage(
                        sender: .assistant,
                        text: "Some tasks are missing stable IDs, so I did not create an unsafe schedule proposal."
                    ),
                    to: conversationID
                )
            } else {
                appendMessage(
                    ChatMessage(
                        sender: .assistant,
                        text: "Here is a proposed week schedule for your existing tasks.",
                        proposal: AITaskProposal(items: identifiedItems)
                    ),
                    to: conversationID
                )
            }

            if respondingConversationID == conversationID {
                respondingConversationID = nil
            }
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
            response = try await provider.generateResponse(for: messages, context: context)
        } catch {
            response = .commentary("I couldn't complete that request. Please try again.")
        }

        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            switch response {
            case let .commentary(text):
                appendMessage(ChatMessage(sender: .assistant, text: text), to: conversationID)
                workspaceRouter.appendAIContext(text, matching: prompt)
            case let .proposal(proposal):
                let normalizedProposal = normalizedProposal(proposal, for: prompt)
                appendMessage(
                    ChatMessage(
                        sender: .assistant,
                        text: "Task proposal ready for review.",
                        proposal: normalizedProposal
                    ),
                    to: conversationID
                )
            }
        }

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

    private func normalizedProposal(_ proposal: AITaskProposal, for prompt: String) -> AITaskProposal {
        return AITaskProposal(
            id: proposal.id,
            items: proposal.items.map { item in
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
        )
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
        context: MarkdownTaskParser.CompactedContext
    ) async throws -> AIProviderResponse {
        // Brief pause so the UI doesn't flash instantaneously — local heuristics are
        // intentionally fast; we are transparent about this via the disclosure banner.
        try? await Task.sleep(nanoseconds: 150_000_000) // 150ms
        let prompt = messages.last?.text ?? ""
        let normalizedPrompt = prompt.lowercased()
        let taskIntentTokens = ["task", "todo", "to-do", "add", "follow up", "remember", "schedule"]

        if taskIntentTokens.contains(where: normalizedPrompt.contains) {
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
