import { managePlanning } from "./planning.ts";
import {
  type AuthorizedAccess,
  type AuthTransaction,
  type ConnectionRecord,
  AuthorizationError,
  createAuthenticator,
} from "./auth.ts";
import { createDomainRouter, isDomainRoute } from "./domain_endpoints.ts";
import { type ConsentStore } from "./consent.ts";
import { handleRevokeConnection } from "./connection_revocation.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import { createMcpHttpHandler, mcpResourceMetadata, type McpHttpConfig } from "./mcp_http.ts";
import type { OAuthConsentGateway } from "./oauth_consent.ts";
import { createMutationRouter, isMutationRoute } from "./mutation_endpoints.ts";
import { createSyncRouter, isSyncRoute } from "./sync_endpoints.ts";
import { handleListTaskSources } from "./source_endpoints.ts";
import { handleGetProposal, handleListProposals } from "./proposal_endpoints.ts";
import {
  handleConfigureRunSchedule,
  handleGetConnection,
  handleGetConnectionHealth,
  handleGetRun,
  handleListRuns,
} from "./runs_endpoints.ts";

const DOMAIN_ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/;
// deno-lint-ignore no-control-regex
const EXTERNAL_ID = /^[^\u0000-\u001f\u007f]{1,2048}$/;

function jsonResponse(data: unknown, status = 200, headers: HeadersInit = {}): Response {
  return Response.json(data, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "application/json",
      ...headers,
    },
  });
}

function errorResponse(code: string, message: string, status: number, retryable = false): Response {
  return jsonResponse({ code, message, retryable }, status, {
    ...(status === 401 ? { "WWW-Authenticate": "Bearer" } : {}),
  });
}

async function sha256Hex(str: string): Promise<string> {
  const data = new TextEncoder().encode(str);
  const hash = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(hash))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export async function handleGetMe(
  _request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
): Promise<Response> {
  let createdAt = "2026-11-04T20:05:00.000Z";
  if (tx instanceof PostgresAuthTransaction) {
    const rows = await tx
      .sql`SELECT created_at FROM next_private.workspaces WHERE id = ${access.workspaceId}`;
    if (rows.length === 1 && rows[0].created_at) {
      createdAt = new Date(rows[0].created_at).toISOString();
    }
  }

  const profile = {
    principal: {
      kind: access.actorKind,
      subjectUserId: access.subjectUserId,
      workspaceId: access.workspaceId,
      connectionId: access.connectionId,
      clientId: access.actorKind === "connector" && access.connectionId
        ? access.connectionId
        : null,
      actorId: access.actorId,
    },
    workspace: {
      id: access.workspaceId,
      ownerUserId: access.subjectUserId,
      kind: "personal" as const,
      createdAt,
    },
  };

  return jsonResponse(profile, 200);
}

export async function handleListConnections(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
): Promise<Response> {
  if (access.actorKind !== "owner") {
    throw new AuthorizationError("owner_required", 403);
  }

  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const limitParam = url.searchParams.get("limit");
  let limit = 100;
  if (limitParam !== null) {
    limit = Number(limitParam);
    if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) {
      throw new AuthorizationError("invalid_request", 400);
    }
  }

  let connectionRecords: ConnectionRecord[] = [];
  if (tx instanceof PostgresAuthTransaction) {
    connectionRecords = await tx.listConnections();
  }

  const items = connectionRecords.slice(0, limit).map((c) => ({
    id: c.id,
    workspaceId: c.workspaceId,
    revision: c.revision ?? 1,
    createdAt: c.createdAt ?? new Date().toISOString(),
    updatedAt: c.updatedAt ?? new Date().toISOString(),
    deletedAt: null,
    provider: c.provider ?? "apple",
    clientId: c.clientId,
    grant: {
      capabilities: c.capabilities,
      projects: {
        projectIds: [...c.projectIds],
        includeInbox: c.includeInbox,
      },
    },
    grantVersion: c.grantVersion,
    status: c.status,
    revokedAt: c.revokedAt,
    schedule: c.schedule && typeof c.schedule === "object" ? {
      owner: c.schedule.owner,
      timeZoneId: c.schedule.timeZoneId,
      localWindows: c.schedule.localWindows,
      enabled: Boolean(c.schedule.enabled),
      missedRunPolicy: c.schedule.missedRunPolicy ?? "record_missed_no_catchup_after_next_window",
    } : null,
  }));

  return jsonResponse({ items, nextPageToken: null }, 200);
}

