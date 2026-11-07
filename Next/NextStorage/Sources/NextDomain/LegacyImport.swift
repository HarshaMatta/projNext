import Foundation
import CryptoKit

/// Import-local evidence never enters ordinary task mutations or connector projections.
public enum LegacyImportError: Error, Equatable, Sendable {
    case invalidBundle(String), staleSource, approvalMismatch, sessionNotFound, terminalSession
    case sourceAlreadyPrepared, rollbackConflict(String)
}

public enum ImportEncoding {
    public static func canonical(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    public static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public static func freshID() -> DomainID { DomainID(rawValue: UUID().uuidString.lowercased())! }
}

public struct ImportArtifact: Equatable, Codable, Sendable {
    public let id: DomainID
    public let relativePath: String
    public let bytes: Data
    public let sha256: String
    public let observedModifiedAt: Instant?
    public init(id: DomainID, relativePath: String, bytes: Data, observedModifiedAt: Instant?) {
        self.id = id; self.relativePath = relativePath; self.bytes = bytes
        sha256 = ImportEncoding.sha256(bytes); self.observedModifiedAt = observedModifiedAt
    }
}

public struct ImportEntity: Equatable, Codable, Sendable {
    public let entityType: EntityKind, entityId: DomainID
    public let data: JSONObject
    public init(entityType: EntityKind, entityId: DomainID, data: JSONObject) throws {
        self.entityType = entityType; self.entityId = entityId; self.data = data
        _ = try content()
    }
    package func content() throws -> EntityContent {
        switch entityType {
        case .task:
            let task = try TaskContent(json: data)
            if case .linked = task.recurrence { throw LegacyImportError.invalidBundle("linked legacy recurrence") }
            return .task(task)
        case .project: return .project(try ProjectContent(json: data))
        case .workSession:
            let session = try SessionContent(json: data)
            guard case .legacyLocalUnresolved = session.timing else { throw LegacyImportError.invalidBundle("resolved legacy session") }
            return .session(session)
        }
    }
    package var references: Set<DomainID> {
        get throws {
            switch try content() {
            case let .task(task): return Set([task.projectId, task.parentId].compactMap { $0 })
            case let .session(session): return [session.taskId]
            case .project: return []
            }
        }
    }
}

public struct ImportRecordEvidence: Equatable, Codable, Sendable {
    public let importSessionId: DomainID, sourceContainerId: DomainID, sourceRecordId: DomainID, entityId: DomainID
    public let sourceRelativePath: String
    public let sourceLineNumber: Int
    public let sourceFileSha256: String, sourceLineSha256: String
    public let rawArtifactRef: DomainID, rawLine: String
    public let originalStableId: String?
    public let checkboxCompleted: Bool
    public let explicitStatus: String?
    public let warnings: [String]
    public let observedFileModifiedAt: Instant?
    public init(importSessionId: DomainID, sourceContainerId: DomainID, sourceRecordId: DomainID,
                entityId: DomainID, artifact: ImportArtifact, sourceLineNumber: Int, rawLine: String,
                originalStableId: String? = nil, checkboxCompleted: Bool = false,
                explicitStatus: String? = nil, warnings: [String] = []) {
        self.importSessionId = importSessionId; self.sourceContainerId = sourceContainerId
        self.sourceRecordId = sourceRecordId; self.entityId = entityId
        sourceRelativePath = artifact.relativePath; self.sourceLineNumber = sourceLineNumber
        sourceFileSha256 = artifact.sha256; sourceLineSha256 = ImportEncoding.sha256(Data(rawLine.utf8))
        rawArtifactRef = artifact.id; self.rawLine = rawLine; self.originalStableId = originalStableId
        self.checkboxCompleted = checkboxCompleted; self.explicitStatus = explicitStatus; self.warnings = warnings
        observedFileModifiedAt = artifact.observedModifiedAt
    }
    // Explicit null fields are required by the frozen evidence schema.
    public func encode(to encoder: any Encoder) throws {
        var json: JSONObject = ["importSessionId": .string(importSessionId.rawValue), "sourceContainerId": .string(sourceContainerId.rawValue),
            "sourceRecordId": .string(sourceRecordId.rawValue), "entityId": .string(entityId.rawValue),
            "sourceRelativePath": .string(sourceRelativePath), "sourceLineNumber": .integer(Int64(sourceLineNumber)),
            "sourceFileSha256": .string(sourceFileSha256), "sourceLineSha256": .string(sourceLineSha256),
            "rawArtifactRef": .string(rawArtifactRef.rawValue), "rawLine": .string(rawLine),
            "checkboxCompleted": .bool(checkboxCompleted), "warnings": .array(warnings.map(JSONValue.string))]
        json["originalStableId"] = originalStableId.map(JSONValue.string) ?? .null
        json["explicitStatus"] = explicitStatus.map(JSONValue.string) ?? .null
        json["observedFileModifiedAt"] = observedFileModifiedAt.map { .string($0.rawValue) } ?? .null
        try JSONValue.object(json).encode(to: encoder)
    }
}

public struct ImportException: Equatable, Codable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case unparsed, malformedMetadata = "malformed_metadata", duplicateLegacyID = "duplicate_legacy_id"
        case missingProject = "missing_project", interruptedWrite = "interrupted_write"
    }
    public let sourceRecordId: DomainID, rawArtifactRef: DomainID
    public let reason: Reason
    public let blocking: Bool
    public init(sourceRecordId: DomainID, rawArtifactRef: DomainID, reason: Reason, blocking: Bool = false) {
        self.sourceRecordId = sourceRecordId; self.rawArtifactRef = rawArtifactRef; self.reason = reason; self.blocking = blocking
    }
}

