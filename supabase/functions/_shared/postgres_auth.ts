import type {
  ParameterOrFragment,
  PendingQuery,
  Row,
  Sql,
  TransactionSql,
} from "postgres";
// postgres 3.4.8's TransactionSql uses Omit, which drops Sql's call signatures.
// Restore only the runtime tagged-query signature, not pool lifecycle methods.
export type TransactionQuery = TransactionSql & {
  <T extends readonly object[] = Row[]>(
    template: TemplateStringsArray,
    ...parameters: readonly ParameterOrFragment<never>[]
  ): PendingQuery<T>;
};
import {
  type AuthStore,
  type AuthTransaction,
  type ConnectionRecord,
  type DatabaseIdentity,
  type ResourceRecord,
  type SessionRecord,
  type WorkspaceRecord,
} from "./auth.ts";

export interface ConnectionGrant {
  capabilities: readonly ("read" | "routine_write" | "submit_proposals")[];
  projectIds: readonly string[];
  includeInbox: boolean;
}

export async function loadEffectiveConnectionScope(
  sql: TransactionQuery,
  workspaceId: string,
  connectionId: string,
  grantVersion: number,
) {
  const projects = await sql`SELECT project_id FROM next_private.connection_projects
    WHERE workspace_id = ${workspaceId} AND connection_id = ${connectionId}
    ORDER BY project_id`;
  const planningRows = await sql`SELECT settings FROM next_private.planning_access
    WHERE workspace_id = ${workspaceId} AND connection_id = ${connectionId}
      AND grant_version = ${grantVersion} FOR SHARE`;
  const planningSettings = planningRows[0]?.settings as Record<string, unknown> | undefined;
  const canCreateProjects = Boolean(planningSettings?.createProjects);
  const manageCreatedProjects = Boolean(planningSettings?.manageCreatedProjects);
  const assistantRows = await sql`SELECT ap.project_id FROM next_private.assistant_projects ap
    JOIN next_private.entities e ON e.workspace_id = ap.workspace_id AND e.id = ap.project_id
    WHERE ap.workspace_id = ${workspaceId} AND ap.connection_id = ${connectionId}
      AND e.deleted_at IS NULL AND e.purged_at IS NULL
    ORDER BY ap.project_id`;
  const grantedIds = projects.map((p) => String(p.project_id));
  const assistantIds = assistantRows.map((p) => String(p.project_id));
  const effectiveProjectIds = manageCreatedProjects
    ? [...new Set([...grantedIds, ...assistantIds])].sort()
    : grantedIds;
  return {
    projectIds: effectiveProjectIds,
    canCreateProjects,
    manageCreatedProjects,
    assistantProjectIds: assistantIds,
  };
}

/** Trusted server adapter, never construct from request database/context parameters.
 * Pool login must be a non-superuser, NOBYPASSRLS member of next_gateway.
 * A callback runs on the same connection/transaction as all authorization locks.
 */
export class PostgresAuthStore implements AuthStore {
  constructor(
    private readonly pool: Sql,
    private readonly timeoutMs = 5000,
  ) {
    if (
      !Number.isSafeInteger(timeoutMs) || timeoutMs < 1 || timeoutMs > 30000
    ) {
      throw new TypeError("Authorization timeout must be 1..30000ms");
    }
  }

  async transaction<T>(
    body: (tx: PostgresAuthTransaction) => Promise<T>,
  ): Promise<T> {
    return await this.pool.begin(async (transaction) => {
      const sql = transaction as TransactionQuery;
      // Transaction-local settings reset on COMMIT and ROLLBACK, including a reused pool connection.
      await sql`SET LOCAL ROLE next_gateway`;
      await sql`SELECT set_config('next.subject', '', true),
        set_config('next.workspace', '', true),
        set_config('lock_timeout', ${String(this.timeoutMs)}, true),
        set_config('statement_timeout', ${String(this.timeoutMs)}, true),
        set_config('idle_in_transaction_session_timeout', ${
        String(this.timeoutMs)
      }, true)`;
      const tx = new PostgresAuthTransaction(sql);
      try {
        return await body(tx);
      } finally {
        tx.finish();
      }
    }) as T;
  }
}

