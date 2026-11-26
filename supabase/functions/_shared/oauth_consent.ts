import { AuthorizationError, createAuthenticator, type AuthorizedAccess, type AuthTransaction } from "./auth.ts";
import { DomainError } from "./domain_error.ts";
import { object, payloadHash, strictJson, validateSchema } from "./mutation_json.ts";
import { PostgresAuthTransaction, type ConnectionGrant } from "./postgres_auth.ts";
import { type OAuthProvider, validateProviderRedirect } from "./oauth_provider.ts";

function reject(code = "consent_restart_required", status = 409): never {
  throw new DomainError(status, { code, message: code, retryable: status === 503 });
}
function postgresTx(tx: AuthTransaction): PostgresAuthTransaction {
  if (!(tx instanceof PostgresAuthTransaction)) throw new AuthorizationError("authorization_unavailable", 503);
  return tx;
}
function permitsNewGrant(provider: string, grant: ConnectionGrant): boolean {
  if (provider !== "gemini" && provider !== "muse") return true;
  return grant.includeInbox && grant.projectIds.length === 0 && grant.capabilities.length === 2 &&
    grant.capabilities.includes("read") && grant.capabilities.includes("routine_write");
}

/** Provider approval and SQL cannot be one transaction. Ambiguous outcomes fail closed. */
export function createOAuthConsentGateway(
  auth: ReturnType<typeof createAuthenticator>, provider: OAuthProvider,
) {
  return async (request: Request): Promise<Response> => {
    const match = /^\/v2\/consent\/([^/]+)(?:\/(approve|deny))?$/.exec(new URL(request.url).pathname);
    const headers = { "Cache-Control": "no-store" };
    try {
      if (!match || (match[2] ? request.method !== "POST" : request.method !== "GET")) reject("not_found", 404);
      const id = decodeURIComponent(match[1]);
      // Provider authorization IDs are opaque, but never controls or path separators.
      if (!/^[A-Za-z0-9._:-]{1,200}$/.test(id)) reject("invalid_request", 400);
      const identity = await auth.authenticate(request);
      const authorization = request.headers.get("Authorization")!;
      const owner = <T>(body: (access: AuthorizedAccess, tx: PostgresAuthTransaction) => Promise<T>) =>
        auth.withAuthorization(identity, { action: "owner", mutation: true },
          (access, tx) => body(access, postgresTx(tx)));
      const bound = async (access: AuthorizedAccess, tx: PostgresAuthTransaction) => {
        const rows = await tx.sql`SELECT * FROM next_private.oauth_consents
          WHERE authorization_id=${id} FOR UPDATE`;
        if (rows.length !== 1) reject("not_found", 404);
        const row = rows[0];
        if (row.owner_user_id !== access.subjectUserId || row.workspace_id !== access.workspaceId ||
          row.owner_session_id !== tx.ownerSessionId()) reject("forbidden", 403);
        if (!provider.permitsBinding(row.client_id, row.redirect_uri, row.provider)) reject();
        return row;
      };

      if (!match[2]) {
        // Check owner/session before contacting the provider, including remembered-consent redirects.
        const prior = await owner(async (_access, tx) => {
          const rows = await tx.sql`SELECT authorization_id FROM next_private.oauth_consents WHERE authorization_id=${id}`;
          if (!rows.length) return null;
          const row = await bound(_access, tx);
          if (row.state !== "pending" || row.expires_at <= new Date()) reject();
          return row;
        });
        let row = prior;
        if (!row) {
          const details = await provider.details(id, authorization);
          if ("restartRequired" in details) reject();
          if ("redirectUrl" in details) {
            // Provider remembered consent is not fresh Next application consent. Never create/reactivate a grant.
            return Response.json({ providerRedirectUrl: details.redirectUrl, applicationGrantUnchanged: true }, { headers });
          }
          row = await owner(async (access, tx) => {
            if (details.authorizationId !== id) reject("forbidden", 403);
            if (details.ownerUserId !== access.subjectUserId) reject("not_found", 404);
            await tx.sql`INSERT INTO next_private.oauth_consents
              (authorization_id,owner_user_id,owner_session_id,workspace_id,client_id,client_name,provider,redirect_uri,scopes,nonce,expires_at)
              VALUES (${id},${access.subjectUserId}::uuid,${tx.ownerSessionId()}::uuid,${access.workspaceId},
                ${details.clientId},${details.clientName},${details.provider},${details.redirectUri},${tx.sql.array(details.scopes)}::text[],
                ${crypto.randomUUID()}::uuid,clock_timestamp()+interval '10 minutes') ON CONFLICT DO NOTHING`;
            const saved = await bound(access, tx);
            if (saved.state !== "pending" || saved.expires_at <= new Date() || saved.client_id !== details.clientId ||
              saved.provider !== details.provider || saved.redirect_uri !== details.redirectUri) reject();
            return saved;
          });
        }
        return Response.json({ authorizationRequestId: id, clientId: row.client_id, clientName: row.client_name, provider: row.provider,
          registeredRedirectUri: row.redirect_uri, requestedOAuthScopes: row.scopes,
          consentNonce: row.nonce, workspaceId: row.workspace_id, expiresAt: row.expires_at.toISOString() }, { headers });
      }

      const body = object(strictJson(await request.text()));
      if (match[2] === "deny") {
        if (Object.keys(body).length !== 1 || typeof body.consentNonce !== "string") reject("invalid_request", 400);
        const registered = await owner(async (access, tx) => {
          const row = await bound(access, tx);
          if (row.state !== "pending" || row.nonce !== body.consentNonce || row.expires_at <= new Date()) reject();
          await tx.sql`UPDATE next_private.oauth_consents SET state='denied' WHERE authorization_id=${id}`;
          return String(row.redirect_uri);
        });
        const redirectUrl = validateProviderRedirect(await provider.consent(id, "deny", authorization, registered), registered);
        return Response.json({ redirectUrl, denied: true }, { headers });
      }

      validateSchema(body, "CreateConnection");
      const data = object(body.data);
      if (!["chatgpt", "gemini", "muse"].includes(String(data.provider)) || data.authorizationRequestId !== id) reject("invalid_request", 400);
      const grantData = object(data.grant), projects = object(grantData.projects);
      const grant: ConnectionGrant = { capabilities: grantData.capabilities as ConnectionGrant["capabilities"],
        projectIds: projects.projectIds as string[], includeInbox: projects.includeInbox as boolean };
      const hash = await payloadHash(body);
      const receiptFor = async (access: AuthorizedAccess, tx: PostgresAuthTransaction) => {
        const rows = await tx.sql`SELECT * FROM next_private.mutation_receipts
          WHERE workspace_id=${access.workspaceId} AND principal_id=${access.actorId} AND mutation_id=${String(body.mutationId)}`;
        if (rows.length !== 1 || rows[0].payload_sha256 !== hash || rows[0].action !== "create_connection" ||
          rows[0].entity_id !== body.entityId) reject("idempotency_payload_mismatch");
        const r = rows[0];
        return { receiptId: r.receipt_id, mutationId: r.mutation_id, workspaceId: r.workspace_id, actorId: r.actor_id,
          action: r.action, entityType: r.entity_type, entityId: r.entity_id, beforeRevision: Number(r.before_revision),
          afterRevision: Number(r.after_revision), changeId: r.change_id, sequence: Number(r.sequence),
          committedAt: r.committed_at.toISOString(), outcome: r.outcome, payloadSha256: r.payload_sha256 };
      };
      const staged = await owner(async (access, tx) => {
        const row = await bound(access, tx);
        if (body.workspaceId !== access.workspaceId || data.clientId !== row.client_id ||
          data.consentNonce !== row.nonce || data.provider !== row.provider) {
          reject("forbidden", 403);
        }
        if (row.state === "consumed") {
          if (row.mutation_id !== body.mutationId || row.connection_id !== body.entityId || row.payload_sha256 !== hash) {
            reject("idempotency_payload_mismatch");
          }
          return { receipt: await receiptFor(access, tx), registered: String(row.redirect_uri) };
        }
        if (row.state !== "pending" || row.expires_at <= new Date()) reject();
        // Apply current policy only to fresh consent; authenticated historical receipts remain replayable.
        if (!permitsNewGrant(String(row.provider), grant)) reject("forbidden", 403);
        for (const projectId of grant.projectIds) {
          if ((await tx.getResource(projectId))?.entityType !== "project") reject("forbidden", 403);
        }
        const conflicting = await tx.sql`SELECT 1 FROM next_private.mutation_receipts
          WHERE workspace_id=${access.workspaceId} AND principal_id=${access.actorId} AND mutation_id=${String(body.mutationId)}`;
        const connections = await tx.sql`SELECT 1 FROM next_private.connections
          WHERE workspace_id=${access.workspaceId} AND client_id=${String(data.clientId)} AND status='active'`;
        if (conflicting.length || connections.length) reject("connection_already_exists");
        await tx.sql`UPDATE next_private.oauth_consents SET state='approving',mutation_id=${String(body.mutationId)},
          connection_id=${String(body.entityId)},payload_sha256=${hash} WHERE authorization_id=${id}`;
        return { receipt: null, registered: String(row.redirect_uri) };
      });
      if (staged.receipt) {
        // Do not persist or reissue provider authorization codes; a lost redirect requires reconnecting.
        return Response.json({ receipt: staged.receipt, replayed: true, reconnectRequired: true }, { headers });
      }
      let redirectUrl: string;
      try {
        redirectUrl = validateProviderRedirect(await provider.consent(id, "approve", authorization, staged.registered), staged.registered);
        const receipt = await owner(async (access, tx) => {
          const row = await bound(access, tx);
          if (row.state !== "approving" || row.expires_at <= new Date() || row.payload_sha256 !== hash ||
            row.nonce !== data.consentNonce || row.client_id !== data.clientId || row.provider !== data.provider ||
            row.mutation_id !== body.mutationId || row.connection_id !== body.entityId) reject();
          const result = await tx.createConnection({ connectionId: String(body.entityId), provider: String(row.provider),
            clientId: String(data.clientId), grant });
          const receiptId = crypto.randomUUID(), changeId = crypto.randomUUID();
          await tx.recordMutationReceipt({ receiptId, changeId, mutationId: String(body.mutationId), actorId: access.actorId,
            action: "create_connection", entityId: String(body.entityId), entityType: "connection",
            beforeRevision: 0, afterRevision: 1, sequence: result.sequence, payloadSha256: hash });
          const [meta] = await tx.sql`SELECT created_at,updated_at,deleted_at FROM next_private.entities
            WHERE workspace_id=${access.workspaceId} AND id=${String(body.entityId)}`;
          const record = { createdAt: meta.created_at.toISOString(), updatedAt: meta.updated_at.toISOString(),
            deletedAt: meta.deleted_at?.toISOString() ?? null, schedule: null, id: body.entityId, workspaceId: access.workspaceId, revision: 1,
            provider: row.provider, clientId: data.clientId, grant: grantData, grantVersion: 1, status: "active", revokedAt: null };
          validateSchema(record, "Connection");
          await tx.sql`INSERT INTO next_private.change_events
            (workspace_id,change_id,sequence,entity_id,revision,kind,record,committed_at,expires_at)
            VALUES (${access.workspaceId},${changeId},${result.sequence},${String(body.entityId)},1,'upsert',
              ${tx.sql.json(record)}::jsonb,transaction_timestamp(),transaction_timestamp()+interval '2160 hours')`;
          await tx.sql`UPDATE next_private.oauth_consents SET state='consumed' WHERE authorization_id=${id}`;
          return await receiptFor(access, tx);
        });
        return Response.json({ receipt, redirectUrl }, { headers });
      } catch {
        // Provider success cannot be rolled back. No retry may silently call approve again or mint a grant.
        await owner(async (access, tx) => {
          await bound(access, tx);
          await tx.sql`UPDATE next_private.oauth_consents SET state='indeterminate'
            WHERE authorization_id=${id} AND state='approving' AND payload_sha256=${hash}`;
        }).catch(() => {}); // Session revocation also leaves 'approving' fail-closed.
        reject();
      }
    } catch (error) {
      if (error instanceof DomainError) return Response.json(error.body, { status: error.status, headers });
      const code = error instanceof AuthorizationError ?
        (error.status === 401 ? "unauthenticated" : error.code) : "temporarily_unavailable";
      const status = error instanceof AuthorizationError ? error.status : 503;
      return Response.json({ code, message: code, retryable: status === 503 },
        { status, headers: { ...headers, ...(status === 401 ? { "WWW-Authenticate": "Bearer" } : {}) } });
    }
  };
}

export type OAuthConsentGateway = ReturnType<typeof createOAuthConsentGateway>;