public struct ImportExcludedSource: Equatable, Codable, Sendable {
    public let sourceRecordId: DomainID, rawArtifactRef: DomainID
    public let sourceLineNumber: Int?
    public let rawLine: String?, explanation: String
    public init(sourceRecordId: DomainID, rawArtifactRef: DomainID, sourceLineNumber: Int?, rawLine: String?, explanation: String) {
        self.sourceRecordId = sourceRecordId; self.rawArtifactRef = rawArtifactRef
        self.sourceLineNumber = sourceLineNumber; self.rawLine = rawLine; self.explanation = explanation
    }
}

/// This is an owner-retained archive, not a fabricated server preview, receipt or revision.
public struct LegacyImportBundle: Equatable, Codable, Sendable {
    public let importSessionId: DomainID, sourceContainerId: DomainID, workspaceId: DomainID
    public let sourceKey: String, parserVersion: String
    public let artifacts: [ImportArtifact], records: [ImportEntity]
    public let sourceEvidence: [ImportRecordEvidence], exceptions: [ImportException]
    public let excludedSources: [ImportExcludedSource]
    public init(importSessionId: DomainID, sourceContainerId: DomainID, workspaceId: DomainID,
                sourceKey: String, parserVersion: String, artifacts: [ImportArtifact], records: [ImportEntity],
                sourceEvidence: [ImportRecordEvidence], exceptions: [ImportException], excludedSources: [ImportExcludedSource] = []) {
        self.importSessionId = importSessionId; self.sourceContainerId = sourceContainerId; self.workspaceId = workspaceId
        self.sourceKey = sourceKey; self.parserVersion = parserVersion; self.artifacts = artifacts; self.records = records
        self.sourceEvidence = sourceEvidence; self.exceptions = exceptions; self.excludedSources = excludedSources
    }
    public var hasBlockingExceptions: Bool { exceptions.contains(where: \.blocking) }
    public var manifestSha256: String {
        get throws { try Self.manifest(artifacts: artifacts, parserVersion: parserVersion) }
    }
    public static func manifest(artifacts: [ImportArtifact], parserVersion: String) throws -> String {
        struct Entry: Encodable { let path: String, sha256: String }
        struct Manifest: Encodable { let parserVersion: String; let files: [Entry] }
        return try ImportEncoding.sha256(ImportEncoding.canonical(Manifest(parserVersion: parserVersion,
            files: artifacts.sorted { $0.relativePath < $1.relativePath }.map { Entry(path: $0.relativePath, sha256: $0.sha256) })))
    }
    package func validatedOrder() throws -> [ImportEntity] {
        guard !sourceKey.isEmpty, !parserVersion.isEmpty, (!records.isEmpty || hasBlockingExceptions),
              Set(artifacts.map(\.id)).count == artifacts.count,
              Set(artifacts.map(\.relativePath)).count == artifacts.count,
              Set(records.map(\.entityId)).count == records.count,
              Set(sourceEvidence.map(\.sourceRecordId)).count == sourceEvidence.count,
              Set(excludedSources.map(\.sourceRecordId)).count == excludedSources.count,
              Set(sourceEvidence.map(\.entityId)) == Set(records.map(\.entityId)), sourceEvidence.count == records.count else {
            throw LegacyImportError.invalidBundle("duplicate or missing archive/mapping/record")
        }
        let allIds = [importSessionId, sourceContainerId] + artifacts.map(\.id) + records.map(\.entityId) + sourceEvidence.map(\.sourceRecordId) + excludedSources.map(\.sourceRecordId)
        guard Set(allIds).count == allIds.count else { throw LegacyImportError.invalidBundle("overlapping identities") }
        let artifactById = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.id, $0) })
        for artifact in artifacts {
            let parts = artifact.relativePath.split(separator: "/", omittingEmptySubsequences: false)
            guard !artifact.relativePath.hasPrefix("/"), !parts.contains(".."), !parts.contains("."), !parts.contains(""),
                  !artifact.relativePath.contains("\\"), artifact.sha256 == ImportEncoding.sha256(artifact.bytes) else {
                throw LegacyImportError.invalidBundle("artifact path/hash")
            }
        }
        for evidence in sourceEvidence {
            guard evidence.importSessionId == importSessionId, evidence.sourceContainerId == sourceContainerId,
                  let artifact = artifactById[evidence.rawArtifactRef], artifact.sha256 == evidence.sourceFileSha256,
                  artifact.relativePath == evidence.sourceRelativePath, evidence.sourceLineNumber >= 0,
                  evidence.sourceLineSha256 == ImportEncoding.sha256(Data(evidence.rawLine.utf8)),
                  evidence.explicitStatus == nil || ["active", "scheduled", "completed"].contains(evidence.explicitStatus!),
                  let text = String(data: artifact.bytes, encoding: .utf8),
                  text.components(separatedBy: "\n").indices.contains(evidence.sourceLineNumber),
                  text.components(separatedBy: "\n")[evidence.sourceLineNumber] == evidence.rawLine else {
                throw LegacyImportError.invalidBundle("record evidence")
            }
        }
        for exception in exceptions {
            guard artifactById[exception.rawArtifactRef] != nil,
                  sourceEvidence.contains(where: { $0.sourceRecordId == exception.sourceRecordId && $0.rawArtifactRef == exception.rawArtifactRef }) ||
                  excludedSources.contains(where: { $0.sourceRecordId == exception.sourceRecordId && $0.rawArtifactRef == exception.rawArtifactRef }) else {
                throw LegacyImportError.invalidBundle("exception artifact/mapping")
            }
        }
        for excluded in excludedSources {
            guard let artifact = artifactById[excluded.rawArtifactRef],
                  exceptions.contains(where: { $0.sourceRecordId == excluded.sourceRecordId && $0.rawArtifactRef == excluded.rawArtifactRef }) else {
                throw LegacyImportError.invalidBundle("excluded source")
            }
            if let line = excluded.sourceLineNumber, let raw = excluded.rawLine {
                guard let text = String(data: artifact.bytes, encoding: .utf8),
                      text.components(separatedBy: "\n").indices.contains(line), text.components(separatedBy: "\n")[line] == raw else {
                    throw LegacyImportError.invalidBundle("excluded source line")
                }
            } else if excluded.sourceLineNumber != nil || excluded.rawLine != nil {
                throw LegacyImportError.invalidBundle("opaque artifact evidence")
            }
        }
        var remaining = records, ordered: [ImportEntity] = [], available: Set<DomainID> = []
        while !remaining.isEmpty {
            guard let index = try remaining.firstIndex(where: { try $0.references.isSubset(of: available) }) else {
                throw LegacyImportError.invalidBundle("missing reference or cyclic graph")
            }
            let next = remaining.remove(at: index); _ = try next.content()
            available.insert(next.entityId); ordered.append(next)
        }
        // Validate reference kinds as well as ordering, without touching live state.
        let kinds = Dictionary(uniqueKeysWithValues: records.map { ($0.entityId, $0.entityType) })
        for record in records {
            switch try record.content() {
            case let .task(task):
                guard task.projectId == nil || kinds[task.projectId!] == .project,
                      task.parentId == nil || kinds[task.parentId!] == .task else { throw LegacyImportError.invalidBundle("reference kind") }
            case let .session(session):
                guard kinds[session.taskId] == .task else { throw LegacyImportError.invalidBundle("session task") }
            case .project: break
            }
        }
        return ordered
    }
}