export async function handleGetConsentDetails(
  _request: Request,
  access: AuthorizedAccess,
  consentStore: ConsentStore,
  authorizationRequestId: string,
): Promise<Response> {
  if (access.actorKind !== "owner") {
    throw new AuthorizationError("owner_required", 403);
  }

  if (!authorizationRequestId || !EXTERNAL_ID.test(authorizationRequestId)) {
    throw new AuthorizationError("invalid_request", 400);
  }

  try {
    const record = await consentStore.createConsentNonce({
      authorizationRequestId,
      ownerUserId: access.subjectUserId,
      workspaceId: access.workspaceId,
    });

    const responsePayload = {
      authorizationRequestId: record.authorizationRequestId,
      clientId: record.clientId,
      clientName: record.clientName,
      registeredRedirectUri: record.registeredRedirectUri,
      requestedOAuthScopes: record.requestedOAuthScopes,
      consentNonce: record.consentNonce,
      expiresAt: new Date(record.expiresAt).toISOString(),
    };

    return jsonResponse(responsePayload, 200);
  } catch {
    // Cross-tenant or nonexistent request -> 404 not_found
    return errorResponse("not_found", "Authorization request not found or expired", 404);
  }
}

export async function handleCreateConnection(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  consentStore: ConsentStore,
): Promise<Response> {
  if (access.actorKind !== "owner") {
    throw new AuthorizationError("owner_required", 403);
  }

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    throw new AuthorizationError("invalid_request", 400);
  }

  if (
    !body || typeof body !== "object" ||
    typeof body.mutationId !== "string" || !DOMAIN_ID.test(body.mutationId) ||
    typeof body.workspaceId !== "string" || !DOMAIN_ID.test(body.workspaceId) ||
    typeof body.entityId !== "string" || !DOMAIN_ID.test(body.entityId) ||
    body.action !== "create_connection" ||
    body.expectedRevision !== 0 ||
    !body.data || typeof body.data !== "object"
  ) {
    throw new AuthorizationError("invalid_request", 400);
  }

  // Tenant boundary verification: body workspaceId must match verified workspace
  if (body.workspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const data = body.data as Record<string, unknown>;
  if (
    typeof data.provider !== "string" || !data.provider ||
    typeof data.clientId !== "string" || !EXTERNAL_ID.test(data.clientId) ||
    typeof data.authorizationRequestId !== "string" || !EXTERNAL_ID.test(data.authorizationRequestId) ||
    typeof data.consentNonce !== "string" || !DOMAIN_ID.test(data.consentNonce) ||
    !data.grant || typeof data.grant !== "object"
  ) {
    throw new AuthorizationError("invalid_request", 400);
  }

  const grant = data.grant as Record<string, unknown>;
  if (
    !Array.isArray(grant.capabilities) ||
    !grant.capabilities.includes("read") ||
    grant.capabilities.some((c) =>
      !["read", "routine_write", "submit_proposals"].includes(c)
    ) ||
    !grant.projects || typeof grant.projects !== "object"
  ) {
    throw new AuthorizationError("invalid_request", 400);
  }

  const projects = grant.projects as Record<string, unknown>;
  if (
    !Array.isArray(projects.projectIds) ||
    projects.projectIds.some((p) => typeof p !== "string" || !DOMAIN_ID.test(p)) ||
    typeof projects.includeInbox !== "boolean" ||
    (!projects.projectIds.length && !projects.includeInbox)
  ) {
    throw new AuthorizationError("invalid_request", 400);
  }

  // Atomically consume single-use consent nonce
  const consumed = await consentStore.consumeConsentNonce({
    nonce: data.consentNonce,
    authorizationRequestId: data.authorizationRequestId,
    ownerUserId: access.subjectUserId,
    clientId: data.clientId,
  });

  if (!consumed) {
    throw new AuthorizationError("invalid_request", 400);
  }

  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }

  const payloadSha256 = await sha256Hex(JSON.stringify(body));

  const result = await tx.createConnection({
    connectionId: body.entityId,
    provider: data.provider,
    clientId: data.clientId,
    grant: {
      capabilities: grant.capabilities as ("read" | "routine_write" | "submit_proposals")[],
      projectIds: projects.projectIds as string[],
      includeInbox: projects.includeInbox,
    },
  });

  const receiptId = crypto.randomUUID();
  const changeId = crypto.randomUUID();
  const committedAt = new Date().toISOString();

  await tx.recordMutationReceipt({
    receiptId,
    mutationId: body.mutationId,
    actorId: access.actorId,
    action: "create_connection",
    entityId: body.entityId,
    entityType: "connection",
    beforeRevision: 0,
    afterRevision: 1,
    changeId,
    sequence: result.sequence,
    payloadSha256,
  });

  const receipt = {
    receiptId,
    mutationId: body.mutationId,
    workspaceId: access.workspaceId,
    actorId: access.actorId,
    action: "create_connection",
    entityType: "connection" as const,
    entityId: body.entityId,
    beforeRevision: 0,
    afterRevision: 1,
    changeId,
    sequence: result.sequence,
    committedAt,
    outcome: "applied" as const,
    payloadSha256,
  };

  return jsonResponse(receipt, 200);
}

