import Combine
import Foundation
import NextCore
import SwiftUI

nonisolated enum TaskInjectionError: Error, Equatable, LocalizedError, Sendable {
    case workspaceUnavailable
    case missingTarget(String)
    case invalidTaskLine(String)
    case emptyBatch

    var errorDescription: String? {
        switch self {
        case .workspaceUnavailable:
            "The workspace is unavailable."
        case .missingTarget(let project):
            "No task ledger could be resolved for \(project)."
        case .invalidTaskLine:
            "A selected proposal did not contain a valid Markdown task."
        case .emptyBatch:
            "No valid selected tasks were available to inject."
        }
    }
}

@MainActor
@available(*, deprecated, message: "Use TaskRepository for V2 mutations; Markdown write paths are decommissioned")
final class TaskMutationService: TaskMutating {
    private static var _shared: TaskMutationService?
    static var shared: TaskMutationService {
        get {
            guard let instance = _shared else {
                fatalError("TaskMutationService.shared accessed before initialization. Ensure AppRootView configures it during launch.")
            }
            return instance
        }
        set { _shared = newValue }
    }

    private weak var state: (any WorkspaceStateApplying)?
    private let parser: any MarkdownTaskParsing
    private let worker: any VaultWorkering
    private let widgetCoordinator: any WidgetSnapshotCoordinating
    private var pendingAIInjectionKeys: Set<String> = []
    /// Serializes checkbox writes while preserving the user's latest rapid-tap intent.
    private var pendingCompletionTaskIDs: Set<TaskItem.ID> = []
    private var queuedCompletionStates: [TaskItem.ID: Bool] = [:]

    init(
        state: any WorkspaceStateApplying,
        parser: any MarkdownTaskParsing = MarkdownTaskParser(),
        worker: any VaultWorkering,
        widgetCoordinator: any WidgetSnapshotCoordinating = AppWidgetSnapshotCoordinator.shared
    ) {
        self.state = state
        self.parser = parser
        self.worker = worker
        self.widgetCoordinator = widgetCoordinator
        Self.shared = self
    }

