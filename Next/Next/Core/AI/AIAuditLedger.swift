import CryptoKit
import Foundation

nonisolated struct AIAuditRecord: Codable, Sendable {
    enum Event: String, Codable, Sendable {
        case response
        case failure
        case proposalApproved
        case proposalDiscarded
    }

    let timestamp: Date
    let event: Event
    let requestID: UUID?
    let requestHash: String?
    let responseHash: String?
    let providerID: String?
    let modelName: String?
    let validationState: AIProposalValidationState?
    let usage: ModelUsage?
    let errorCategory: String?
}

/// Append-only metadata ledger. Prompt text, response text, credentials, tool
/// arguments, and vault content are intentionally absent from its schema.
actor AIAuditLedger {
    static let shared = AIAuditLedger()

    private let fileURL: URL?

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else if AppRuntimeEnvironment.isHostedUnitTest {
            self.fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("Next-hosted-audit-\(UUID().uuidString).jsonl")
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            self.fileURL = base?
                .appendingPathComponent("Next", isDirectory: true)
                .appendingPathComponent("AI", isDirectory: true)
                .appendingPathComponent("audit.jsonl", isDirectory: false)
        }
    }

    func append(_ record: AIAuditRecord) {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var data = try encoder.encode(record)
            data.append(0x0A)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            // Auditing must never expose content or interrupt the user's task.
        }
    }

    nonisolated static func hash(text: String?) -> String? {
        guard let text else { return nil }
        return SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    nonisolated static func category(for error: any Error) -> String {
        guard let error = error as? NextModelError else { return "provider_failure" }
        return switch error {
        case .contextTooLarge: "context_too_large"
        case .rateLimited: "rate_limited"
        case .refusal: "refusal"
        case .guardrailViolation: "guardrail_violation"
        case .timeout: "timeout"
        case .authentication: "authentication"
        case .networkUnavailable: "network_unavailable"
        case .schemaValidationFailed: "schema_validation"
        case .providerUnavailable: "provider_unavailable"
        case .unsupportedCapability: "unsupported_capability"
        case .unsupportedInput: "unsupported_input"
        case .concurrentRequest: "concurrent_request"
        case .providerFailure: "provider_failure"
        case .invalidRequest: "invalid_request"
        }
    }
}