export function createGatewayRouter(
  authenticator: ReturnType<typeof createAuthenticator>,
  consentStore?: ConsentStore,
  options: { mcp?: McpHttpConfig; mcpAuth?: ReturnType<typeof createAuthenticator>; oauthConsent?: OAuthConsentGateway } = {},
) {
  const mutationRouter = createMutationRouter(authenticator);
  const domainRouter = createDomainRouter(authenticator);
  const syncRouter = createSyncRouter(authenticator);
  const mcpHandler = createMcpHttpHandler(options.mcpAuth ?? authenticator, options.mcp);
  return async (request: Request): Promise<Response> => {
    if (isDomainRoute(request)) return await domainRouter(request);
    if (isMutationRoute(request)) return await mutationRouter(request);
    if (isSyncRoute(request)) return await syncRouter(request);
    const url = new URL(request.url);
    const method = request.method;
    const pathname = url.pathname;

    if (options.oauthConsent && /^\/v2\/consent\//.test(pathname)) return await options.oauthConsent(request);
    if (options.oauthConsent && method === "POST" && pathname === "/v2/connections") {
      return errorResponse("invalid_request", "Use the provider consent approval route", 405);
    }

    try {
      if (pathname === "/v2/planning-access" && ["GET", "POST"].includes(method)) {
        return await authenticator.protect(() => ({ action: "owner", mutation: method === "POST" }), managePlanning)(request);
      }
      if (method === "GET" && pathname === "/v2/me") {
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleGetMe(req, access, tx),
        );
        return await handler(request);
      }

      if (method === "GET" && pathname === "/v2/connections") {
        const handler = authenticator.protect(
          () => ({ action: "owner" }),
          (req, access, tx) => handleListConnections(req, access, tx),
        );
        return await handler(request);
      }

      const consentMatch = /^\/v2\/consent\/([^/]+)$/.exec(pathname);
      if (method === "GET" && consentMatch) {
        if (!consentStore) return errorResponse("temporarily_unavailable", "Consent service unavailable", 503, true);
        const authReqId = decodeURIComponent(consentMatch[1]);
        const handler = authenticator.protect(
          () => ({ action: "owner" }),
          (req, access) => handleGetConsentDetails(req, access, consentStore, authReqId),
        );
        return await handler(request);
      }

      if (method === "POST" && pathname === "/v2/connections") {
        if (!consentStore) return errorResponse("temporarily_unavailable", "Consent service unavailable", 503, true);
        const handler = authenticator.protect(
          () => ({ action: "owner" }),
          (req, access, tx) => handleCreateConnection(req, access, tx, consentStore),
        );
        return await handler(request);
      }

      const scheduleMatch = /^\/v2\/connections\/([^/]+)\/schedule$/.exec(pathname);
      if (method === "PUT" && scheduleMatch) {
        const connectionId = decodeURIComponent(scheduleMatch[1]);
        const handler = authenticator.protect(
          () => ({ action: "owner" }),
          (req, access, tx) => handleConfigureRunSchedule(req, access, tx, connectionId),
        );
        return await handler(request);
      }

      const connectionHealthMatch = /^\/v2\/connections\/([^/]+)\/health$/.exec(pathname);
      if (method === "GET" && connectionHealthMatch) {
        const connectionId = decodeURIComponent(connectionHealthMatch[1]);
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleGetConnectionHealth(req, access, tx, connectionId),
        );
        return await handler(request);
      }

      const connectionMatch = /^\/v2\/connections\/([^/]+)$/.exec(pathname);
      if (method === "DELETE" && connectionMatch) {
        const connectionId = decodeURIComponent(connectionMatch[1]);
        return await authenticator.protect(
          () => ({ action: "owner", mutation: true }),
          (req, access, tx) => handleRevokeConnection(req, access, tx, connectionId),
        )(request);
      }
      if (method === "GET" && connectionMatch) {
        const connectionId = decodeURIComponent(connectionMatch[1]);
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleGetConnection(req, access, tx, connectionId),
        );
        return await handler(request);
      }

      if (pathname === "/v2/.well-known/oauth-protected-resource" && method === "GET" && options.mcp) {
        return mcpResourceMetadata(options.mcp);
      }
      if (pathname === "/v2/mcp") return await mcpHandler(request);

      const taskSourcesMatch = /^\/v2\/tasks\/([^/]+)\/sources$/.exec(pathname);
      if (method === "GET" && taskSourcesMatch) {
        const taskId = taskSourcesMatch[1];
        const handler = authenticator.protect(
          () => ({ action: "read", resourceIds: [taskId] }),
          (req, access, tx) => handleListTaskSources(req, access, tx, taskId),
        );
        return await handler(request);
      }

      if (method === "GET" && pathname === "/v2/proposals") {
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleListProposals(req, access, tx),
        );
        return await handler(request);
      }

      const proposalMatch = /^\/v2\/proposals\/([^/]+)$/.exec(pathname);
      if (method === "GET" && proposalMatch) {
        const proposalId = proposalMatch[1];
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleGetProposal(req, access, tx, proposalId),
        );
        return await handler(request);
      }

      if (method === "GET" && pathname === "/v2/runs") {
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleListRuns(req, access, tx),
        );
        return await handler(request);
      }

      const runMatch = /^\/v2\/runs\/([^/]+)$/.exec(pathname);
      if (method === "GET" && runMatch) {
        const runId = runMatch[1];
        const handler = authenticator.protect(
          () => ({ action: "list" }),
          (req, access, tx) => handleGetRun(req, access, tx, runId),
        );
        return await handler(request);
      }

      return errorResponse("not_found", "Route not found", 404);
    } catch (error) {
      const denied = error instanceof AuthorizationError
        ? error
        : new AuthorizationError("authorization_unavailable", 503);
      return errorResponse(
        denied.status === 401
          ? "unauthenticated"
          : denied.status === 503
          ? "temporarily_unavailable"
          : denied.code,
        denied.message,
        denied.status,
        denied.status === 503,
      );
    }
  };
}
