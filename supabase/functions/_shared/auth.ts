import {
  createRemoteJWKSet,
  decodeProtectedHeader,
  jwtVerify,
  type JWTVerifyGetKey,
} from "jose";
import { DomainError } from "./domain_error.ts";

const DOMAIN_ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/;
const USER_ID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// Required contract boundary: provider identifiers cannot contain controls.
// deno-lint-ignore no-control-regex
const EXTERNAL_ID = /^[^\u0000-\u001f\u007f]{1,2048}$/;
const brand: unique symbol = Symbol("verified-next-identity");

type Capability = "read" | "routine_write" | "submit_proposals";
export interface VerifiedIdentity {
  readonly subjectUserId: string;
  readonly sessionId: string;
  readonly clientId: string | null;
  readonly expiresAt: number;
  readonly [brand]: true;
}
export interface SessionRecord {
  id: string;
  subjectUserId: string;
  clientId: string | null;
  revokedAt: string | null;
  expiresAt: number | null;
}
export interface WorkspaceRecord {
  id: string;
  ownerUserId: string;
}
export interface ConnectionRecord {
  id: string;
  subjectUserId: string;
  workspaceId: string;
  clientId: string;
  status: "active" | "revoked";
  revokedAt: string | null;
  grantVersion: number;
  capabilities: readonly Capability[];
  projectIds: readonly string[];
  includeInbox: boolean;
  canCreateProjects?: boolean;
  manageCreatedProjects?: boolean;
  assistantProjectIds?: readonly string[];
  provider?: string;
  revision?: number;
  schedule?: Record<string, unknown> | null;
  createdAt?: string;
  updatedAt?: string;
}
export interface ResourceRecord {
  id: string;
  workspaceId: string;
  entityType: "task" | "project" | "work_session";
  projectId: string | null;
  taskId?: string;
}
export interface DatabaseIdentity {
  readonly subjectUserId: string;
  readonly workspaceId: string;
}
/** Production adapter must lock session/connection until callback completion and rollback on error. */
export interface AuthTransaction {
  /** Trusted mutation routes serialize before any resource locks. */
  lockMutationWorkspace?(): Promise<void>;
  lockSession(
    id: string,
    verifiedSubjectUserId: string,
    verifiedClientId: string | null,
  ): Promise<SessionRecord | null>;
  /** SET LOCAL next.subject from this verified argument before owner-only workspace SELECT; never use a caller account ID. */
  getWorkspaceOwnedBy(subjectUserId: string, verifiedIssuer: string): Promise<WorkspaceRecord | null>;
  lockConnection(
    subjectUserId: string,
    clientId: string,
  ): Promise<ConnectionRecord | null>;
  getResource(id: string): Promise<ResourceRecord | null>;
  /** SET LOCAL next.subject / next.workspace using these verified values only. */
  setLocalIdentity(identity: DatabaseIdentity): Promise<void>;
}
export interface AuthStore {
  transaction<T>(body: (tx: AuthTransaction) => Promise<T>): Promise<T>;
}
export type AccessRequest = {
  /** Internal route instruction; never copied from a client payload. */
  mutation?: boolean;
  action: "read" | "list" | "routine_write" | "submit_proposals" | "owner";
  selectedWorkspaceId?: string;
  resourceIds?: readonly string[];
  /** New task destination; null means Inbox. Only valid when no existing resources are supplied. */
  newTaskProjectId?: string | null;
  /** Actual requested task move destination; both existing source and destination are checked. */
  destinationProjectId?: string | null;
  /** Explicit list filter. Omitted means use the returned server-derived project scope. */
  listProjectId?: string | null;
  /** New project creation; valid only for routine_write/submit_proposals with no existing resource hints. */
  newProject?: boolean;
};
export interface AuthorizedAccess extends DatabaseIdentity {
  readonly capabilities: readonly Capability[];
  readonly actorId: string;
  readonly actorKind: "owner" | "connector";
  readonly connectionId: string | null;
  readonly connectionProvider?: string;
  readonly grantVersion: number | null;
  readonly canCreateProjects?: boolean;
  readonly manageCreatedProjects?: boolean;
  readonly assistantProjectIds?: readonly string[];
  readonly projectScope: Readonly<
    { allOwned: boolean; projectIds: readonly string[]; includeInbox: boolean }
  >;
  readonly resourceIds: readonly string[];
}
export class AuthorizationError extends Error {
  constructor(readonly code: string, readonly status: number) {
    super(
      status === 401
        ? "Authentication required"
        : status === 503
        ? "Authorization unavailable"
        : "Access denied",
    );
    this.name = "AuthorizationError";
  }
}
function deny(code = "forbidden", status = 403): never {
  throw new AuthorizationError(code, status);
}
const safeInteger = (v: unknown): v is number =>
  Number.isSafeInteger(v) && (v as number) >= 0;
