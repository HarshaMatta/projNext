import { AuthorizationError, type AuthorizedAccess, type AuthTransaction } from "./auth.ts";
import { DomainError } from "./domain_error.ts";
import { payloadHash, strictJson, validateSchema } from "./mutation_json.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import { formatConnection } from "./runs_endpoints.ts";
import { TaskMutationEngine } from "./task_mutations.ts";

function conflict(code: string, message: string): never {
  throw new DomainError(409, { code, message, retryable: false });
}

export async function handleRevokeConnection(
  request: Request, access: AuthorizedAccess, tx: AuthTransaction, connectionId: string,
): Promise<Response> {
  if (access.actorKind !== "owner") throw new AuthorizationError("owner_required", 403);
  if (!(tx instanceof PostgresAuthTransaction)) throw new AuthorizationError("authorization_unavailable", 503);
  const body = validateSchema(strictJson(await request.text()), "RevokeConnection");
  if (body.workspaceId !== access.workspaceId) throw new AuthorizationError("forbidden", 403);
  if (body.entityId !== connectionId) throw new AuthorizationError("invalid_request", 400);

  const mutationId = String(body.mutationId), hash = await payloadHash(body);
  const engine = new TaskMutationEngine(tx, access);
  const headers = { "Cache-Control": "no-store" };
  const replay = await engine.readReceipt(mutationId);
  if (replay) {
    if (replay.payloadSha256 !== hash || replay.action !== "revoke_connection" || replay.entityId !== connectionId) {
      conflict("idempotency_payload_mismatch", "Mutation ID belongs to another operation.");
    }
    return Response.json(replay, { headers });
  }

  const [connection] = await tx.sql`SELECT status FROM next_private.connections
    WHERE workspace_id=${access.workspaceId} AND id=${connectionId} FOR UPDATE`;
  if (!connection) throw new AuthorizationError("not_found", 404);
  const [entity] = await tx.sql`SELECT revision FROM next_private.entities
    WHERE workspace_id=${access.workspaceId} AND id=${connectionId}
      AND deleted_at IS NULL AND purged_at IS NULL FOR UPDATE`;
  if (!entity) throw new AuthorizationError("not_found", 404);
  if (Number(entity.revision) !== body.expectedRevision || connection.status !== "active") {
    conflict("revision_conflict", "This connection has changed. Refresh and try again.");
  }

  const { revision } = await tx.revokeConnection(connectionId);
  const [row] = await tx.sql`SELECT c.*, e.revision, e.created_at, e.updated_at, e.deleted_at
    FROM next_private.connections c JOIN next_private.entities e USING (workspace_id, id)
    WHERE c.workspace_id=${access.workspaceId} AND c.id=${connectionId}`;
  const projects = await tx.sql`SELECT project_id FROM next_private.connection_projects
    WHERE workspace_id=${access.workspaceId} AND connection_id=${connectionId} ORDER BY project_id`;
  const record = validateSchema(formatConnection(row, projects.map((project) => String(project.project_id))), "Connection");
  const [allocated] = await tx.sql`SELECT next_private.allocate_sequence(${access.workspaceId}) AS sequence`;
  const changeId = crypto.randomUUID(), receiptId = crypto.randomUUID();
  const sequence = Number(allocated.sequence);
  await tx.recordMutationReceipt({ receiptId, changeId, mutationId, actorId: access.actorId,
    action: "revoke_connection", entityId: connectionId, entityType: "connection",
    beforeRevision: Number(entity.revision), afterRevision: revision, sequence, payloadSha256: hash });
  await tx.sql`INSERT INTO next_private.change_events
    (workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at)
    VALUES (${access.workspaceId}, ${changeId}, ${sequence}, ${connectionId}, ${revision}, 'upsert',
      ${tx.sql.json(record)}::jsonb, transaction_timestamp(), transaction_timestamp()+interval '2160 hours')`;
  return Response.json(await engine.readReceipt(mutationId), { headers });
}