public struct LegacyImportRequest: Equatable, Codable, Sendable {
    public let mutationId: DomainID, importSessionId: DomainID, workspaceId: DomainID, sourceContainerId: DomainID
    public let manifestSha256: String
    public let records: [ImportEntity], sourceEvidence: [ImportRecordEvidence], exceptions: [ImportException]
}
public struct LegacyImportBatch: Equatable, Codable, Sendable {
    public let ordinal: Int
    public let request: LegacyImportRequest
    /// Encoded once at preparation. Submission must replay these bytes and this logical mutation ID.
    public let requestBytes: Data
}
public enum LegacyImportStatus: String, Codable, Sendable { case prepared, applying, applied, rolledBack = "rolled_back" }
public struct LocalImportProvenance: Equatable, Codable, Sendable {
    public let importSessionId: DomainID, sourceRecordId: DomainID
    public let batchOrdinal: Int
    public var stateDescription: String { "Imported locally; awaiting import submission and a confirmed revision." }
}
public struct LegacyImportJournal: Equatable, Codable, Sendable {
    public let bundle: LegacyImportBundle
    public let previewSha256: String
    public let baselineEntities: [CachedEntity], baselineOutbox: [OutboxItem]
    public let batches: [LegacyImportBatch]
    public package(set) var nextBatch: Int
    public package(set) var status: LegacyImportStatus
    public var appliedEntityCount: Int { batches.prefix(nextBatch).reduce(0) { $0 + $1.request.records.count } }
    package init(bundle: LegacyImportBundle, baseline: RepositorySnapshot) throws {
        let ordered = try bundle.validatedOrder()
        self.bundle = bundle; baselineEntities = baseline.entities; baselineOutbox = baseline.outbox
        previewSha256 = try Self.approvalHash(bundle, entities: baseline.entities, outbox: baseline.outbox)
        nextBatch = 0; status = .prepared
        var batches: [LegacyImportBatch] = []
        for start in stride(from: 0, to: ordered.count, by: 100) {
            let records = Array(ordered[start..<min(start + 100, ordered.count)])
            let ids = Set(records.map(\.entityId))
            let request = try LegacyImportRequest(mutationId: DomainID("import-batch:" + ImportEncoding.sha256(Data((bundle.importSessionId.rawValue + ":" + String(batches.count)).utf8))), importSessionId: bundle.importSessionId,
                workspaceId: bundle.workspaceId, sourceContainerId: bundle.sourceContainerId, manifestSha256: bundle.manifestSha256,
                records: records, sourceEvidence: bundle.sourceEvidence.filter { ids.contains($0.entityId) }, exceptions: start == 0 ? bundle.exceptions : [])
            batches.append(LegacyImportBatch(ordinal: batches.count, request: request, requestBytes: try ImportEncoding.canonical(request)))
        }
        self.batches = batches
    }
    private static func approvalHash(_ bundle: LegacyImportBundle, entities: [CachedEntity], outbox: [OutboxItem]) throws -> String {
        struct Approval: Encodable { let bundle: LegacyImportBundle; let entities: [CachedEntity]; let outbox: [OutboxItem] }
        return try ImportEncoding.sha256(ImportEncoding.canonical(Approval(bundle: bundle, entities: entities, outbox: outbox)))
    }
    /// Reconcile the approved mapping per kind, contents and provenance, plus preexisting state.
    public func reconcile(_ snapshot: RepositorySnapshot) throws -> String {
        guard snapshot.binding.workspaceId == bundle.workspaceId else { throw RepositoryError.bindingMismatch }
        let expected = status == .rolledBack ? [] : batches.prefix(nextBatch).flatMap { $0.request.records }
        let actual = snapshot.entities.filter { $0.importProvenance?.importSessionId == bundle.importSessionId }
        guard Set(actual.map(\.id)) == Set(expected.map(\.entityId)) else { throw LegacyImportError.invalidBundle("reconciliation mapping IDs") }
        for record in expected {
            guard let entity = actual.first(where: { $0.id == record.entityId }), entity.kind == record.entityType,
                  entity.visibleContent == (try record.content()), entity.confirmed == nil, entity.localVersion == 1,
                  let source = bundle.sourceEvidence.first(where: { $0.entityId == record.entityId }),
                  entity.importProvenance?.sourceRecordId == source.sourceRecordId,
                  entity.importProvenance?.batchOrdinal == batches.first(where: { $0.request.records.contains(record) })?.ordinal else {
                throw LegacyImportError.invalidBundle("reconciliation content/kind/provenance")
            }
        }
        guard baselineEntities.allSatisfy({ snapshot.entity($0.id) == $0 }), snapshot.outbox == baselineOutbox else {
            throw LegacyImportError.invalidBundle("preexisting entities or outbox changed")
        }
        func counts(_ kind: EntityKind) -> String {
            "\(actual.filter { $0.kind == kind }.count)/\(expected.filter { $0.entityType == kind }.count)"
        }
        return "imported \(actual.count)/\(expected.count) · tasks \(counts(.task)) · projects \(counts(.project)) · sessions \(counts(.workSession)) · exact mapping/provenance matched · preexisting \(baselineEntities.count) entities and \(baselineOutbox.count) outbox rows preserved"
    }
    package func validate() throws {
        let order = try bundle.validatedOrder()
        guard previewSha256 == (try Self.approvalHash(bundle, entities: baselineEntities, outbox: baselineOutbox)),
              (0...batches.count).contains(nextBatch), (!batches.isEmpty || bundle.hasBlockingExceptions),
              (status != .prepared || nextBatch == 0), (status != .applied || (!bundle.hasBlockingExceptions && !batches.isEmpty && nextBatch == batches.count)),
              (status != .applying || (!bundle.hasBlockingExceptions && nextBatch > 0 && nextBatch < batches.count)),
              batches.flatMap({ $0.request.records }) == order,
              Set(batches.map { $0.request.mutationId }).count == batches.count else { throw LegacyImportError.invalidBundle("journal") }
        for (index, batch) in batches.enumerated() {
            let request = batch.request
            guard batch.ordinal == index, (1...100).contains(request.records.count),
                  request.importSessionId == bundle.importSessionId, request.workspaceId == bundle.workspaceId,
                  request.sourceContainerId == bundle.sourceContainerId, request.manifestSha256 == (try bundle.manifestSha256),
                  try ImportEncoding.canonical(request) == batch.requestBytes,
                  request.sourceEvidence == bundle.sourceEvidence.filter({ evidence in request.records.contains { $0.entityId == evidence.entityId } }),
                  request.exceptions == (index == 0 ? bundle.exceptions : []) else { throw LegacyImportError.invalidBundle("batch") }
        }
    }
}

