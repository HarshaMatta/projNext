import Combine
import Foundation
import SwiftUI
import WidgetKit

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
final class TaskMutationService: TaskMutating {
    static var shared: TaskMutationService!

    private weak var state: (any WorkspaceStateApplying)?
    private let parser: any MarkdownTaskParsing
    private let worker: any VaultWorkering
    private var pendingAIInjectionKeys: Set<String> = []

    init(
        state: any WorkspaceStateApplying,
        parser: any MarkdownTaskParsing = MarkdownTaskParser(),
        worker: any VaultWorkering
    ) {
        self.state = state
        self.parser = parser
        self.worker = worker
        Self.shared = self
    }

    func scheduleTask(_ task: TaskItem, on date: String, timeWindow: String) {
        var updatedLine = parser.removingToken(named: "rolled", in: task.rawLine)
        updatedLine = parser.upsertingToken(named: "status", value: "scheduled", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "date", value: date, in: updatedLine)
        updatedLine = parser.upsertingToken(named: "time", value: timeWindow, in: updatedLine)
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: false,
            explicitStatus: .scheduled,
            effectiveStatus: .scheduled,
            scheduledDate: date,
            scheduledTimeWindow: timeWindow,
            scheduledTimeBlock: TimeIntervalBlock(rawValue: timeWindow),
            rolledCount: nil,
            isRolled: false
        )
    }

    func completeTask(_ task: TaskItem) {
        var updatedLine = updateCheckbox(in: task.rawLine, completed: true)
        updatedLine = parser.upsertingToken(named: "status", value: "completed", in: updatedLine)
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: true,
            explicitStatus: .completed,
            effectiveStatus: .completed,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            scheduledTimeBlock: task.scheduledTimeBlock,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled
        )
        spawnRecurringInstanceIfNeeded(for: task)
    }

    func toggleTaskCompletion(_ task: TaskItem) {
        let shouldComplete = !(task.isCompletedCheckbox || task.effectiveStatus == .completed)
        var updatedLine = updateCheckbox(in: task.rawLine, completed: shouldComplete)
        updatedLine = parser.upsertingToken(named: "status", value: shouldComplete ? "completed" : "active", in: updatedLine)
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: shouldComplete,
            explicitStatus: shouldComplete ? .completed : .active,
            effectiveStatus: shouldComplete ? .completed : .active,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            scheduledTimeBlock: task.scheduledTimeBlock,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled
        )
        if shouldComplete {
            spawnRecurringInstanceIfNeeded(for: task)
        }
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

            if task.isCompletedCheckbox || task.effectiveStatus == .completed {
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
        if task.isCompletedCheckbox || task.effectiveStatus == .completed {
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
        let normalizedProject = projectTitle.normalizedWhitespace()
        guard !normalizedProject.isEmpty, normalizedProject != task.projectTitle else { return }
        guard let resolvedURL = taskTargetURL(for: normalizedProject, state: state) else { return }

        let updatedTask = TaskItem(
            id: task.stableID ?? "\(resolvedURL.path)#new",
            stableID: task.stableID,
            rawLine: task.rawLine,
            displayDescription: task.displayDescription,
            projectTitle: normalizedProject,
            sourceFileURL: resolvedURL,
            sourceLineNumber: 999999,
            sourceLineHash: task.sourceLineHash,
            sourceFileModificationDate: nil,
            isCompletedCheckbox: task.isCompletedCheckbox,
            explicitStatus: task.explicitStatus,
            effectiveStatus: task.effectiveStatus,
            scheduledDate: task.scheduledDate,
            scheduledTimeWindow: task.scheduledTimeWindow,
            scheduledTimeBlock: task.scheduledTimeBlock,
            rolledCount: task.rolledCount,
            isRolled: task.isRolled,
            priority: task.priority,
            estimate: task.estimate,
            warnings: [],
            isGeneralTask: normalizedProject == "General"
        )

        state.pushTransaction(for: [task.id, updatedTask.id])
        var updatedTasks = state.currentTasks
        guard let taskIndex = updatedTasks.firstIndex(where: { $0.id == task.id }) else { return }
        updatedTasks.remove(at: taskIndex)
        updatedTasks.append(updatedTask)
        state.applyOptimisticTasks(updatedTasks)

        let deletion = ConflictSafeLineDeletion(
            fileURL: task.sourceFileURL,
            lineNumber: task.sourceLineNumber,
            expectedLineHash: task.sourceLineHash,
            expectedModificationDate: task.sourceFileModificationDate
        )

        Task(priority: .background) { @MainActor in
            do {
                // Append-then-delete: if append fails we have not yet mutated the source file,
                // so the task is safe and we can simply revert the optimistic UI update.
                try await worker.ensureFileExists(at: resolvedURL)
                let appendResult = try await worker.appendLine(task.rawLine, to: resolvedURL, expectedModificationDate: nil)
                guard appendResult == .success else {
                    state.emitBanner("Unable to move task — destination write conflict")
                    state.revertLatestTransaction(dueTo: NSError(domain: "WriteConflict", code: 0))
                    return
                }

                let delResult = try await worker.deleteLine(deletion: deletion)
                handleWriteResult(delResult)
            } catch {
                state.emitBanner("Unable to move task")
                state.revertLatestTransaction(dueTo: error)
            }
        }
    }

    func assignDate(_ task: TaskItem, date: String) {
        var updatedLine = parser.removingToken(named: "rolled", in: task.rawLine)
        updatedLine = parser.removingToken(named: "time", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "status", value: "active", in: updatedLine)
        updatedLine = parser.upsertingToken(named: "date", value: date, in: updatedLine)
        applyOptimisticLineMutation(
            for: task,
            updatedLine: updatedLine,
            isCompletedCheckbox: false,
            explicitStatus: .active,
            effectiveStatus: .active,
            scheduledDate: date,
            scheduledTimeWindow: nil,
            scheduledTimeBlock: nil,
            rolledCount: nil,
            isRolled: false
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

        let baseLine = "- [ ] \(normalizedDescription)"
        var taskLine = parser.sanitizedCheckboxLine(from: baseLine) ?? "\(baseLine) [status: active]"
        if let scheduledDate, !scheduledDate.isEmpty {
            taskLine = parser.upsertingToken(named: "date", value: scheduledDate, in: taskLine)
        }
        if let scheduledTimeWindow, !scheduledTimeWindow.isEmpty {
            taskLine = parser.upsertingToken(named: "time", value: scheduledTimeWindow, in: taskLine)
        }
        if scheduledDate?.isEmpty == false, scheduledTimeWindow?.isEmpty == false {
            taskLine = parser.upsertingToken(named: "status", value: "scheduled", in: taskLine)
        }
        let targetURL = taskTargetURL(for: projectTitle, state: state) ?? generalTasksURL

        Task(priority: .background) { @MainActor in
            do {
                try await worker.ensureFileExists(at: targetURL)
                // Pass nil so we don't race against iCloud between ensureFileExists and appendLine
                let result = try await worker.appendLine(taskLine, to: targetURL, expectedModificationDate: nil)
                handleWriteResult(result)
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
                    state.reloadVaultContents()
                    return
                }

                // Pass nil so we don't race against iCloud between ensureFileExists and appendLine
                let result = try await worker.appendLine(sanitizedLine, to: targetURL, expectedModificationDate: nil)
                switch result {
                case .success:
                    pendingAIInjectionKeys.remove(deduplicationKey)
                    state.reloadVaultContents()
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
        state.reloadVaultContents()
        WidgetCenter.shared.reloadAllTimelines()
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
        estimate: TimeInterval?? = nil
    ) {
        guard let state, let existingTask = state.task(for: task.id) else { return }

        state.pushTransaction(for: [task.id])

        let normalizedLine = updatedLine.normalizedTaskLine
        let updatedTask = TaskItem(
            id: existingTask.id,
            stableID: existingTask.stableID,
            rawLine: normalizedLine,
            displayDescription: normalizedLine.displayLineWithoutMetadata,
            projectTitle: existingTask.projectTitle,
            sourceFileURL: existingTask.sourceFileURL,
            sourceLineNumber: existingTask.sourceLineNumber,
            sourceLineHash: existingTask.sourceLineHash,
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
            isGeneralTask: existingTask.isGeneralTask
        )

        var updatedTasks = state.currentTasks
        guard let taskIndex = updatedTasks.firstIndex(where: { $0.id == existingTask.id }) else { return }
        updatedTasks[taskIndex] = updatedTask
        state.applyOptimisticTasks(updatedTasks)

        let mutation = ConflictSafeLineMutation(
            fileURL: existingTask.sourceFileURL,
            lineNumber: existingTask.sourceLineNumber,
            expectedLineHash: existingTask.sourceLineHash,
            expectedModificationDate: existingTask.sourceFileModificationDate,
            updatedLine: normalizedLine
        )

        persistMutation(mutation, failureMessage: "Unable to update task line")
    }

    func applyBatch(_ requests: [BatchTaskMutationRequest]) {
        guard let state, !requests.isEmpty else { return }

        let taskIDs = requests.map(\.task.id)
        state.pushTransaction(for: taskIDs)

        var updatedTasks = state.currentTasks
        var mutationsToPersist: [ConflictSafeLineMutation] = []

        for req in requests {
            guard let existingTask = state.task(for: req.task.id) else { continue }
            let normalizedLine = req.updatedLine.normalizedTaskLine
            let updatedTask = TaskItem(
                id: existingTask.id,
                stableID: existingTask.stableID,
                rawLine: normalizedLine,
                displayDescription: normalizedLine.displayLineWithoutMetadata,
                projectTitle: existingTask.projectTitle,
                sourceFileURL: existingTask.sourceFileURL,
                sourceLineNumber: existingTask.sourceLineNumber,
                sourceLineHash: existingTask.sourceLineHash,
                sourceFileModificationDate: existingTask.sourceFileModificationDate,
                isCompletedCheckbox: req.isCompletedCheckbox,
                explicitStatus: req.explicitStatus,
                effectiveStatus: req.effectiveStatus,
                scheduledDate: req.scheduledDate,
                scheduledTimeWindow: req.scheduledTimeWindow,
                scheduledTimeBlock: req.scheduledTimeBlock,
                rolledCount: req.rolledCount,
                isRolled: req.isRolled,
                priority: req.priority ?? existingTask.priority,
                estimate: req.estimate ?? existingTask.estimate,
                warnings: [],
                isGeneralTask: existingTask.isGeneralTask
            )

            if let taskIndex = updatedTasks.firstIndex(where: { $0.id == existingTask.id }) {
                updatedTasks[taskIndex] = updatedTask
            }

            mutationsToPersist.append(
                ConflictSafeLineMutation(
                    fileURL: existingTask.sourceFileURL,
                    lineNumber: existingTask.sourceLineNumber,
                    expectedLineHash: existingTask.sourceLineHash,
                    expectedModificationDate: existingTask.sourceFileModificationDate,
                    updatedLine: normalizedLine
                )
            )
        }

        state.applyOptimisticTasks(updatedTasks)

        let worker = self.worker
        Task(priority: .background) { @MainActor in
            do {
                for mutation in mutationsToPersist {
                    let result = try await worker.writeMutation(mutation: mutation)
                    if result == .conflict {
                        state.emitBanner("Batch update conflict detected — rolling back batch")
                        state.revertLatestTransaction(dueTo: NSError(domain: "BatchMutation", code: 1))
                        state.reloadVaultContents()
                        return
                    }
                }
                state.pruneTransactionStack()
                state.reloadVaultContents()
            } catch {
                state.emitBanner("Unable to apply batch updates")
                state.revertLatestTransaction(dueTo: error)
                state.reloadVaultContents()
            }
        }
    }

    private func persistMutation(_ mutation: ConflictSafeLineMutation, failureMessage: String) {
        Task(priority: .background) { @MainActor in
            do {
                let result = try await worker.writeMutation(mutation: mutation)
                handleWriteResult(result)
            } catch {
                state?.emitBanner(failureMessage)
                state?.revertLatestTransaction(dueTo: error)
                state?.reloadVaultContents()
            }
        }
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
                handleWriteResult(result)
            } catch {
                state?.emitBanner(failureMessage)
                state?.revertLatestTransaction(dueTo: error)
                state?.reloadVaultContents()
            }
        }
    }

    private func handleWriteResult(_ result: ConflictSafeWriteResult) {
        guard let state else { return }
        switch result {
        case .success:
            state.pruneTransactionStack()
            state.reloadVaultContents()
            WidgetCenter.shared.reloadAllTimelines()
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

                let updatedContents: String
                if fileExists {
                    var lines = contents.components(separatedBy: .newlines)
                    let firstDashIndex = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "---" }
                    let secondDashIndex = firstDashIndex.flatMap { firstIdx in
                        lines[(firstIdx + 1)...].firstIndex { $0.trimmingCharacters(in: .whitespaces) == "---" }
                    }

                    if let firstIdx = firstDashIndex, let secondIdx = secondDashIndex {
                        let colorLineIndex = lines[(firstIdx + 1)..<secondIdx].firstIndex { line in
                            line.trimmingCharacters(in: .whitespaces).hasPrefix("color:")
                        }
                        if let colorIdx = colorLineIndex {
                            lines[colorIdx] = "color: \"\(newPalette.rawValue)\""
                        } else {
                            let titleLineIndex = lines[(firstIdx + 1)..<secondIdx].firstIndex { line in
                                line.trimmingCharacters(in: .whitespaces).hasPrefix("title:")
                            }
                            if let titleIdx = titleLineIndex {
                                lines.insert("color: \"\(newPalette.rawValue)\"", at: titleIdx + 1)
                            } else {
                                lines.insert("color: \"\(newPalette.rawValue)\"", at: firstIdx + 1)
                            }
                        }
                        updatedContents = lines.joined(separator: lineSeparator(in: contents))
                    } else {
                        let header = """
                        ---
                        title: "\(projectTitle)"
                        color: "\(newPalette.rawValue)"
                        ---
                        
                        """
                        updatedContents = header + contents
                    }
                } else {
                    updatedContents = """
                    ---
                    title: "\(projectTitle)"
                    color: "\(newPalette.rawValue)"
                    ---
                    """
                }

                try await worker.overwriteFile(at: noteURL, with: updatedContents)

                await MainActor.run {
                    ProjectAccentCatalog.shared.setPalette(newPalette, for: projectTitle)
                    state.reloadVaultContents()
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
        if task.isCompletedCheckbox || task.effectiveStatus == .completed {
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
        if task.isCompletedCheckbox || task.effectiveStatus == .completed {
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
        guard let state = self.state, !group.tasks.isEmpty else { return }
        let fileURL = group.tasks[0].sourceFileURL

        // 1. Compute new task order optimistically
        var updatedTasksInGroup = group.tasks
        updatedTasksInGroup.move(fromOffsets: fromOffsets, toOffset: toOffset)

        // 2. Identify the line numbers corresponding to the slots of these tasks in the file
        let lineNumbers = group.tasks.map(\.sourceLineNumber)

        // 3. Register optimistic transaction for rollbacks
        let taskIDs = group.tasks.map(\.id)
        state.pushTransaction(for: taskIDs)

        // 4. Update the tasks in memory optimistically (updating their sourceLineNumbers to match their new positions)
        var updatedTasks = state.currentTasks
        for (i, lineNum) in lineNumbers.enumerated() {
            let movedTask = updatedTasksInGroup[i]
            let originalTask = group.tasks[i]

            let updatedTask = TaskItem(
                id: movedTask.id,
                stableID: movedTask.stableID,
                rawLine: movedTask.rawLine,
                displayDescription: movedTask.displayDescription,
                projectTitle: movedTask.projectTitle,
                sourceFileURL: movedTask.sourceFileURL,
                sourceLineNumber: lineNum,
                sourceLineHash: movedTask.rawLine.sha256Digest,
                sourceFileModificationDate: originalTask.sourceFileModificationDate,
                isCompletedCheckbox: movedTask.isCompletedCheckbox,
                explicitStatus: movedTask.explicitStatus,
                effectiveStatus: movedTask.effectiveStatus,
                scheduledDate: movedTask.scheduledDate,
                scheduledTimeWindow: movedTask.scheduledTimeWindow,
                scheduledTimeBlock: movedTask.scheduledTimeBlock,
                rolledCount: movedTask.rolledCount,
                isRolled: movedTask.isRolled,
                priority: movedTask.priority,
                estimate: movedTask.estimate,
                warnings: movedTask.warnings,
                isGeneralTask: movedTask.isGeneralTask
            )

            if let index = updatedTasks.firstIndex(where: { $0.id == movedTask.id }) {
                updatedTasks[index] = updatedTask
            }
        }
        state.applyOptimisticTasks(updatedTasks)

        // 5. Write to file asynchronously
        Task(priority: .background) { @MainActor in
            do {
                let fileContents = try await worker.readContents(of: fileURL)
                var lines = fileContents.components(separatedBy: .newlines)

                // Verify hashes of all target lines first to prevent race conditions / stale writes
                for task in group.tasks {
                    guard task.sourceLineNumber < lines.count else {
                        state.emitBanner("Reorder conflict detected — reloading...")
                        state.revertLatestTransaction(dueTo: NSError(domain: "WriteConflict", code: 0))
                        state.reloadVaultContents()
                        return
                    }
                    let fileLine = lines[task.sourceLineNumber]
                    if fileLine.sha256Digest != task.sourceLineHash {
                        state.emitBanner("Reorder conflict detected — reloading...")
                        state.revertLatestTransaction(dueTo: NSError(domain: "WriteConflict", code: 0))
                        state.reloadVaultContents()
                        return
                    }
                }

                // Insert new task representations at pre-existing slots
                for (i, lineNum) in lineNumbers.enumerated() {
                    if lineNum < lines.count {
                        lines[lineNum] = updatedTasksInGroup[i].rawLine
                    }
                }

                let updatedContents = lines.joined(separator: "\n")
                try await worker.overwriteFile(at: fileURL, with: updatedContents)

                state.pruneTransactionStack()
                state.reloadVaultContents()
                WidgetCenter.shared.reloadAllTimelines()
            } catch {
                state.emitBanner("Unable to save task order")
                state.revertLatestTransaction(dueTo: error)
                state.reloadVaultContents()
            }
        }
    }


    private func updateCheckbox(in rawLine: String, completed: Bool) -> String {
        rawLine.replacingOccurrences(
            of: #"- \[( |/|x|X)\]"#,
            with: completed ? "- [x]" : "- [ ]",
            options: .regularExpression
        )
    }

    /// Detects whether the file uses CRLF or LF line endings so that
    /// string-manipulated writes don't silently convert the line ending style.
    private func lineSeparator(in contents: String) -> String {
        contents.contains("\r\n") ? "\r\n" : "\n"
    }

    private func spawnRecurringInstanceIfNeeded(for task: TaskItem) {
        guard let recurrence = task.recurrence else { return }

        let calendar = Calendar.current
        let isoFormatter = DateFormatter()
        isoFormatter.dateFormat = "yyyy-MM-dd"

        let baseDateStr = task.scheduledDate ?? isoFormatter.string(from: .now)
        guard let baseDate = isoFormatter.date(from: baseDateStr) else { return }

        let nextDate: Date?
        switch recurrence {
        case .daily:
            nextDate = calendar.date(byAdding: .day, value: 1, to: baseDate)
        case .weekly:
            nextDate = calendar.date(byAdding: .day, value: 7, to: baseDate)
        case .monthly:
            nextDate = calendar.date(byAdding: .month, value: 1, to: baseDate)
        }

        guard let nextDate = nextDate else { return }
        let nextDateStr = isoFormatter.string(from: nextDate)

        var newLine = "- [ ] \(task.displayDescription)"
        newLine = parser.upsertingToken(named: "status", value: "active", in: newLine)
        newLine = parser.upsertingToken(named: "date", value: nextDateStr, in: newLine)
        newLine = parser.upsertingToken(named: "repeat", value: recurrence.rawValue, in: newLine)

        if let priority = task.priority {
            newLine = parser.upsertingToken(named: "priority", value: priority.rawValue, in: newLine)
        }
        if let estimate = task.estimate, let token = estimateToken(for: estimate) {
            newLine = parser.upsertingToken(named: "estimate", value: token, in: newLine)
        }

        let targetURL = (state as? WorkspaceStore)?.projectRoutes.first(where: { $0.title == task.projectTitle })?.tasksURL
            ?? (state as? WorkspaceStore)?.currentGeneralTasksURL
            ?? task.sourceFileURL

        let batchAppend = TaskLedgerBatchAppend(fileURL: targetURL, lines: [newLine])
        let worker = self.worker

        Task(priority: .background) { @MainActor in
            _ = try? await worker.appendTaskLinesAtomically([batchAppend])
            self.state?.reloadVaultContents()
        }
    }
}
