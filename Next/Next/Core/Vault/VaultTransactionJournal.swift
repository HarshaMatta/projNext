import CryptoKit
import Foundation

/// Durable, vault-local write-ahead record for a multi-ledger mutation. It is recovery
/// metadata only: Markdown remains the task source of truth.
nonisolated struct VaultTransactionJournal: Codable, Sendable {
    enum State: String, Codable, Sendable { case prepared, committed }

    struct Entry: Codable, Sendable {
        let relativePath: String
        /// `nil` means the transaction created this ledger. An empty `Data`
        /// means the ledger already existed and was empty.
        let originalData: Data?
        let stagedData: Data

        var originalHash: String? { originalData.map(Self.hash) }
        var stagedHash: String { Self.hash(stagedData) }

        private static func hash(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
    }

    let id: UUID
    var state: State
    let createdAt: Date
    let entries: [Entry]
}

nonisolated enum VaultTransactionRecoveryError: Error, LocalizedError, Sendable {
    case externalChange(URL)
    case malformedJournal(URL)

    var errorDescription: String? {
        switch self {
        case .externalChange(let url):
            "Vault recovery requires attention because \(url.lastPathComponent) changed outside Next."
        case .malformedJournal(let url):
            "Vault recovery journal \(url.lastPathComponent) is unreadable."
        }
    }
}

nonisolated enum VaultTransactionJournalStore {
    static func directory(in rootURL: URL) -> URL {
        rootURL.appendingPathComponent(".next/transactions", isDirectory: true)
    }

    static func write(_ journal: VaultTransactionJournal, in rootURL: URL) throws -> URL {
        let directory = directory(in: rootURL)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(journal.id.uuidString.lowercased()).json")
        let data = try JSONEncoder().encode(journal)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    static func journals(in rootURL: URL) throws -> [(url: URL, journal: VaultTransactionJournal)] {
        let directory = directory(in: rootURL)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                guard let journal = try? JSONDecoder().decode(VaultTransactionJournal.self, from: Data(contentsOf: url)) else {
                    throw VaultTransactionRecoveryError.malformedJournal(url)
                }
                return (url, journal)
            }
    }

    /// A prepared transaction always rolls back. A committed journal is only removed after every
    /// ledger is verified at its staged value; any third-party contents win over recovery.
    static func recover(in rootURL: URL) throws {
        for (journalURL, journal) in try journals(in: rootURL) {
            for entry in journal.entries {
                let fileURL = rootURL.appendingPathComponent(entry.relativePath)
                let current = FileManager.default.fileExists(atPath: fileURL.path)
                    ? try Data(contentsOf: fileURL)
                    : nil
                switch journal.state {
                case .prepared:
                    if let originalData = entry.originalData {
                        if current == originalData { continue }
                        guard current == entry.stagedData else {
                            throw VaultTransactionRecoveryError.externalChange(fileURL)
                        }
                        try originalData.write(to: fileURL, options: .atomic)
                    } else {
                        guard let current else { continue }
                        guard current == entry.stagedData else {
                            throw VaultTransactionRecoveryError.externalChange(fileURL)
                        }
                        try FileManager.default.removeItem(at: fileURL)
                    }
                case .committed:
                    guard current == entry.stagedData else { throw VaultTransactionRecoveryError.externalChange(fileURL) }
                }
            }
            try remove(journalURL)
        }
    }
}