public protocol LegacyImportRepository: Sendable {
    /// Archives a preview only. No live identity/entity/outbox reservation is created.
    func prepareImport(_ bundle: LegacyImportBundle) async throws -> LegacyImportJournal
    func inspectImport(_ sessionId: DomainID?) async throws -> [LegacyImportJournal]
    /// A matching fresh manifest is mandatory for the first apply. Later batches use archived bytes.
    func applyNextImportBatch(_ sessionId: DomainID, approvedPreviewSha256: String, observedManifestSha256: String?) async throws -> LegacyImportJournal
    func resumeImport(_ sessionId: DomainID, approvedPreviewSha256: String) async throws -> LegacyImportJournal
    func rollbackImport(_ sessionId: DomainID) async throws -> LegacyImportJournal
}

package extension RepositoryState {
    mutating func prepareImport(_ bundle: LegacyImportBundle) throws -> LegacyImportJournal {
        guard bundle.workspaceId == binding.workspaceId else { throw RepositoryError.bindingMismatch }
        if let existing = imports.values.first(where: { $0.bundle.sourceKey == bundle.sourceKey }) {
            guard try existing.bundle.manifestSha256 == bundle.manifestSha256 else { throw LegacyImportError.sourceAlreadyPrepared }
            return existing
        }
        guard imports[bundle.importSessionId.rawValue] == nil else { throw RepositoryError.identityCollision }
        let journal = try LegacyImportJournal(bundle: bundle, baseline: snapshot)
        imports[bundle.importSessionId.rawValue] = journal; return journal
    }
    mutating func applyImport(_ id: DomainID, approvedHash: String, observedManifest: String?, resuming: Bool = false) throws -> LegacyImportJournal {
        guard var journal = imports[id.rawValue] else { throw LegacyImportError.sessionNotFound }
        try journal.validate()
        guard journal.status != .rolledBack else { throw LegacyImportError.terminalSession }
        guard approvedHash == journal.previewSha256 else { throw LegacyImportError.approvalMismatch }
        if journal.status == .applied { return journal }
        guard !journal.bundle.hasBlockingExceptions, !journal.batches.isEmpty else {
            throw LegacyImportError.invalidBundle("Resolve blocking source exceptions before importing; archived source retained.")
        }
        if journal.nextBatch == 0 {
            guard !resuming, try observedManifest == journal.bundle.manifestSha256 else { throw LegacyImportError.staleSource }
        }
        let batch = journal.batches[journal.nextBatch]
        try guardImportMembership(batch.request.records)
        for record in batch.request.records {
            let key = record.entityId.rawValue
            guard identities[key] == nil else { throw RepositoryError.identityCollision }
            let evidence = journal.bundle.sourceEvidence.first { $0.entityId == record.entityId }!
            let provenance = LocalImportProvenance(importSessionId: id, sourceRecordId: evidence.sourceRecordId, batchOrdinal: batch.ordinal)
            identities[key] = record.entityType
            entities[key] = CachedEntity(id: record.entityId, workspaceId: binding.workspaceId, kind: record.entityType,
                confirmed: nil, draft: try record.content(), localVersion: 1, importProvenance: provenance)
        }
        try validateReferences()
        journal.nextBatch += 1; journal.status = journal.nextBatch == journal.batches.count ? .applied : .applying
        imports[id.rawValue] = journal; return journal
    }
    mutating func rollbackImport(_ id: DomainID) throws -> LegacyImportJournal {
        guard var journal = imports[id.rawValue] else { throw LegacyImportError.sessionNotFound }
        if journal.status == .rolledBack { return journal }
        let imported = journal.batches.prefix(journal.nextBatch).flatMap { $0.request.records }
        let ids = Set(imported.map { $0.entityId.rawValue })
        for record in imported {
            guard let entity = entities[record.entityId.rawValue], entity.confirmed == nil,
                  entity.draft == (try record.content()), entity.localVersion == 1,
                  entity.importProvenance?.importSessionId == id else { throw LegacyImportError.rollbackConflict("Imported draft changed, disappeared or was confirmed.") }
        }
        guard !outbox.values.contains(where: { !$0.affectedIds.isDisjoint(with: ids) }) else {
            throw LegacyImportError.rollbackConflict("A network mutation references this import.")
        }
        for entity in entities.values where !ids.contains(entity.id.rawValue) {
            let references: Set<String>
            switch entity.visibleContent {
            case let .task(task): references = Set([task.projectId, task.parentId].compactMap { $0?.rawValue })
            case let .session(session): references = [session.taskId.rawValue]
            case .project: references = []
            }
            guard references.isDisjoint(with: ids) else { throw LegacyImportError.rollbackConflict("Another entity references this import.") }
        }
        for key in ids { entities.removeValue(forKey: key) }
        // Identity reservations, original bytes, mappings and payloads survive rollback permanently.
        journal.status = .rolledBack; imports[id.rawValue] = journal
        return journal
    }
}
