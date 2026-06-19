import Foundation

nonisolated struct TaskMutationRecord: Sendable, Hashable {
    let taskID: TaskItem.ID
    let previousTaskState: TaskItem?
}

nonisolated struct OptimisticTaskTransactionStack: Sendable {
    private var transactions: [[TaskMutationRecord]] = []
    private let maxDepth: Int

    init(maxDepth: Int = 15) {
        self.maxDepth = maxDepth
    }

    var isEmpty: Bool {
        transactions.isEmpty
    }

    mutating func push(_ records: [TaskMutationRecord]) {
        transactions.append(records)
        if transactions.count > maxDepth {
            transactions.removeFirst()
        }
    }

    mutating func popRollbackTransaction() -> [TaskMutationRecord]? {
        guard !transactions.isEmpty else { return nil }
        return transactions.removeLast()
    }

    mutating func pruneAfterSuccess() {
        guard !transactions.isEmpty else { return }
        transactions.removeFirst()
    }
}