const own = (v: object, key: string): boolean => Object.hasOwn(v, key);

export interface AuthOptions {
  issuer: string;
  audiences: readonly string[];
  allowConnection?: (connection: ConnectionRecord) => boolean;
  /** Server-owned key resolver injection for local tests or an existing pinned JWKS integration. */
  keyResolver?: JWTVerifyGetKey;
  now?: () => number;
}

/** JWT verification and live application grants only. Domain review/protection policy remains a separate gateway stage. */
export function createAuthenticator(options: AuthOptions, store: AuthStore) {
  const verifiedIssuer = options.issuer;
  const issuer = new URL(verifiedIssuer);
  if (
    issuer.protocol !== "https:" || issuer.search || issuer.hash ||
    issuer.username || issuer.password ||
    !options.audiences.length || options.audiences.some((a) => !a)
  ) {
    throw new TypeError("Explicit HTTPS issuer and allowed audiences required");
  }
  const now = options.now ?? (() => Math.floor(Date.now() / 1000));
  const keys = options.keyResolver ?? createRemoteJWKSet(
    new URL(options.issuer.replace(/\/$/, "") + "/.well-known/jwks.json"),
    { timeoutDuration: 5000, cacheMaxAge: 300_000, cooldownDuration: 30_000 },
  );
  const minted = new WeakSet<object>();

  async function authenticate(request: Request): Promise<VerifiedIdentity> {
    const header = request.headers.get("authorization") ?? "";
    const match = /^Bearer +([A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)$/i
      .exec(header);
    if (!match || match[1].length > 16_384) deny("invalid_token", 401);
    try {
      const token = match[1];
      const untrustedHeader = decodeProtectedHeader(token);
      const rawHeader = untrustedHeader as Record<string, unknown>;
      if (
        !["RS256", "ES256"].includes(untrustedHeader.alg ?? "") ||
        typeof untrustedHeader.kid !== "string" || !untrustedHeader.kid ||
        untrustedHeader.kid.length > 256 ||
        rawHeader.jku !== undefined ||
        rawHeader.x5u !== undefined ||
        rawHeader.x5c !== undefined ||
        rawHeader.jwk !== undefined
      ) deny("invalid_token", 401);
      const time = now();
      const { payload } = await jwtVerify(token, keys, {
        issuer: verifiedIssuer,
        audience: [...options.audiences],
        algorithms: ["RS256", "ES256"],
        requiredClaims: [
          "iss",
          "aud",
          "sub",
          "exp",
          "iat",
          "session_id",
          "role",
        ],
        currentDate: new Date(time * 1000),
        clockTolerance: 0,
      });
      if (
        typeof payload.sub !== "string" || !USER_ID.test(payload.sub) ||
        typeof payload.session_id !== "string" ||
        !USER_ID.test(payload.session_id) ||
        payload.role !== "authenticated" || !safeInteger(payload.iat) ||
        !safeInteger(payload.exp) ||
        payload.iat > time || payload.exp <= time ||
        payload.exp <= payload.iat || payload.exp - payload.iat > 3600 ||
        (payload.nbf !== undefined &&
          (!safeInteger(payload.nbf) || payload.nbf > time)) ||
        (payload.client_id !== undefined &&
          (typeof payload.client_id !== "string" ||
            !EXTERNAL_ID.test(payload.client_id)))
      ) {
        deny("invalid_token", 401);
      }
      const identity: VerifiedIdentity = Object.freeze({
        subjectUserId: payload.sub.toLowerCase(),
        sessionId: payload.session_id.toLowerCase(),
        clientId: typeof payload.client_id === "string"
          ? payload.client_id
          : null,
        expiresAt: payload.exp,
        [brand]: true as const,
      });
      minted.add(identity);
      return identity;
    } catch (error) {
      if (error instanceof AuthorizationError) throw error;
      // Never forward JOSE errors, credentials, claims or token fragments to clients/logs.
      deny("invalid_token", 401);
    }
  }

  function validateAccess(input: AccessRequest): void {
    const allowed = new Set([
      "mutation",
      "action",
      "selectedWorkspaceId",
      "resourceIds",
      "newTaskProjectId",
      "destinationProjectId",
      "listProjectId",
      "newProject",
    ]);
    if (
      !input || typeof input !== "object" ||
      (input.mutation !== undefined && typeof input.mutation !== "boolean") ||
      (input.newProject !== undefined && typeof input.newProject !== "boolean") ||
      Object.keys(input).some((k) => !allowed.has(k)) ||
      !["read", "list", "routine_write", "submit_proposals", "owner"].includes(
        input.action,
      )
    ) deny("invalid_request", 400);
    if (
      input.selectedWorkspaceId !== undefined &&
      (typeof input.selectedWorkspaceId !== "string" ||
        !DOMAIN_ID.test(input.selectedWorkspaceId))
    ) deny("invalid_request", 400);
    if (
      input.resourceIds !== undefined &&
      (!Array.isArray(input.resourceIds) || input.resourceIds.length > 100 ||
        input.resourceIds.some((id) =>
          typeof id !== "string" || !DOMAIN_ID.test(id)
        ))
    ) deny("invalid_request", 400);
    for (
      const k of [
        "newTaskProjectId",
        "destinationProjectId",
        "listProjectId",
      ] as const
    ) {
      if (
        own(input, k) && input[k] !== null &&
        (typeof input[k] !== "string" || !DOMAIN_ID.test(input[k]!))
      ) deny("invalid_request", 400);
    }
    const writes = input.action === "routine_write" ||
      input.action === "submit_proposals";
    if (
      (!writes &&
        (own(input, "newTaskProjectId") ||
          own(input, "destinationProjectId"))) ||
      (input.action !== "list" && own(input, "listProjectId")) ||
      (own(input, "newTaskProjectId") &&
        (own(input, "destinationProjectId") || !!input.resourceIds?.length)) ||
      (own(input, "destinationProjectId") && !input.resourceIds?.length) ||
      (own(input, "newProject") &&
        (!writes || own(input, "newTaskProjectId") ||
          own(input, "destinationProjectId") || !!input.resourceIds?.length))
    ) deny("invalid_request", 400);
    if (input.action === "read" && !input.resourceIds?.length) {
      deny("invalid_request", 400);
    }
    if (
      writes && !input.resourceIds?.length && !own(input, "newTaskProjectId") &&
      !input.newProject
    ) deny("invalid_request", 400);
  }

  async function withAuthorization<T>(
    identity: VerifiedIdentity,
    input: AccessRequest,
    handler: (access: AuthorizedAccess, tx: AuthTransaction) => T | Promise<T>,
  ): Promise<T> {
    if (!identity || !minted.has(identity)) deny("unverified_identity", 401);
    validateAccess(input);
    try {
      return await store.transaction(async (tx) => {
        const time = now();
        if (identity.expiresAt <= time) deny("invalid_token", 401);
        const session = await tx.lockSession(
          identity.sessionId,
          identity.subjectUserId,
          identity.clientId,
        );
        if (
          !session || session.id !== identity.sessionId ||
          session.subjectUserId !== identity.subjectUserId ||
          session.clientId !== identity.clientId ||
          session.revokedAt !== null ||
          (session.expiresAt !== null &&
            (!safeInteger(session.expiresAt) || session.expiresAt <= time))
        ) deny("session_revoked", 401);
        const workspace = await tx.getWorkspaceOwnedBy(identity.subjectUserId, verifiedIssuer);
        if (
          !workspace || workspace.ownerUserId !== identity.subjectUserId ||
          !DOMAIN_ID.test(workspace.id) ||
          (input.selectedWorkspaceId !== undefined &&
            input.selectedWorkspaceId !== workspace.id)
        ) deny();
        const dbIdentity = Object.freeze({
          subjectUserId: identity.subjectUserId,
          workspaceId: workspace.id,
        });
        await tx.setLocalIdentity(dbIdentity);
        if (input.mutation) {
          if (!tx.lockMutationWorkspace) deny("authorization_unavailable", 503);
          await tx.lockMutationWorkspace();
        }
        let connection: ConnectionRecord | null = null;
        if (identity.clientId !== null) {
          connection = await tx.lockConnection(
            identity.subjectUserId,
            identity.clientId,
          );
          if (
            !connection ||
            connection.subjectUserId !== identity.subjectUserId ||
            connection.workspaceId !== workspace.id ||
            connection.clientId !== identity.clientId ||
            connection.status !== "active" || connection.revokedAt !== null
          ) deny("grant_revoked");
          if (options.allowConnection && !options.allowConnection(connection)) deny();
          if (
            !DOMAIN_ID.test(connection.id) ||
            !Number.isSafeInteger(connection.grantVersion) ||
            connection.grantVersion < 1 ||
            !Array.isArray(connection.capabilities) ||
            !connection.capabilities.includes("read") ||
            connection.capabilities.some((c) =>
              !["read", "routine_write", "submit_proposals"].includes(c)
            ) ||
            !Array.isArray(connection.projectIds) ||
            connection.projectIds.some((p) => !DOMAIN_ID.test(p)) ||
            (connection.assistantProjectIds !== undefined &&
              (!Array.isArray(connection.assistantProjectIds) ||
                connection.assistantProjectIds.some((p) => !DOMAIN_ID.test(p)))) ||
            typeof connection.includeInbox !== "boolean" ||
            (!connection.projectIds.length && !connection.includeInbox)
          ) deny("invalid_grant", 503);
          if (input.action === "owner") deny("owner_required");
          if (
            input.action === "routine_write" &&
            !connection.capabilities.includes("routine_write")
          ) deny();
          if (
            input.action === "submit_proposals" &&
            !connection.capabilities.includes("submit_proposals")
          ) deny();
          if (
            input.newProject &&
            (!connection.capabilities.includes("routine_write") ||
              !connection.canCreateProjects)
          ) deny();
        }
        const assertProject = async (projectId: string | null) => {
          if (projectId !== null) {
            const project = await tx.getResource(projectId);
            if (
              !project || project.entityType !== "project" ||
              project.id !== projectId || project.workspaceId !== workspace.id
            ) deny();
          }
          if (
            connection &&
            (projectId === null
              ? !connection.includeInbox
              : !connection.projectIds.includes(projectId))
          ) deny();
        };
        let hasTask = false;
        for (const id of input.resourceIds ?? []) {
          const resource = await tx.getResource(id);
          if (
            !resource || resource.id !== id ||
            resource.workspaceId !== workspace.id ||
            !["task", "project", "work_session"].includes(resource.entityType)
          ) deny();
          let projectId = resource.entityType === "project"
            ? resource.id
            : resource.projectId;
          if (resource.entityType === "work_session") {
            const task = resource.taskId
              ? await tx.getResource(resource.taskId)
              : null;
            if (
              !task || task.id !== resource.taskId ||
              task.entityType !== "task" ||
              task.workspaceId !== workspace.id
            ) deny();
            projectId = task.projectId; // Parent is authoritative; no caller/session project hint can expand scope.
          }
          if (resource.entityType === "task") hasTask = true;
          await assertProject(projectId);
        }
        if (own(input, "destinationProjectId")) {
          if (!hasTask) deny("invalid_request", 400);
          await assertProject(input.destinationProjectId!);
        }
        if (own(input, "newTaskProjectId")) {
          await assertProject(input.newTaskProjectId!);
        }
        if (own(input, "listProjectId")) {
          await assertProject(input.listProjectId!);
        }
        const access: AuthorizedAccess = Object.freeze({
          capabilities: Object.freeze(
            connection
              ? [...connection.capabilities]
              : ["read", "routine_write", "submit_proposals"] as Capability[],
          ),
          ...dbIdentity,
          actorId: connection
            ? `connector:${connection.id}`
            : `owner:${identity.subjectUserId}`,
          actorKind: connection ? "connector" : "owner",
          connectionId: connection?.id ?? null,
          ...(connection?.provider ? { connectionProvider: connection.provider } : {}),
          grantVersion: connection?.grantVersion ?? null,
          canCreateProjects: connection ? Boolean(connection.canCreateProjects) : true,
          manageCreatedProjects: connection ? Boolean(connection.manageCreatedProjects) : true,
          assistantProjectIds: Object.freeze([...(connection?.assistantProjectIds ?? [])]),
          projectScope: Object.freeze({
            allOwned: !connection,
            projectIds: Object.freeze([...(connection?.projectIds ?? [])]),
            includeInbox: connection?.includeInbox ?? true,
          }),
          resourceIds: Object.freeze([...(input.resourceIds ?? [])]),
        });
        // Locks/resource reads can wait; a credential that expired while waiting must not begin a domain callback.
        const callbackTime = now();
        if (identity.expiresAt <= callbackTime) deny("invalid_token", 401);
        if (session.expiresAt !== null && session.expiresAt <= callbackTime) {
          deny("session_revoked", 401);
        }
        return await handler(access, tx);
      });
    } catch (error) {
      if (error instanceof AuthorizationError || error instanceof DomainError) {
        throw error;
      }
      deny("authorization_unavailable", 503);
    }
  }

  /** Route supplies access requirements from its validated command, never raw caller account/actor hints. */
  function protect(
    resolveAccess: (request: Request) => Promise<AccessRequest> | AccessRequest,
    handler: (
      request: Request,
      access: AuthorizedAccess,
      tx: AuthTransaction,
    ) => Response | Promise<Response>,
  ): (request: Request) => Promise<Response> {
    return async (request) => {
      try {
        const identity = await authenticate(request);
        const access = await resolveAccess(request);
        return await withAuthorization(
          identity,
          access,
          (principal, tx) => handler(request, principal, tx),
        );
      } catch (error) {
        if (error instanceof DomainError) {
          return Response.json(error.body, {
            status: error.status,
            headers: { "Cache-Control": "no-store" },
          });
        }
        const denied = error instanceof AuthorizationError
          ? error
          : new AuthorizationError("authorization_unavailable", 503);
        return Response.json({
          code: denied.status === 401
            ? "unauthenticated"
            : denied.status === 503
            ? "temporarily_unavailable"
            : denied.code,
          message: denied.message,
          retryable: denied.status === 503,
        }, {
          status: denied.status,
          headers: {
            "Cache-Control": "no-store",
            ...(denied.status === 401 ? { "WWW-Authenticate": "Bearer" } : {}),
          },
        });
      }
    };
  }
  return { authenticate, withAuthorization, protect };
}
