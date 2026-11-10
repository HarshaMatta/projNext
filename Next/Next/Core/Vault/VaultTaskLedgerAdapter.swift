import Foundation
import NextCore

enum VaultTaskLedgerAdapterError: Error {
    case conflict
}

@available(*, deprecated, message: "Use TaskRepository for V2 mutations; Markdown write paths are decommissioned")
final class VaultTaskLedgerAdapter: TaskLedgerWriting, @unchecked Sendable {
    private let worker: any VaultWorkering
    private let targetURL: URL

    init(worker: any VaultWorkering, targetURL: URL) {
        self.worker = worker
        self.targetURL = targetURL
    }

    func appendTaskLine(_ line: String, destination: TaskDestination) async throws {
        try await worker.ensureFileExists(at: targetURL)
        let result = try await worker.appendLine(line, to: targetURL, expectedModificationDate: nil)
        guard result == .success else { throw VaultTaskLedgerAdapterError.conflict }
    }
}