    func scheduleTask(_ task: TaskItem, on date: String, timeWindow: String) {
        guard let task = state?.task(for: task.id) else {
            state?.emitBanner("Unable to schedule task — task is no longer available")
            return
        }
        var updatedLine = parser.removingToken(named: "rolled", in: task.rawLine)
        updatedLine = parser.upsertingToken(named: "status", value: "scheduled", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "date", value: date, in: updatedLine)
        updatedLine = parser.upsertingToken(named: "time", value: timeWindow, in: updatedLine)
        do {
            updatedLine = try parser.settingCompletion(false, status: .scheduled, in: updatedLine)
        } catch {
            state?.emitBanner("Unable to schedule task — Markdown checkbox is malformed")
            return
        }
        guard let parsedTask = parsedCompletionTask(
            from: updatedLine,
            matching: task,
            expectedCompletion: false
        ) else {
            state?.emitBanner("Unable to schedule task — checkbox state could not be validated")
            return
        }
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: parsedTask.isCompletedCheckbox,
            explicitStatus: parsedTask.explicitStatus,
            effectiveStatus: parsedTask.effectiveStatus,
            scheduledDate: parsedTask.scheduledDate,
            scheduledTimeWindow: parsedTask.scheduledTimeWindow,
            scheduledTimeBlock: parsedTask.scheduledTimeBlock,
            rolledCount: parsedTask.rolledCount,
            isRolled: parsedTask.isRolled,
            preservesSourceFormatting: true
        )
    }

    func completeTask(_ task: TaskItem) {
        setTaskCompletion(task, isCompleted: true)
    }

    func toggleTaskCompletion(_ task: TaskItem) {
        guard let task = state?.task(for: task.id) else {
            state?.emitBanner("Unable to update task — task is no longer available")
            return
        }
        if pendingCompletionTaskIDs.contains(task.id) {
            let desiredState = !task.isCompleted
            queuedCompletionStates[task.id] = desiredState
            setTaskCompletion(task, isCompleted: desiredState, persistsMutation: false)
            return
        }
        pendingCompletionTaskIDs.insert(task.id)
        setTaskCompletion(task, isCompleted: !task.isCompleted, isCompletionInteraction: true)
    }

    func setTaskCompletion(
        _ task: TaskItem,
        isCompleted: Bool,
        isCompletionInteraction: Bool = false,
        persistsMutation: Bool = true
    ) {
        guard let task = state?.task(for: task.id) else {
            state?.emitBanner("Unable to update task — task is no longer available")
            finishCompletionInteraction(for: task.id, when: isCompletionInteraction); return
        }
        guard task.isCompleted != isCompleted else {
            finishCompletionInteraction(for: task.id, when: isCompletionInteraction)
            return
        }
        if isCompleted, task.recurrence != nil {
            completeRecurringTask(task, completionInteractionID: isCompletionInteraction ? task.id : nil)
            return
        }
        let updatedLine: String
        do {
            updatedLine = try parser.settingCompletion(isCompleted, in: task.rawLine)
        } catch {
            state?.emitBanner("Unable to update task — Markdown checkbox is malformed")
            finishCompletionInteraction(for: task.id, when: isCompletionInteraction); return
        }
        guard let parsedTask = parsedCompletionTask(
            from: updatedLine,
            matching: task,
            expectedCompletion: isCompleted
        ) else {
            state?.emitBanner("Unable to update task — checkbox state could not be validated")
            finishCompletionInteraction(for: task.id, when: isCompletionInteraction)
            return
        }
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: parsedTask.isCompletedCheckbox,
            explicitStatus: parsedTask.explicitStatus,
            effectiveStatus: parsedTask.effectiveStatus,
            scheduledDate: parsedTask.scheduledDate,
            scheduledTimeWindow: parsedTask.scheduledTimeWindow,
            scheduledTimeBlock: parsedTask.scheduledTimeBlock,
            rolledCount: parsedTask.rolledCount,
            isRolled: parsedTask.isRolled,
            preservesSourceFormatting: true,
            completionInteractionID: isCompletionInteraction ? task.id : nil,
            persistsMutation: persistsMutation
        )
    }

    func toggleCompletion(for block: ScheduleBlock) {
        guard let state, let task = state.task(for: block.id) else { return }
        toggleTaskCompletion(task)
    }

    func updateTaskInterval(for block: ScheduleBlock, to newInterval: TimeIntervalBlock) {
        guard let state, let task = state.task(for: block.id) else { return }
        let updatedLine = parser.upsertingToken(named: "time", value: newInterval.rawValue, in: task.rawLine)
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: task.explicitStatus,
            effectiveStatus: task.effectiveStatus,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: newInterval.rawValue,
            scheduledTimeBlock: newInterval,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled
        )
    }

    func setPriority(_ task: TaskItem, priority: TaskPriority?) {
        let updatedLine = priority.map {
            parser.upsertingToken(named: "priority", value: $0.rawValue, in: task.rawLine)
        } ?? parser.removingToken(named: "priority", in: task.rawLine)
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: task.explicitStatus,
            effectiveStatus: task.effectiveStatus,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            scheduledTimeBlock: task.scheduledTimeBlock,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled,
            priority: .some(priority)
        )
    }

    func setEstimate(_ task: TaskItem, estimate: TimeInterval?) {
        let updatedLine: String
        if let estimate {
            guard let token = estimateToken(for: estimate) else { return }
            updatedLine = parser.upsertingToken(named: "estimate", value: token, in: task.rawLine)
        } else {
            updatedLine = parser.removingToken(named: "estimate", in: task.rawLine)
        }
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: task.explicitStatus,
            effectiveStatus: task.effectiveStatus,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            scheduledTimeBlock: task.scheduledTimeBlock,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled,
            estimate: .some(estimate)
        )
    }

    func updateTaskDescription(_ task: TaskItem, newDescription: String) {
        let normalizedDescription = newDescription.normalizedWhitespace()
        guard !normalizedDescription.isEmpty else { return }

        let originalLine = task.rawLine
        let matches = MarkdownTaskParser.metadataRegex.matches(
            in: originalLine,
            options: [],
            range: originalLine.nsRange
        )

        let metadataTokens = matches.map { result -> String in
            guard let range = Range(result.range, in: originalLine) else { return "" }
            return String(originalLine[range])
        }.filter { !$0.isEmpty }

        let checkbox = task.isCompletedCheckbox ? "- [x]" : "- [ ]"
        var updatedLine = "\(checkbox) \(normalizedDescription)"
        for token in metadataTokens {
            updatedLine += " \(token)"
        }
        if let stableID = task.stableID {
            updatedLine = parser.sanitizedTaskLine(from: updatedLine, stableID: stableID) ?? updatedLine
        }

        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: task.explicitStatus,
            effectiveStatus: task.effectiveStatus,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            scheduledTimeBlock: task.scheduledTimeBlock,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled
        )
    }

    func updateTaskScheduledDate(_ task: TaskItem, newScheduledDate: String?) {
        var updatedLine = parser.removingToken(named: "rolled", in: task.rawLine)
        updatedLine = parser.removingToken(named: "date", in: updatedLine)

        let explicitStatus: TaskLifecycleStatus?
        let effectiveStatus: TaskLifecycleStatus
        let scheduledTimeWindow: String?

        if let newScheduledDate, !newScheduledDate.isEmpty {
            updatedLine = parser.upsertingToken(named: "date", value: newScheduledDate, in: updatedLine)

            if task.isCompleted {
                updatedLine = parser.upsertingToken(named: "status", value: "completed", in: updatedLine)
                explicitStatus = .completed
                effectiveStatus = .completed
                scheduledTimeWindow = task.scheduledTimeWindow
            } else if let existingTimeWindow = task.scheduledTimeWindow {
                updatedLine = parser.upsertingToken(named: "status", value: "scheduled", in: updatedLine)
                explicitStatus = .scheduled
                effectiveStatus = .scheduled
                scheduledTimeWindow = existingTimeWindow
            } else {
                updatedLine = parser.removingToken(named: "time", in: updatedLine)
                updatedLine = parser.upsertingToken(named: "status", value: "active", in: updatedLine)
                explicitStatus = .active
                effectiveStatus = .active
                scheduledTimeWindow = nil
            }

            applyOptimisticLineMutation(
                for: task,
                updatedLine: updatedLine,
                isCompletedCheckbox: task.isCompletedCheckbox,
                explicitStatus: explicitStatus,
                effectiveStatus: effectiveStatus,
                scheduledDate: newScheduledDate,
                scheduledTimeWindow: scheduledTimeWindow,
                scheduledTimeBlock: scheduledTimeWindow.map(TimeIntervalBlock.init(rawValue:)),
                rolledCount: nil,
                isRolled: false
            )
            return
        }

        updatedLine = parser.removingToken(named: "time", in: updatedLine)
        if task.isCompleted {
            updatedLine = parser.upsertingToken(named: "status", value: "completed", in: updatedLine)
            explicitStatus = .completed
            effectiveStatus = .completed
        } else {
            updatedLine = parser.upsertingToken(named: "status", value: "active", in: updatedLine)
            explicitStatus = .active
            effectiveStatus = .active
        }

        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: explicitStatus,
            effectiveStatus: effectiveStatus,
            scheduledDate: nil,
            scheduledTimeWindow: nil,
            scheduledTimeBlock: nil,
            rolledCount: nil,
            isRolled: false
        )
    }

    func deleteTask(taskID: TaskItem.ID) {
        guard let state, let task = state.task(for: taskID) else { return }

        state.pushTransaction(for: [taskID])
        var updatedTasks = state.currentTasks
        updatedTasks.removeAll { $0.id == taskID }
        state.applyOptimisticTasks(updatedTasks)

        let deletion = ConflictSafeLineDeletion(
            fileURL: task.sourceFileURL,
            lineNumber: task.sourceLineNumber,
            expectedLineHash: task.sourceLineHash,
            expectedModificationDate: task.sourceFileModificationDate
        )

        persistDeletion(deletion, failureMessage: "Unable to delete task")
    }

    func moveTask(_ task: TaskItem, toProject projectTitle: String) {
        guard let state else { return }
        guard let currentTask = state.task(for: task.id) else { return }
        let normalizedProject = projectTitle.normalizedWhitespace()
        guard !normalizedProject.isEmpty, normalizedProject != currentTask.projectTitle else { return }
        guard let resolvedURL = taskTargetURL(for: normalizedProject, state: state) else { return }

        let tasksByID = Dictionary(uniqueKeysWithValues: state.currentTasks.map { ($0.id, $0) })
        let subtree = taskSubtree(rootedAt: currentTask, tasksByID: tasksByID)
            .sorted { $0.sourceLineNumber < $1.sourceLineNumber }
        guard !subtree.isEmpty,
              subtree.allSatisfy({
                  $0.sourceFileURL.standardizedFileURL == currentTask.sourceFileURL.standardizedFileURL
              })
        else { return }

        let rootIndentation = indentationColumns(in: currentTask.rawLine)
        let movedLines = subtree.map { outdenting($0.rawLine, by: rootIndentation) }
        let deletions = subtree.map {
            ConflictSafeLineDeletion(
                fileURL: $0.sourceFileURL,
                lineNumber: $0.sourceLineNumber,
                expectedLineHash: $0.sourceLineHash,
                expectedModificationDate: $0.sourceFileModificationDate
            )
        }

        Task(priority: .background) { @MainActor in
            do {
                let result = try await worker.applyTaskTransaction(
                    mutations: [],
                    appends: [TaskLedgerBatchAppend(fileURL: resolvedURL, lines: movedLines)],
                    deletions: deletions
                )
                guard result == .success else {
                    state.emitBanner("Unable to move task — source changed outside Next")
                    state.reloadVaultContents()
                    return
                }
                state.ensureSessionProjectRoute(title: normalizedProject, tasksURL: resolvedURL)
                do {
                    try await state.reconcilePersistedAppWrites(
                        at: [currentTask.sourceFileURL, resolvedURL]
                    )
                } catch {
                    state.emitBanner("Task was moved, but persistence metadata could not be refreshed")
                }
                widgetCoordinator.refresh(state: state)
            } catch {
                state.emitBanner("Unable to move task — vault was not changed")
                state.reloadVaultContents()
            }
        }
    }

    func assignDate(_ task: TaskItem, date: String) {
        guard let task = state?.task(for: task.id) else {
            state?.emitBanner("Unable to assign date — task is no longer available")
            return
        }
        var updatedLine = parser.removingToken(named: "rolled", in: task.rawLine)
        updatedLine = parser.removingToken(named: "time", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "status", value: "active", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "date", value: date, in: updatedLine)
        do {
            updatedLine = try parser.settingCompletion(false, status: .active, in: updatedLine)
        } catch {
            state?.emitBanner("Unable to assign date — Markdown checkbox is malformed")
            return
        }
        guard let parsedTask = parsedCompletionTask(
            from: updatedLine,
            matching: task,
            expectedCompletion: false
        ) else {
            state?.emitBanner("Unable to assign date — checkbox state could not be validated")
            return
        }
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: parsedTask.isCompletedCheckbox,
            explicitStatus: parsedTask.explicitStatus,
            effectiveStatus: parsedTask.effectiveStatus,
            scheduledDate: parsedTask.scheduledDate,
            scheduledTimeWindow: parsedTask.scheduledTimeWindow,
            scheduledTimeBlock: parsedTask.scheduledTimeBlock,
            rolledCount: parsedTask.rolledCount,
            isRolled: parsedTask.isRolled,
            preservesSourceFormatting: true
        )
    }

    func createTask(
        description: String,
        projectTitle: String?,
        scheduledDate: String?,
        scheduledTimeWindow: String?
    ) {
        guard let state, let generalTasksURL = state.currentGeneralTasksURL else { return }
        let normalizedDescription = description.normalizedWhitespace()
        guard !normalizedDescription.isEmpty else { return }

        let targetURL = taskTargetURL(for: projectTitle, state: state) ?? generalTasksURL
        let destination: TaskDestination = {
            guard let projectTitle,
                  projectTitle.caseInsensitiveCompare("General") != .orderedSame
            else { return .inbox }
            return .project(projectTitle)
        }()

        Task(priority: .background) { @MainActor in
            do {
                if let projectTitle,
                   projectTitle.caseInsensitiveCompare("General") != .orderedSame,
                   exactProjectRoute(named: projectTitle, routes: state.currentTaskRoutes) == nil {
                    try await worker.createProjectFiles(named: projectTitle)
                }
                let taskWriter = NextCore.TaskWriter(
                    ledger: VaultTaskLedgerAdapter(worker: worker, targetURL: targetURL)
                )
                _ = try await taskWriter.createTask(
                    title: normalizedDescription,
                    destination: destination,
                    scheduledDate: scheduledDate,
                    scheduledTimeWindow: scheduledTimeWindow
                )
                if let projectTitle,
                   projectTitle.caseInsensitiveCompare("General") != .orderedSame {
                    state.ensureSessionProjectRoute(title: projectTitle, tasksURL: targetURL)
                }
                try await state.reconcilePersistedAppWrites(at: [targetURL])
                widgetCoordinator.refresh(state: state)
            } catch {
                state.emitBanner("Unable to add task")
            }
        }
    }

    func appendAIContext(_ text: String, matching prompt: String) {
        guard let state else { return }
        guard let route = bestProjectMatch(for: prompt + " " + text, routes: state.currentTaskRoutes)?.route else { return }
        guard let noteURL = noteURL(for: route) else { return }

        let sanitizedText = text.normalizedWhitespace()
        let sectionHeader = "## AI Context"

        Task(priority: .background) { @MainActor in
            do {
                try await worker.ensureFileExists(at: noteURL)
                let existingContents = try await worker.readContents(of: noteURL)

                if !existingContents.contains(sectionHeader) {
                    _ = try await worker.appendLine(sectionHeader, to: noteURL, expectedModificationDate: nil)
                }

                _ = try await worker.appendLine("- \(sanitizedText)", to: noteURL, expectedModificationDate: nil)
            } catch {
                state.emitBanner("Unable to append AI context")
            }
        }
    }

    func injectApprovedTask(_ line: String, matching prompt: String, preferredProjectTitle: String?) {
        guard let state, let generalTasksURL = state.currentGeneralTasksURL else { return }

        let preferredRoute = preferredProjectTitle.flatMap { exactProjectRoute(named: $0, routes: state.currentTaskRoutes) }
        let routedMatch = preferredRoute.map { ProjectRouteMatch(route: $0, confidence: 1) } ?? bestProjectMatch(for: prompt, routes: state.currentTaskRoutes)
        let targetURL: URL

        if let routedMatch, routedMatch.confidence >= 0.90, let tasksURL = routedMatch.route.tasksURL {
            targetURL = tasksURL
        } else {
            targetURL = generalTasksURL
        }

        let title = TaskRequestTitleExtractor.title(from: prompt, suggestedTitle: line.displayLineWithoutMetadata)
        let sanitizedLine = parser.sanitizedCheckboxLine(
            from: TaskRequestTitleExtractor.taskLine(title: title, preservingMetadataFrom: line)
        ) ?? TaskRequestTitleExtractor.taskLine(title: title, preservingMetadataFrom: line)
        let deduplicatedLine = sanitizedLine.taskLineWithoutStableID
        let deduplicationKey = "\(targetURL.path.lowercased())|\(deduplicatedLine.lowercased())"

        guard !pendingAIInjectionKeys.contains(deduplicationKey) else { return }
        guard !state.currentTasks.contains(where: {
            $0.sourceFileURL == targetURL &&
                $0.rawLine.taskLineWithoutStableID.caseInsensitiveCompare(deduplicatedLine) == .orderedSame
        }) else { return }
        pendingAIInjectionKeys.insert(deduplicationKey)

        Task(priority: .background) { @MainActor in
            do {
                try await worker.ensureFileExists(at: targetURL)
                let existingContents = try await worker.readContents(of: targetURL)
                let alreadyPersisted = existingContents
                    .components(separatedBy: .newlines)
                    .contains { existingLine in
                        existingLine.taskLineWithoutStableID.caseInsensitiveCompare(deduplicatedLine) == .orderedSame
                    }

                if alreadyPersisted {
                    pendingAIInjectionKeys.remove(deduplicationKey)
                    try await state.reconcilePersistedAppWrites(at: [targetURL])
                    return
                }

                // Pass nil so we don't race against iCloud between ensureFileExists and appendLine
                let result = try await worker.appendLine(sanitizedLine, to: targetURL, expectedModificationDate: nil)
                switch result {
                case .success:
                    pendingAIInjectionKeys.remove(deduplicationKey)
                    try await state.reconcilePersistedAppWrites(at: [targetURL])
                case .conflict:
                    pendingAIInjectionKeys.remove(deduplicationKey)
                    state.emitBanner("File updated via iCloud — layout refreshed")
                    state.reloadVaultContents()
                }
            } catch {
                pendingAIInjectionKeys.remove(deduplicationKey)
                state.emitBanner("Unable to inject task")
            }
        }
    }

    func injectTasks(_ linesByProject: [String: [String]]) async throws {
        guard let state else {
            throw TaskInjectionError.workspaceUnavailable
        }

        var appends: [TaskLedgerBatchAppend] = []
        for project in linesByProject.keys.sorted(by: {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }) {
            guard let targetURL = taskTargetURL(for: project, state: state) else {
                throw TaskInjectionError.missingTarget(project)
            }
            guard let lines = linesByProject[project] else { continue }

            var sanitizedLines: [String] = []
            for line in lines {
                guard let sanitizedLine = parser.sanitizedCheckboxLine(from: line) else {
                    throw TaskInjectionError.invalidTaskLine(line)
                }
                sanitizedLines.append(sanitizedLine)
            }
            if !sanitizedLines.isEmpty {
                appends.append(TaskLedgerBatchAppend(fileURL: targetURL, lines: sanitizedLines))
            }
        }

        guard !appends.isEmpty else {
            throw TaskInjectionError.emptyBatch
        }

        try await worker.appendTaskLinesAtomically(appends)
        try await state.reconcilePersistedAppWrites(at: Set(appends.map(\.fileURL)))
        widgetCoordinator.refresh(state: state)
    }

    private func applyOptimisticLineMutation(
        for task: TaskItem,
        updatedLine: String,
        isCompletedCheckbox: Bool,
        explicitStatus: TaskLifecycleStatus?,
        effectiveStatus: TaskLifecycleStatus,
        scheduledDate: String?,
        scheduledTimeWindow: String?,
        scheduledTimeBlock: TimeIntervalBlock?,
        rolledCount: Int?,
        isRolled: Bool,
        priority: TaskPriority?? = nil,
        estimate: TimeInterval?? = nil,
        preservesSourceFormatting: Bool = false,
        completionInteractionID: TaskItem.ID? = nil,
        persistsMutation: Bool = true
    ) {
        guard let state, let existingTask = state.task(for: task.id) else {
            finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil)
            return
        }

        if persistsMutation {
            state.pushTransaction(for: [task.id])
        }

        let persistedLine = preservesSourceFormatting ? updatedLine : updatedLine.normalizedTaskLine
        let updatedTask = TaskItem(
            id: existingTask.id,
            stableID: existingTask.stableID,
            rawLine: persistedLine,
            displayDescription: persistedLine.displayLineWithoutMetadata,
            projectTitle: existingTask.projectTitle,
            sourceFileURL: existingTask.sourceFileURL,
            sourceLineNumber: existingTask.sourceLineNumber,
            sourceLineHash: persistedLine.sha256Digest,
            sourceFileModificationDate: existingTask.sourceFileModificationDate,
            isCompletedCheckbox: isCompletedCheckbox,
            explicitStatus: explicitStatus,
            effectiveStatus: effectiveStatus,
            scheduledDate: scheduledDate,
            scheduledTimeWindow: scheduledTimeWindow,
            scheduledTimeBlock: scheduledTimeBlock,
            rolledCount: rolledCount,
            isRolled: isRolled,
            priority: priority ?? existingTask.priority,
            estimate: estimate ?? existingTask.estimate,
            warnings: [],
            isGeneralTask: existingTask.isGeneralTask,
            recurrence: existingTask.recurrence,
            tags: existingTask.tags,
            links: existingTask.links,
            deadline: existingTask.deadline,
            timeZoneIdentifier: existingTask.timeZoneIdentifier,
            recurrenceAnchor: existingTask.recurrenceAnchor,
            completedAt: existingTask.completedAt
        )

        var updatedTasks = state.currentTasks
        guard let taskIndex = updatedTasks.firstIndex(where: { $0.id == existingTask.id }) else {
            finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil)
            return
        }
        updatedTasks[taskIndex] = updatedTask
        state.applyOptimisticTasks(updatedTasks)

        guard persistsMutation else { return }

        let mutation = ConflictSafeLineMutation(
            fileURL: existingTask.sourceFileURL,
            lineNumber: existingTask.sourceLineNumber,
            expectedLineHash: existingTask.sourceLineHash,
            expectedModificationDate: existingTask.sourceFileModificationDate,
            updatedLine: persistedLine
        )

        persistMutation(
            mutation,
            failureMessage: "Unable to update task line",
            completionInteractionID: completionInteractionID
        )
    }

    private func parsedCompletionTask(
        from rawLine: String,
        matching task: TaskItem,
        expectedCompletion: Bool
    ) -> TaskItem? {
        guard let parsedTask = parser.parseTaskLine(
            rawLine: rawLine,
            fileURL: task.sourceFileURL,
            lineNumber: task.sourceLineNumber,
            fileModificationDate: task.sourceFileModificationDate,
            projectTitle: task.projectTitle,
            isGeneralTask: task.isGeneralTask
        ) else {
            return nil
        }
        guard
            parsedTask.id == task.id,
            parsedTask.isCompleted == expectedCompletion,
            (parsedTask.effectiveStatus == .completed) == expectedCompletion
        else {
            return nil
        }
        return parsedTask
    }

    func applyBatch(_ requests: [BatchTaskMutationRequest]) {
        guard let state else { return }
        Task(priority: .background) { @MainActor in
            do {
                if try await self.applyBatchAndWait(requests) == .conflict {
                    state.emitBanner("Batch update conflict detected — vault was not changed")
                }
            } catch {
                state.emitBanner("Unable to apply batch updates")
            }
        }
    }

    func applyBatchAndWait(_ requests: [BatchTaskMutationRequest]) async throws -> ConflictSafeWriteResult {
        guard let state else { return .conflict }
        guard !requests.isEmpty else { return .success }

        var updatedTasks = state.currentTasks
        var mutationsToPersist: [ConflictSafeLineMutation] = []

        for request in requests {
            guard let existingTask = state.task(for: request.task.id) else {
                return .conflict
            }
            let changesCompletion =
                request.isCompletedCheckbox != existingTask.isCompletedCheckbox
                || (request.effectiveStatus == .completed) != (existingTask.effectiveStatus == .completed)
            let persistedLine: String
            if changesCompletion {
                let requestedStatus = request.explicitStatus ?? request.effectiveStatus
                guard
                    request.isCompletedCheckbox == (request.effectiveStatus == .completed),
                    request.isCompletedCheckbox == (requestedStatus == .completed)
                else {
                    throw MarkdownCheckboxMutationError.completionInvariantFailed
                }
                persistedLine = try parser.settingCompletion(
                    request.isCompletedCheckbox,
                    status: requestedStatus,
                    in: request.updatedLine
                )
            } else {
                persistedLine = request.updatedLine.normalizedTaskLine
            }
            let updatedTask = TaskItem(
                id: existingTask.id,
                stableID: existingTask.stableID,
                rawLine: persistedLine,
                displayDescription: persistedLine.displayLineWithoutMetadata,
                projectTitle: existingTask.projectTitle,
                sourceFileURL: existingTask.sourceFileURL,
                sourceLineNumber: existingTask.sourceLineNumber,
                sourceLineHash: persistedLine.sha256Digest,
                sourceFileModificationDate: existingTask.sourceFileModificationDate,
                isCompletedCheckbox: request.isCompletedCheckbox,
                explicitStatus: request.explicitStatus,
                effectiveStatus: request.effectiveStatus,
                scheduledDate: request.scheduledDate,
                scheduledTimeWindow: request.scheduledTimeWindow,
                scheduledTimeBlock: request.scheduledTimeBlock,
                rolledCount: request.rolledCount,
                isRolled: request.isRolled,
                priority: request.priority ?? existingTask.priority,
                estimate: request.estimate ?? existingTask.estimate,
                spent: request.spent ?? existingTask.spent,
                warnings: [],
                isGeneralTask: existingTask.isGeneralTask,
                recurrence: existingTask.recurrence,
                tags: existingTask.tags,
                links: existingTask.links,
                deadline: existingTask.deadline,
                timeZoneIdentifier: existingTask.timeZoneIdentifier,
                recurrenceAnchor: existingTask.recurrenceAnchor,
                completedAt: existingTask.completedAt
            )
            guard let taskIndex = updatedTasks.firstIndex(where: { $0.id == existingTask.id }) else {
                return .conflict
            }
            updatedTasks[taskIndex] = updatedTask
            mutationsToPersist.append(
                ConflictSafeLineMutation(
                    fileURL: existingTask.sourceFileURL,
                    lineNumber: existingTask.sourceLineNumber,
                    expectedLineHash: existingTask.sourceLineHash,
                    expectedModificationDate: existingTask.sourceFileModificationDate,
                    updatedLine: persistedLine
                )
            )
        }

        state.pushTransaction(for: requests.map(\.task.id))
        do {
            let result = try await worker.writeMutationsAtomically(mutationsToPersist)
            guard result == .success else {
                state.revertLatestTransaction(dueTo: NSError(domain: "BatchMutation", code: 1))
                state.reloadVaultContents()
                return .conflict
            }
            state.pruneTransactionStack()
            state.applyOptimisticTasks(updatedTasks)
            do {
                try await state.reconcilePersistedAppWrites(
                    at: Set(mutationsToPersist.map(\.fileURL))
                )
            } catch {
                state.emitBanner("Changes were saved, but persistence metadata could not be refreshed")
            }
            widgetCoordinator.refresh(state: state)
            return .success
        } catch {
            state.revertLatestTransaction(dueTo: error)
            state.reloadVaultContents()
            throw error
        }
    }

    private func persistMutation(
        _ mutation: ConflictSafeLineMutation,
        failureMessage: String,
        completionInteractionID: TaskItem.ID? = nil
    ) {
        Task(priority: .background) { @MainActor in
            defer { finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil) }
            do {
                let result = try await worker.writeMutation(mutation: mutation)
                await handleWriteResult(result, affectedURLs: [mutation.fileURL])
            } catch {
                state?.emitBanner(failureMessage)
                state?.revertLatestTransaction(dueTo: error)
                state?.reloadVaultContents()
            }
        }
    }

    private func finishCompletionInteraction(for taskID: TaskItem.ID?, when shouldFinish: Bool) {
        guard shouldFinish, let taskID else { return }
        pendingCompletionTaskIDs.remove(taskID)
        guard let desiredState = queuedCompletionStates.removeValue(forKey: taskID),
              let task = state?.task(for: taskID),
              task.isCompleted != desiredState
        else { return }

        pendingCompletionTaskIDs.insert(taskID)
        setTaskCompletion(
            task,
            isCompleted: desiredState,
            isCompletionInteraction: true
        )
    }

    private func estimateToken(for estimate: TimeInterval) -> String? {
        guard estimate.isFinite, estimate > 0 else { return nil }
        let wholeSeconds = Int(estimate.rounded())
        guard TimeInterval(wholeSeconds) == estimate, wholeSeconds.isMultiple(of: 60) else { return nil }
        let totalMinutes = wholeSeconds / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0, minutes > 0 { return "\(hours)h\(minutes)m" }
        if hours > 0 { return "\(hours)h" }
        return "\(minutes)m"
    }

    private func persistDeletion(_ deletion: ConflictSafeLineDeletion, failureMessage: String) {
        Task(priority: .background) { @MainActor in
            do {
                let result = try await worker.deleteLine(deletion: deletion)
                await handleWriteResult(result, affectedURLs: [deletion.fileURL])
            } catch {
                state?.emitBanner(failureMessage)
                state?.revertLatestTransaction(dueTo: error)
                state?.reloadVaultContents()
            }
        }
    }

    private func handleWriteResult(
        _ result: ConflictSafeWriteResult,
        affectedURLs: Set<URL>
    ) async {
        guard let state else { return }
        switch result {
        case .success:
            state.pruneTransactionStack()
            do {
                try await state.reconcilePersistedAppWrites(at: affectedURLs)
            } catch {
                state.emitBanner("Changes were saved, but persistence metadata could not be refreshed")
            }
            widgetCoordinator.refresh(state: state)
        case .conflict:
            state.emitBanner("File updated via iCloud — layout refreshed")
            state.revertLatestTransaction(dueTo: NSError(domain: "WorkspaceStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Conflict detected"]))
            state.reloadVaultContents()
        }
    }

    private func taskTargetURL(for projectTitle: String?, state: WorkspaceStateApplying) -> URL? {
        guard let generalTasksURL = state.currentGeneralTasksURL else { return nil }
        guard let projectTitle, projectTitle != "General" else { return generalTasksURL }
        guard let rootFolderURL = state.currentRootFolderURL else { return generalTasksURL }

        if let existingTasksURL = exactProjectRoute(named: projectTitle, routes: state.currentTaskRoutes)?.tasksURL {
            return existingTasksURL
        }

        return rootFolderURL
            .appendingPathComponent("01_Projects", isDirectory: true)
            .appendingPathComponent("\(projectTitle).tasks.md")
    }

    private func bestProjectMatch(for text: String, routes: [ProjectVaultRoute]) -> ProjectRouteMatch? {
        let textTokens = normalizedTokens(from: text)

        return routes
            .map { route in
                let projectTokens = normalizedTokens(from: route.title)
                guard !projectTokens.isEmpty else {
                    return ProjectRouteMatch(route: route, confidence: 0)
                }

                let overlap = textTokens.intersection(projectTokens)
                let confidence = Double(overlap.count) / Double(projectTokens.count)
                return ProjectRouteMatch(route: route, confidence: confidence)
            }
            .max { lhs, rhs in
                if lhs.confidence == rhs.confidence {
                    return lhs.route.title > rhs.route.title
                }
                return lhs.confidence < rhs.confidence
            }
    }

    private func exactProjectRoute(named title: String, routes: [ProjectVaultRoute]) -> ProjectVaultRoute? {
        routes.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    private func noteURL(for route: ProjectVaultRoute) -> URL? {
        if let noteURL = route.noteURL {
            return noteURL
        }

        guard let tasksURL = route.tasksURL else { return nil }
        return tasksURL.deletingLastPathComponent().appendingPathComponent("\(route.title).md")
    }

    private func normalizedTokens(from text: String) -> Set<String> {
        Set(
            text
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        )
    }

    func updateProjectColor(for projectTitle: String, to newPalette: ProjectPalette) {
        guard let state, let rootURL = state.currentRootFolderURL else { return }

        let noteURL = rootURL
            .appendingPathComponent("01_Projects", isDirectory: true)
            .appendingPathComponent("\(projectTitle).md")

        ProjectAccentCatalog.shared.setPalette(newPalette, for: projectTitle)
        (state as? WorkspaceStore)?.objectWillChange.send()

        let worker = self.worker
        Task(priority: .background) {
            do {
                // Ensure the project note file and its parent directory exist via
                // NSFileCoordinator (avoids uncoordinated FileManager.createDirectory race)
                try await worker.ensureFileExists(at: noteURL)
                var contents = ""
                let fileExists = FileManager.default.fileExists(atPath: noteURL.path)
                if fileExists {
                    contents = try await worker.readContents(of: noteURL)
                }

                // Keep unrecognised YAML and the original line-ending convention
                // byte-for-byte where possible. This is the only frontmatter
                // mutation path and the coordinated writer performs the conflict
                // check immediately before the write.
                let updatedContents = ProjectFrontmatterParser().mutating(
                    contents: contents,
                    updates: [
                        "title": "\"\(projectTitle)\"",
                        "color": "\"\(newPalette.rawValue)\""
                    ]
                )

                if case .conflict = try await worker.overwriteFile(
                    at: noteURL,
                    with: updatedContents,
                    expectedContents: contents
                ) {
                    await MainActor.run {
                        state.emitBanner("Project note changed outside Next — color update was not applied")
                        state.reloadVaultContents()
                    }
                    return
                }

                await MainActor.run {
                    ProjectAccentCatalog.shared.setPalette(newPalette, for: projectTitle)
                }
            } catch {
                await MainActor.run {
                    state.emitBanner("Unable to update project color")
                }
            }
        }
    }

    func updateTaskProperties(for block: ScheduleBlock, newDescription: String, newDate: String?, newInterval: TimeIntervalBlock?) {
        guard let state, let task = state.task(for: block.id) else { return }

        var line = task.rawLine

        let normalizedDescription = newDescription.normalizedWhitespace()
        if !normalizedDescription.isEmpty {
            let matches = MarkdownTaskParser.metadataRegex.matches(
                in: line,
                options: [],
                range: line.nsRange
            )
            let metadataTokens = matches.map { result -> String in
                guard let range = Range(result.range, in: line) else { return "" }
                return String(line[range])
            }.filter { !$0.isEmpty }

            let checkbox = task.isCompletedCheckbox ? "- [x]" : "- [ ]"
            line = "\(checkbox) \(normalizedDescription)"
            for token in metadataTokens {
                line += " \(token)"
            }
        }

        line = parser.removingToken(named: "rolled", in: line)
        line = parser.removingToken(named: "date", in: line)
        if let newDate = newDate, !newDate.isEmpty {
            line = parser.upsertingToken(named: "date", value: newDate, in: line)
        }

        line = parser.removingToken(named: "time", in: line)
        if let newInterval = newInterval {
            line = parser.upsertingToken(named: "time", value: newInterval.rawValue, in: line)
        }

        line = parser.removingToken(named: "status", in: line)
        let explicitStatus: TaskLifecycleStatus?
        let effectiveStatus: TaskLifecycleStatus
        if task.isCompleted {
            line = parser.upsertingToken(named: "status", value: "completed", in: line)
            explicitStatus = .completed
            effectiveStatus = .completed
        } else if newInterval != nil && newDate != nil && !newDate!.isEmpty {
            line = parser.upsertingToken(named: "status", value: "scheduled", in: line)
            explicitStatus = .scheduled
            effectiveStatus = .scheduled
        } else {
            line = parser.upsertingToken(named: "status", value: "active", in: line)
            explicitStatus = .active
            effectiveStatus = .active
        }

        applyOptimisticLineMutation(
            for: task,
            updatedLine: line,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: explicitStatus,
            effectiveStatus: effectiveStatus,
            scheduledDate: newDate,
            scheduledTimeWindow: newInterval?.rawValue,
            scheduledTimeBlock: newInterval,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled
        )
    }

    func removeTaskTiming(for block: ScheduleBlock) {
        guard let state, let task = state.task(for: block.id) else { return }
        var updatedLine = parser.removingToken(named: "time", in: task.rawLine)
        updatedLine = parser.removingToken(named: "status", in: updatedLine)
        
        let explicitStatus: TaskLifecycleStatus?
        let effectiveStatus: TaskLifecycleStatus
        if task.isCompleted {
            updatedLine = parser.upsertingToken(named: "status", value: "completed", in: updatedLine)
            explicitStatus = .completed
            effectiveStatus = .completed
        } else {
            updatedLine = parser.upsertingToken(named: "status", value: "active", in: updatedLine)
            explicitStatus = .active
            effectiveStatus = .active
        }

        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: explicitStatus,
            effectiveStatus: effectiveStatus,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: nil,
            scheduledTimeBlock: nil,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled
        )
    }

    func reorderTasks(in group: ProjectTaskGroup, fromOffsets: IndexSet, toOffset: Int) {
        guard let state, !group.tasks.isEmpty,
              fromOffsets.allSatisfy({ group.tasks.indices.contains($0) }),
              (0...group.tasks.count).contains(toOffset),
              let fileURL = group.tasks.first?.sourceFileURL else { return }

        let sourceIDs = Set(fromOffsets.map { group.tasks[$0].id })
        let destinationID = toOffset < group.tasks.count ? group.tasks[toOffset].id : nil
        let fileTasks = state.currentTasks
            .filter { $0.sourceFileURL.standardizedFileURL == fileURL.standardizedFileURL }
            .sorted { $0.sourceLineNumber < $1.sourceLineNumber }
        let units = subtreeUnits(from: fileTasks)
        let selectedUnitIndexes = Set(units.indices.filter { index in
            units[index].contains { sourceIDs.contains($0.id) }
        })
        guard !selectedUnitIndexes.isEmpty else { return }

        let movingUnits = units.enumerated().compactMap { selectedUnitIndexes.contains($0.offset) ? $0.element : nil }
        var remainingUnits = units.enumerated().compactMap { selectedUnitIndexes.contains($0.offset) ? nil : $0.element }
        let insertionIndex: Int
        if let destinationID,
           let index = remainingUnits.firstIndex(where: { $0.contains(where: { $0.id == destinationID }) }) {
            insertionIndex = index
        } else {
            insertionIndex = remainingUnits.count
        }
        remainingUnits.insert(contentsOf: movingUnits, at: insertionIndex)
        let reordered = remainingUnits.flatMap { $0 }
        guard reordered.count == fileTasks.count else { return }

        state.pushTransaction(for: fileTasks.map(\.id))
        Task(priority: .background) { @MainActor in
            do {
                let mutations = zip(fileTasks, reordered).map { original, replacement in
                    ConflictSafeLineMutation(
                        fileURL: fileURL,
                        lineNumber: original.sourceLineNumber,
                        expectedLineHash: original.sourceLineHash,
                        expectedModificationDate: original.sourceFileModificationDate,
                        updatedLine: replacement.rawLine
                    )
                }
                if case .conflict = try await worker.writeMutationsAtomically(mutations) {
                    state.emitBanner("Reorder conflict detected — reloading...")
                    state.revertLatestTransaction(dueTo: NSError(domain: "WriteConflict", code: 0))
                    state.reloadVaultContents()
                    return
                }

                state.pruneTransactionStack()
                do {
                    try await state.reconcilePersistedAppWrites(at: [fileURL])
                } catch {
                    state.emitBanner("Task order was saved, but persistence metadata could not be refreshed")
                }
                widgetCoordinator.refresh(state: state)
            } catch {
                state.emitBanner("Unable to save task order")
                state.revertLatestTransaction(dueTo: error)
                state.reloadVaultContents()
            }
        }
    }

    /// Builds contiguous root-and-descendant units. Reordering a child moves
    /// its whole root subtree, preventing a drag gesture from orphaning it.
    private func subtreeUnits(from tasks: [TaskItem]) -> [[TaskItem]] {
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let roots = tasks.filter { $0.parentID == nil || byID[$0.parentID ?? ""] == nil }
        func descendants(of task: TaskItem) -> [TaskItem] {
            [task] + task.subtaskIDs.flatMap { id in
                byID[id].map(descendants(of:)) ?? []
            }
        }
        return roots.map(descendants(of:))
    }

    private func taskSubtree(rootedAt task: TaskItem, tasksByID: [String: TaskItem]) -> [TaskItem] {
        [task] + task.subtaskIDs.flatMap { id in
            tasksByID[id].map { taskSubtree(rootedAt: $0, tasksByID: tasksByID) } ?? []
        }
    }

    private func indentationColumns(in line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }
            .reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private func outdenting(_ line: String, by columns: Int) -> String {
        guard columns > 0 else { return line }
        var removedColumns = 0
        var index = line.startIndex
        while index < line.endIndex, removedColumns < columns {
            let character = line[index]
            guard character == " " || character == "\t" else { break }
            removedColumns += character == "\t" ? 4 : 1
            index = line.index(after: index)
        }
        return String(line[index...])
    }


    /// Detects whether the file uses CRLF or LF line endings so that
    /// string-manipulated writes don't silently convert the line ending style.
    private func lineSeparator(in contents: String) -> String {
        contents.contains("\r\n") ? "\r\n" : "\n"
    }

    private func completeRecurringTask(_ task: TaskItem, completionInteractionID: TaskItem.ID? = nil) {
        guard let recurrence = task.recurrence else {
            finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil)
            return
        }

        var calendar = Calendar(identifier: .gregorian)
        let recurrenceTimeZone = task.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? TimeZone.current
        calendar.timeZone = recurrenceTimeZone
        let isoFormatter = DateFormatter()
        isoFormatter.calendar = calendar
        isoFormatter.locale = Locale(identifier: "en_US_POSIX")
        isoFormatter.timeZone = recurrenceTimeZone
        isoFormatter.dateFormat = "yyyy-MM-dd"

        let baseDateStr = task.recurrenceAnchor == .completion
            ? isoFormatter.string(from: .now)
            : (task.scheduledDate ?? isoFormatter.string(from: .now))
        guard let baseDate = isoFormatter.date(from: baseDateStr) else {
            finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil)
            return
        }

        let nextDate: Date?
        switch recurrence {
        case .daily:
            nextDate = calendar.date(byAdding: .day, value: 1, to: baseDate)
        case .weekly:
            nextDate = calendar.date(byAdding: .day, value: 7, to: baseDate)
        case .monthly:
            nextDate = calendar.date(byAdding: .month, value: 1, to: baseDate)
        case .yearly:
            nextDate = calendar.date(byAdding: .year, value: 1, to: baseDate)
        }

        guard let nextDate = nextDate else {
            finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil)
            return
        }
        let nextDateStr = isoFormatter.string(from: nextDate)

        let completedLine: String
        var newLine: String
        do {
            completedLine = try parser.settingCompletion(true, in: task.rawLine)
            newLine = try parser.settingCompletion(false, in: task.rawLine)
        } catch {
            state?.emitBanner("Unable to complete recurring task — Markdown checkbox is malformed")
            finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil)
            return
        }
        var completedLineWithTimestamp = completedLine
        completedLineWithTimestamp = parser.upsertingTokenPreservingFormatting(
            named: "completed-at",
            value: ISO8601DateFormatter().string(from: Date()),
            in: completedLineWithTimestamp
        )

        newLine = parser.upsertingToken(named: "date", value: nextDateStr, in: newLine)
        newLine = parser.upsertingToken(named: "repeat", value: recurrence.rawValue, in: newLine)
        newLine = parser.removingToken(named: "rolled", in: newLine)
        newLine = parser.removingToken(named: "completed-at", in: newLine)
        newLine = newLine.replacingOccurrences(
            of: #"\s+\^[A-Za-z0-9_-]+$"#,
            with: "",
            options: .regularExpression
        )
        newLine = parser.sanitizedTaskLine(from: newLine, stableID: UUID().uuidString.lowercased()) ?? newLine

        let targetURL = (state as? WorkspaceStore)?.projectRoutes.first(where: { $0.title == task.projectTitle })?.tasksURL
            ?? (state as? WorkspaceStore)?.currentGeneralTasksURL
            ?? task.sourceFileURL

        let mutation = ConflictSafeLineMutation(
            fileURL: task.sourceFileURL,
            lineNumber: task.sourceLineNumber,
            expectedLineHash: task.sourceLineHash,
            expectedModificationDate: task.sourceFileModificationDate,
            updatedLine: completedLineWithTimestamp
        )
        let batchAppend = TaskLedgerBatchAppend(fileURL: targetURL, lines: [newLine])
        let worker = self.worker
        state?.pushTransaction(for: [task.id])

        Task(priority: .background) { @MainActor in
            defer { self.finishCompletionInteraction(for: completionInteractionID, when: completionInteractionID != nil) }
            do {
                let result = try await worker.applyTaskTransaction(
                    mutations: [mutation],
                    appends: [batchAppend]
                )
                switch result {
                case .success:
                    self.state?.pruneTransactionStack()
                    do {
                        try await self.state?.reconcilePersistedAppWrites(
                            at: [task.sourceFileURL, targetURL]
                        )
                    } catch {
                        self.state?.emitBanner("Recurring task was saved, but persistence metadata could not be refreshed")
                    }
                case .conflict:
                    self.state?.emitBanner("Recurring task changed outside Next — nothing was written")
                    self.state?.revertLatestTransaction(dueTo: NSError(domain: "RecurringTask", code: 1))
                    self.state?.reloadVaultContents()
                }
            } catch {
                self.state?.emitBanner("Unable to complete recurring task — nothing was changed")
                self.state?.revertLatestTransaction(dueTo: error)
                self.state?.reloadVaultContents()
            }
        }
    }
}
