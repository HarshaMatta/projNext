import Foundation

nonisolated enum AIProposalValidator {
    static func validate(
        items: [AITaskProposalItem],
        knownProjects: [String],
        currentTasks: [TaskItem]
    ) -> [AIProposalValidationIssue] {
        var issues: [AIProposalValidationIssue] = []
        let parser = MarkdownTaskParser()
        let scratch = URL(fileURLWithPath: "/AIProposal.tasks.md")
        let known = Set(knownProjects.map { $0.normalizedWhitespace().lowercased() })

        if items.isEmpty {
            issues.append(.init(
                code: "empty_proposal",
                message: "The proposal contains no items.",
                severity: .blocking
            ))
        }

        var deduplicationKeys: Set<String> = []
        for (index, item) in items.enumerated() {
            let title = item.displayText.normalizedWhitespace()
            if title.isEmpty {
                issues.append(.init(
                    code: "missing_title",
                    message: "A task needs a title before approval.",
                    severity: .blocking,
                    itemID: item.id
                ))
            }

            if !item.operation.isProjectMutation,
               parser.parseTaskLine(
                   rawLine: item.proposedTaskLine,
                   fileURL: scratch,
                   lineNumber: index,
                   fileModificationDate: nil,
                   projectTitle: item.targetProject,
                   isGeneralTask: item.targetProject == "General"
               ) == nil {
                issues.append(.init(
                    code: "invalid_task_line",
                    message: "The task metadata is malformed and must be edited.",
                    severity: .blocking,
                    itemID: item.id
                ))
            }

            if item.operation == .create,
               item.targetProject != "General",
               !known.contains(item.targetProject.normalizedWhitespace().lowercased()) {
                issues.append(.init(
                    code: "new_project",
                    message: "\(item.targetProject) does not exist yet and will be created during approval.",
                    severity: .warning,
                    itemID: item.id
                ))
            }

            let deduplicationKey = "\(item.targetProject.lowercased())|\(title.lowercased())"
            if !deduplicationKeys.insert(deduplicationKey).inserted {
                issues.append(.init(
                    code: "duplicate_item",
                    message: "A duplicate item will be skipped during approval.",
                    severity: .warning,
                    itemID: item.id
                ))
            }
        }

        let identityOperations: Set<AITaskProposalOperation> = [.scheduleExisting, .completeExisting, .reopenExisting]
        let identityItems = items.filter { identityOperations.contains($0.operation) }
        let tasksByID = Dictionary(grouping: currentTasks) { $0.stableID ?? "" }
        for item in identityItems {
            guard let stableID = item.sourceStableID, !stableID.isEmpty else {
                issues.append(.init(code: "missing_task_identity", message: "A task is missing its stable identity.", severity: .blocking, itemID: item.id))
                continue
            }
            let matches = tasksByID[stableID]?.count ?? 0
            if matches != 1 {
                issues.append(.init(
                    code: "stale_task_identity",
                    message: matches == 0 ? "A referenced task no longer exists." : "A referenced task identity is ambiguous.",
                    severity: .blocking,
                    itemID: item.id
                ))
            }
        }
        return issues
    }
}
