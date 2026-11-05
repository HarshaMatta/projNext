import Foundation
import GRDB
import NextDomain

/// A caller-selected, single-account/workspace cache. No default app/vault path or network client.
public actor SQLiteRepository: TaskRepository {
    private let database: DatabaseQueue
    private let binding: WorkspaceBinding

    public init(databaseURL: URL, binding: WorkspaceBinding) throws {
        try self.init(databaseURL: databaseURL, binding: binding, afterV2Backfill: nil)
    }

    // Internal failure seam runs inside the migration transaction, never in a production caller flow.
    init(databaseURL: URL, binding: WorkspaceBinding,
         afterV2Backfill: (@Sendable (Database) throws -> Void)?) throws {
        guard databaseURL.isFileURL, !databaseURL.hasDirectoryPath else { throw RepositoryError.invalidValue("database URL") }
        var configuration = Configuration(); configuration.busyMode = .timeout(5)
        let database = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        // Check the partition before any schema migration can touch a different account's cache.
        try database.read { db in
            if try db.tableExists("next_binding") {
                try Self.requireBinding(db, binding: binding)
            } else {
                let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
                guard tables.isEmpty else { throw RepositoryError.unrecognizedDatabase }
            }
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration("next_storage_v1") { db in
            try db.execute(sql: """
                CREATE TABLE next_binding (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1), subject TEXT NOT NULL, workspace_id TEXT NOT NULL
                );
                CREATE TABLE next_identity (id TEXT PRIMARY KEY, kind TEXT NOT NULL);
                CREATE TABLE next_entity (
                    id TEXT PRIMARY KEY REFERENCES next_identity(id), kind TEXT NOT NULL,
                    local_version INTEGER NOT NULL CHECK(local_version > 0), payload BLOB NOT NULL
                );
                CREATE INDEX next_entity_kind ON next_entity(kind);
                CREATE TABLE next_outbox (
                    entry_id TEXT PRIMARY KEY, mutation_id TEXT NOT NULL UNIQUE,
                    ordinal INTEGER NOT NULL UNIQUE, state TEXT NOT NULL,
                    attempts INTEGER NOT NULL CHECK(attempts >= 0), payload BLOB NOT NULL
                );
                CREATE INDEX next_outbox_pending ON next_outbox(state, ordinal);
                """)
        }
        migrator.registerMigration("next_storage_v2") { db in
            try db.execute(sql: """
                CREATE TABLE next_outbox_affected (
                    entry_id TEXT NOT NULL REFERENCES next_outbox(entry_id) ON DELETE CASCADE,
                    entity_id TEXT NOT NULL REFERENCES next_identity(id),
                    PRIMARY KEY(entry_id, entity_id)
                );
                CREATE INDEX next_outbox_affected_entity ON next_outbox_affected(entity_id);
                """)
            // Decode only the historical association set. Do not rewrite outbox payload or request bytes.
            for row in try Row.fetchAll(db, sql: "SELECT entry_id, payload FROM next_outbox ORDER BY ordinal") {
                let stored = try JSONDecoder().decode(StoredOutbox.self, from: row["payload"])
                let entryId: String = row["entry_id"]
                guard entryId == stored.item.clientEntryId.rawValue,
                      stored.affectedIds.contains(stored.item.request.entityId.rawValue) else {
                    throw RepositoryError.invalidValue("outbox associations")
                }
                try Self.saveAssociations(stored, db: db)
            }
            try afterV2Backfill?(db)
        }
        try migrator.migrate(database)
        try database.write { db in
            if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM next_binding") == 0 {
                try db.execute(sql: "INSERT INTO next_binding(singleton, subject, workspace_id) VALUES(1, ?, ?)",
                               arguments: [binding.subject.uuidString, binding.workspaceId.rawValue])
            }
            try Self.requireBinding(db, binding: binding)
            var state = try Self.load(db, binding: binding)
            if state.recoverUncertainSends() { try Self.save(state, db: db) }
        }
        self.database = database; self.binding = binding
    }

    public func snapshot() throws -> RepositorySnapshot {
        let binding = binding
        return try database.read { db in try Self.load(db, binding: binding).snapshot }
    }

    public func cacheConfirmed(_ records: [DomainRecord]) throws {
        let binding = binding
        try database.write { db in
            var state = try Self.load(db, binding: binding); try state.cache(records); try Self.save(state, db: db)
        }
    }

    /// Atomic bootstrap for caller-owned disposable workspaces; reopened drafts/outbox are never replaced.
    public func seedIfEmpty(_ records: [DomainRecord]) throws {
        let binding = binding
        try database.write { db in
            var state = try Self.load(db, binding: binding)
            guard state.entities.isEmpty, state.identities.isEmpty, state.outbox.isEmpty else { return }
            try state.cache(records)
            try Self.save(state, db: db)
        }
    }

    @discardableResult public func stage(_ request: MutationRequest, entryId: DomainID, createdAt: Instant) throws -> OutboxItem {
        let binding = binding
        return try database.write { db in
            var state = try Self.load(db, binding: binding)
            let item = try state.stage(request, entryId: entryId, createdAt: createdAt)
            try Self.save(state, db: db) // Entity, identity registry and exact outbox payload commit together.
            return item
        }
    }

    public func transition(_ entryId: DomainID, to state: OutboxState, error: JSONValue?) throws {
        let binding = binding
        try database.write { db in
            var candidate = try Self.load(db, binding: binding)
            try candidate.transition(entryId, to: state, error: error); try Self.save(candidate, db: db)
        }
    }

    public func close() throws { try database.close() }

    private static func requireBinding(_ db: Database, binding: WorkspaceBinding) throws {
        guard let row = try Row.fetchOne(db, sql: "SELECT subject, workspace_id FROM next_binding WHERE singleton=1"),
              UUID(uuidString: row["subject"]) == binding.subject,
              row["workspace_id"] as String == binding.workspaceId.rawValue else { throw RepositoryError.bindingMismatch }
    }

    private static func load(_ db: Database, binding: WorkspaceBinding) throws -> RepositoryState {
        try requireBinding(db, binding: binding)
        var state = RepositoryState(binding: binding)
        let decoder = JSONDecoder()
        for row in try Row.fetchAll(db, sql: "SELECT id, kind FROM next_identity") {
            let id: String = row["id"], kind: String = row["kind"]
            guard let type = EntityKind(rawValue: kind) else { throw RepositoryError.invalidValue("identity registry") }
            _ = try DomainID(id); state.identities[id] = type
        }
        for row in try Row.fetchAll(db, sql: "SELECT id, kind, local_version, payload FROM next_entity") {
            let entity = try decoder.decode(CachedEntity.self, from: row["payload"])
            let id: String = row["id"], kind: String = row["kind"], version: Int64 = row["local_version"]
            guard entity.id.rawValue == id, entity.kind.rawValue == kind, entity.localVersion == version,
                  entity.workspaceId == binding.workspaceId, entity.confirmed != nil || entity.draft != nil,
                  version > 0, version < Int64.max, state.identities[id] == entity.kind,
                  entity.confirmed == nil || (entity.confirmed!.metadata.id == entity.id && entity.confirmed!.metadata.workspaceId == binding.workspaceId && entity.confirmed!.kind == entity.kind),
                  entity.draft == nil || entity.draft!.kind == entity.kind else { throw RepositoryError.invalidValue("cached entity") }
            state.entities[id] = entity
        }
        for row in try Row.fetchAll(db, sql: "SELECT entry_id, mutation_id, ordinal, state, attempts, payload FROM next_outbox ORDER BY ordinal") {
            let stored = try decoder.decode(StoredOutbox.self, from: row["payload"])
            let id: String = row["entry_id"], mutation: String = row["mutation_id"], ordinal: Int64 = row["ordinal"]
            let status: String = row["state"], attempts: Int64 = row["attempts"]
            guard stored.item.clientEntryId.rawValue == id, stored.item.request.mutationId.rawValue == mutation,
                  stored.order == ordinal, ordinal >= 0, ordinal < Int64.max,
                  stored.item.state.rawValue == status, stored.item.attempts == attempts, attempts >= 0,
                  stored.item.request.workspaceId == binding.workspaceId,
                  try decoder.decode(MutationRequest.self, from: stored.item.requestBytes) == stored.item.request else { throw RepositoryError.invalidValue("outbox row") }
            let associations = try String.fetchAll(db,
                sql: "SELECT entity_id FROM next_outbox_affected WHERE entry_id = ?", arguments: [id])
            guard Set(associations) == stored.affectedIds,
                  stored.affectedIds.contains(stored.item.request.entityId.rawValue) else {
                throw RepositoryError.invalidValue("outbox associations")
            }
            state.outbox[id] = stored; state.nextOrder = max(state.nextOrder, ordinal + 1)
        }
        return state
    }

    private static func saveAssociations(_ row: StoredOutbox, db: Database) throws {
        for id in row.affectedIds.sorted() {
            try db.execute(sql: "INSERT INTO next_outbox_affected(entry_id, entity_id) VALUES(?, ?)",
                           arguments: [row.item.clientEntryId.rawValue, id])
        }
    }

    private static func save(_ state: RepositoryState, db: Database) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Load/reduce/save all happen inside one SQLite write transaction, including between store instances.
        for (id, kind) in state.identities {
            try db.execute(sql: "INSERT OR IGNORE INTO next_identity(id, kind) VALUES(?, ?)", arguments: [id, kind.rawValue])
        }
        try db.execute(sql: "DELETE FROM next_outbox; DELETE FROM next_entity")
        for entity in state.entities.values {
            try db.execute(sql: "INSERT INTO next_entity(id, kind, local_version, payload) VALUES(?, ?, ?, ?)",
                           arguments: [entity.id.rawValue, entity.kind.rawValue, entity.localVersion, try encoder.encode(entity)])
        }
        for row in state.outbox.values.sorted(by: { $0.order < $1.order }) {
            try db.execute(sql: "INSERT INTO next_outbox(entry_id, mutation_id, ordinal, state, attempts, payload) VALUES(?, ?, ?, ?, ?, ?)",
                arguments: [row.item.clientEntryId.rawValue, row.item.request.mutationId.rawValue, row.order, row.item.state.rawValue,
                            row.item.attempts, try encoder.encode(row)])
            try saveAssociations(row, db: db)
        }
    }
}