/** SQL is for trusted, already-authorized domain callbacks only; it is not an HTTP query API. */
export class PostgresAuthTransaction implements AuthTransaction {
  #live = true;
  #session: SessionRecord | null = null;
  #identity: DatabaseIdentity | null = null;
  constructor(readonly sql: TransactionQuery) {}

  finish(): void {
    this.#live = false;
  }
  /** Only trusted consent code may bind a durable nonce to the locked owner session. */
  ownerSessionId(): string {
    this.identity();
    if (!this.#session || this.#session.clientId !== null) throw new Error("Owner session required");
    return this.#session.id;
  }
  private assertLive(): void {
    if (!this.#live) throw new Error("Authorization transaction has ended");
  }
  private identity(): DatabaseIdentity {
    this.assertLive();
    if (!this.#identity) {
      throw new Error("Authorization context is not established");
    }
    return this.#identity;
  }
  async lockSession(
    id: string,
    verifiedSubjectUserId: string,
    verifiedClientId: string | null,
  ): Promise<SessionRecord | null> {
    this.assertLive();
    if (this.#session) throw new Error("Session already bound");
    const rows = await this.sql`
      SELECT id::text, user_id::text, oauth_client_id::text,
        extract(epoch from not_after)::double precision AS expires_at
      FROM next_private.lock_auth_session(
        ${id}::uuid, ${verifiedSubjectUserId}::uuid, ${verifiedClientId}::text)`;
    if (rows.length !== 1) return null;
    const row = rows[0];
    // Exact provider UUID client binding. URL external IDs remain schema-supported,
    // but cannot authorize against this provider metadata version.
    if (
      row.id !== id || row.user_id !== verifiedSubjectUserId ||
      row.oauth_client_id !== verifiedClientId
    ) return null;
    const expiresAt = row.expires_at === null
      ? null
      : Math.floor(Number(row.expires_at));
    if (expiresAt !== null && !Number.isSafeInteger(expiresAt)) return null;
    return this.#session = {
      id: row.id,
      subjectUserId: row.user_id,
      clientId: row.oauth_client_id,
      revokedAt: null,
      expiresAt,
    };
  }
  async getWorkspaceOwnedBy(
    subjectUserId: string,
    verifiedIssuer: string,
  ): Promise<WorkspaceRecord | null> {
    this.assertLive();
    if (!this.#session || this.#session.subjectUserId !== subjectUserId) {
      throw new Error("Verified session required before tenant bootstrap");
    }
    await this.sql`SELECT set_config('next.subject', ${subjectUserId}, true)`;
    // A backend JWT subject is the UUID of its auth.users row. Preserve the
    // issuer too, so a reused subject from another issuer cannot open this store.
    const binding = () => this.sql`SELECT issuer FROM next_private.account_identities
      WHERE user_id = ${subjectUserId}::uuid`;
    let identity = await binding();
    if (!identity.length) {
      if (this.#session.clientId === null) {
        await this.sql`INSERT INTO next_private.accounts(user_id) VALUES (${subjectUserId}::uuid)
          ON CONFLICT (user_id) DO NOTHING`;
      }
      await this.sql`INSERT INTO next_private.account_identities(user_id, issuer)
        SELECT user_id, ${verifiedIssuer} FROM next_private.accounts WHERE user_id = ${subjectUserId}::uuid
        ON CONFLICT (user_id) DO NOTHING`;
      identity = await binding();
    }
    if (identity[0]?.issuer !== verifiedIssuer) return null;

    const workspace = () => this.sql`SELECT id, owner_user_id::text FROM next_private.workspaces
      WHERE owner_user_id = ${subjectUserId}::uuid`;
    let rows = await workspace();
    if (!rows.length && this.#session.clientId === null) {
      const id = "workspace-" + subjectUserId;
      await this.sql`SELECT set_config('next.workspace', ${id}, true)`;
      await this.sql`INSERT INTO next_private.workspaces(id, owner_user_id)
        VALUES (${id}, ${subjectUserId}::uuid) ON CONFLICT (owner_user_id) DO NOTHING`;
      rows = await workspace();
    }
    return rows.length === 1
      ? { id: rows[0].id, ownerUserId: rows[0].owner_user_id }
      : null;
  }
  async setLocalIdentity(identity: DatabaseIdentity): Promise<void> {
    this.assertLive();
    if (
      !this.#session || identity.subjectUserId !== this.#session.subjectUserId
    ) {
      throw new Error("Session identity mismatch");
    }
    const rows = await this.sql`SELECT id FROM next_private.workspaces
      WHERE id = ${identity.workspaceId} AND owner_user_id = ${identity.subjectUserId}::uuid`;
    if (rows.length !== 1) throw new Error("Workspace ownership required");
    await this
      .sql`SELECT set_config('next.workspace', ${identity.workspaceId}, true)`;
    this.#identity = Object.freeze({ ...identity });
  }
  async lockConnection(
    subjectUserId: string,
    clientId: string,
  ): Promise<ConnectionRecord | null> {
    const identity = this.identity();
    if (
      subjectUserId !== identity.subjectUserId ||
      clientId !== this.#session?.clientId
    ) {
      throw new Error("Connection identity mismatch");
    }
    // Lock parent before reading association rows. All association writers use the same parent lock.
    const rows = await this.sql`SELECT c.* FROM next_private.connections c
      WHERE c.workspace_id = ${identity.workspaceId} AND c.client_id = ${clientId}
        AND c.status = 'active' FOR UPDATE OF c`;
    if (rows.length !== 1) return null;
    const row = rows[0];
    const metadata = await this.sql`SELECT id FROM next_private.entities
      WHERE workspace_id = ${identity.workspaceId} AND id = ${row.id}
      AND deleted_at IS NULL AND purged_at IS NULL FOR SHARE`;
    if (metadata.length !== 1) return null;
    const scope = await loadEffectiveConnectionScope(
      this.sql,
      identity.workspaceId,
      row.id,
      Number(row.grant_version),
    );
    return {
      id: row.id,
      subjectUserId,
      workspaceId: row.workspace_id,
      clientId: row.client_id,
      provider: row.provider,
      status: row.status,
      revokedAt: row.revoked_at?.toISOString() ?? null,
      grantVersion: Number(row.grant_version),
      capabilities: row.capabilities,
      projectIds: scope.projectIds,
      includeInbox: row.include_inbox,
      canCreateProjects: scope.canCreateProjects,
      manageCreatedProjects: scope.manageCreatedProjects,
      assistantProjectIds: scope.assistantProjectIds,
    };
  }
  async getResource(id: string): Promise<ResourceRecord | null> {
    const { workspaceId } = this.identity();
    const rows = await this.sql`SELECT entity_type FROM next_private.entities
      WHERE workspace_id = ${workspaceId} AND id = ${id}
        AND deleted_at IS NULL AND purged_at IS NULL FOR SHARE`;
    if (rows.length !== 1) return null;
    const kind = rows[0].entity_type;
    if (kind === "project") {
      return { id, workspaceId, entityType: kind, projectId: id };
    }
    if (kind === "task") {
      const tasks = await this.sql`SELECT project_id FROM next_private.tasks
        WHERE workspace_id = ${workspaceId} AND id = ${id} FOR SHARE`;
      return tasks.length === 1
        ? { id, workspaceId, entityType: kind, projectId: tasks[0].project_id }
        : null;
    }
    if (kind === "work_session") {
      const sessions = await this
        .sql`SELECT task_id FROM next_private.work_sessions
        WHERE workspace_id = ${workspaceId} AND id = ${id} FOR SHARE`;
      return sessions.length === 1
        ? {
          id,
          workspaceId,
          entityType: kind,
          projectId: null,
          taskId: sessions[0].task_id,
        }
        : null;
    }
    return null;
  }

  async lockMutationWorkspace(): Promise<void> {
    const { workspaceId } = this.identity();
    const rows = await this.sql`SELECT id FROM next_private.workspaces
      WHERE id = ${workspaceId} FOR UPDATE`;
    if (rows.length !== 1) throw new Error("Verified workspace required");
  }

  private async lockOwnedConnection(connectionId: string): Promise<string> {
    const { workspaceId } = this.identity();
    if (this.#session?.clientId !== null) {
      throw new Error("Owner session required");
    }
    const rows = await this.sql`SELECT id FROM next_private.connections
      WHERE workspace_id = ${workspaceId} AND id = ${connectionId}
        AND status = 'active' FOR UPDATE`;
    if (rows.length !== 1) throw new Error("Active owned connection required");
    return workspaceId;
  }
  private async advanceConnectionRevision(
    workspaceId: string,
    id: string,
  ): Promise<number> {
    const rows = await this.sql`UPDATE next_private.entities
      SET revision = revision + 1, updated_at = clock_timestamp()
      WHERE workspace_id = ${workspaceId} AND id = ${id}
        AND deleted_at IS NULL AND purged_at IS NULL RETURNING revision`;
    if (rows.length !== 1) throw new Error("Live connection metadata required");
    return Number(rows[0].revision);
  }

  /** Local owner grant management only. No OAuth consent/refresh or domain mutation service. */
  async replaceConnectionGrant(connectionId: string, grant: ConnectionGrant) {
    if (
      !Array.isArray(grant.capabilities) ||
      !grant.capabilities.includes("read") ||
      grant.capabilities.some((c) =>
        !["read", "routine_write", "submit_proposals"].includes(c)
      ) ||
      !Array.isArray(grant.projectIds) ||
      typeof grant.includeInbox !== "boolean" ||
      (!grant.projectIds.length && !grant.includeInbox)
    ) {
      throw new TypeError("Invalid connection grant");
    }
    const workspaceId = await this.lockOwnedConnection(connectionId);
    for (const id of [...new Set(grant.projectIds)].sort()) {
      const project = await this.getResource(id);
      if (project?.entityType !== "project") {
        throw new Error("Live owned project required");
      }
    }
    await this.sql`DELETE FROM next_private.connection_projects
      WHERE workspace_id = ${workspaceId} AND connection_id = ${connectionId}`;
    for (const id of [...new Set(grant.projectIds)].sort()) {
      await this
        .sql`INSERT INTO next_private.connection_projects(workspace_id, connection_id, project_id)
        VALUES (${workspaceId}, ${connectionId}, ${id})`;
    }
    const rows = await this.sql`UPDATE next_private.connections SET
      capabilities = ${
      this.sql.array([...new Set(grant.capabilities)])
    }::text[],
      include_inbox = ${grant.includeInbox}, grant_version = grant_version + 1
      WHERE workspace_id = ${workspaceId} AND id = ${connectionId} RETURNING grant_version`;
    return {
      grantVersion: Number(rows[0].grant_version),
      revision: await this.advanceConnectionRevision(workspaceId, connectionId),
    };
  }
  async revokeConnection(connectionId: string) {
    const workspaceId = await this.lockOwnedConnection(connectionId);
    const rows = await this
      .sql`UPDATE next_private.connections SET status = 'revoked',
      revoked_at = clock_timestamp(), grant_version = grant_version + 1
      WHERE workspace_id = ${workspaceId} AND id = ${connectionId} RETURNING grant_version`;
    return {
      grantVersion: Number(rows[0].grant_version),
      revision: await this.advanceConnectionRevision(workspaceId, connectionId),
    };
  }

  async createConnection(params: {
    connectionId: string;
    provider: string;
    clientId: string;
    grant: ConnectionGrant;
  }): Promise<{
    connectionId: string;
    grantVersion: number;
    revision: number;
    sequence: number;
  }> {
    const { workspaceId } = this.identity();
    if (this.#session?.clientId !== null) {
      throw new Error("Owner session required");
    }
    if (
      !Array.isArray(params.grant.capabilities) ||
      !params.grant.capabilities.includes("read") ||
      params.grant.capabilities.some((c) =>
        !["read", "routine_write", "submit_proposals"].includes(c)
      ) ||
      !Array.isArray(params.grant.projectIds) ||
      typeof params.grant.includeInbox !== "boolean" ||
      (!params.grant.projectIds.length && !params.grant.includeInbox)
    ) {
      throw new TypeError("Invalid connection grant");
    }

    for (const id of [...new Set(params.grant.projectIds)].sort()) {
      const project = await this.getResource(id);
      if (project?.entityType !== "project") {
        throw new Error("Live owned project required");
      }
    }

    await this.sql`INSERT INTO next_private.entities (
      workspace_id, id, entity_type, revision
    ) VALUES (
      ${workspaceId}, ${params.connectionId}, 'connection', 1
    )`;

    const rows = await this.sql`INSERT INTO next_private.connections (
      workspace_id, id, provider, client_id, capabilities, include_inbox, grant_version, status
    ) VALUES (
      ${workspaceId}, ${params.connectionId}, ${params.provider}, ${params.clientId},
      ${this.sql.array([...new Set(params.grant.capabilities)])}::text[],
      ${params.grant.includeInbox}, 1, 'active'
    ) RETURNING grant_version`;

    for (const id of [...new Set(params.grant.projectIds)].sort()) {
      await this.sql`INSERT INTO next_private.connection_projects (
        workspace_id, connection_id, project_id
      ) VALUES (
        ${workspaceId}, ${params.connectionId}, ${id}
      )`;
    }

    const [seqRow] = await this
      .sql`SELECT next_private.allocate_sequence(${workspaceId}) AS seq`;

    return {
      connectionId: params.connectionId,
      grantVersion: Number(rows[0].grant_version),
      revision: 1,
      sequence: Number(seqRow.seq),
    };
  }

  async listConnections(): Promise<ConnectionRecord[]> {
    const { workspaceId, subjectUserId } = this.identity();
    if (this.#session?.clientId !== null) {
      throw new Error("Owner session required");
    }
    const rows = await this.sql`
      SELECT c.*, e.revision, e.created_at, e.updated_at
      FROM next_private.connections c
      JOIN next_private.entities e ON e.workspace_id = c.workspace_id AND e.id = c.id
      WHERE c.workspace_id = ${workspaceId}
        AND e.deleted_at IS NULL AND e.purged_at IS NULL
      ORDER BY e.created_at DESC
    `;
    if (!rows.length) return [];
    const connIds = rows.map((r) => r.id);
    const projRows = await this.sql`
      SELECT connection_id, project_id
      FROM next_private.connection_projects
      WHERE workspace_id = ${workspaceId} AND connection_id = ANY(${
      this.sql.array(connIds)
    }::text[])
      ORDER BY project_id
    `;
    const projsByConn = new Map<string, string[]>();
    for (const pr of projRows) {
      const list = projsByConn.get(pr.connection_id) ?? [];
      list.push(pr.project_id);
      projsByConn.set(pr.connection_id, list);
    }
    return rows.map((r) => ({
      id: r.id,
      subjectUserId,
      workspaceId: r.workspace_id,
      clientId: r.client_id,
      status: r.status,
      revokedAt: r.revoked_at ? r.revoked_at.toISOString() : null,
      grantVersion: Number(r.grant_version),
      capabilities: r.capabilities,
      projectIds: projsByConn.get(r.id) ?? [],
      includeInbox: r.include_inbox,
      provider: r.provider,
      revision: Number(r.revision),
      schedule: r.schedule,
      createdAt: r.created_at ? (r.created_at instanceof Date ? r.created_at.toISOString() : String(r.created_at)) : undefined,
      updatedAt: r.updated_at ? (r.updated_at instanceof Date ? r.updated_at.toISOString() : String(r.updated_at)) : undefined,
    }));
  }

  async recordMutationReceipt(params: {
    receiptId: string;
    mutationId: string;
    actorId: string;
    action: string;
    entityId: string;
    entityType: string;
    beforeRevision: number;
    afterRevision: number;
    changeId: string;
    sequence: number;
    payloadSha256: string;
  }): Promise<void> {
    const { workspaceId } = this.identity();
    await this.sql`INSERT INTO next_private.mutation_receipts (
      workspace_id, principal_id, mutation_id, receipt_id, actor_id, action,
      entity_id, entity_type, before_revision, after_revision, change_id,
      sequence, outcome, payload_sha256
    ) VALUES (
      ${workspaceId}, ${params.actorId}, ${params.mutationId}, ${params.receiptId},
      ${params.actorId}, ${params.action}, ${params.entityId}, ${params.entityType},
      ${params.beforeRevision}, ${params.afterRevision}, ${params.changeId},
      ${params.sequence}, 'applied', ${params.payloadSha256}
    )`;
  }
}
