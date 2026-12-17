import {
  type AuthorizedAccess,
  type AuthTransaction,
  AuthorizationError,
} from "./auth.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";

const DOMAIN_ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/;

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

export async function handleListProposals(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId || !DOMAIN_ID.test(requestedWorkspaceId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const taskReview = url.searchParams.get("view") === "owner_task_review";
  const ownerReview = taskReview || url.searchParams.get("view") === "owner_review";
  if (ownerReview && access.actorKind !== "owner") throw new AuthorizationError("forbidden", 403);

  // Filter params
  const statusParam = url.searchParams.get("status");
  const connectionIdParam = url.searchParams.get("connectionId");
  if (connectionIdParam && !DOMAIN_ID.test(connectionIdParam)) {
    throw new AuthorizationError("invalid_request", 400);
  }

  // Connector scope check: connector can ONLY see proposals for its own connection
  if (access.actorKind === "connector") {
    if (connectionIdParam && connectionIdParam !== access.connectionId) {
      throw new AuthorizationError("forbidden", 403);
    }
  }

  const effectiveConnectionId = access.actorKind === "connector"
    ? access.connectionId
    : (connectionIdParam ?? null);

  const limitParam = url.searchParams.get("limit");
  let limit = 100;
  if (limitParam !== null) {
    limit = Number(limitParam);
    if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) {
      throw new AuthorizationError("invalid_request", 400);
    }
  }
  const pageToken = url.searchParams.get("pageToken");

  const rows = await tx.sql`
    SELECT jsonb_build_object(
      'id', e.id,
      'workspaceId', e.workspace_id,
      'revision', e.revision,
      'createdAt', e.created_at,
      'updatedAt', e.updated_at,
      'deletedAt', e.deleted_at,
      'planId', t.plan_id,
      'payloadSha256', t.payload_sha256,
      'targetEntityIds', (SELECT jsonb_agg(pt.target_id ORDER BY pt.target_id) FROM next_private.plan_targets pt WHERE pt.workspace_id=t.workspace_id AND pt.plan_id=t.plan_id),
      'sourceReferenceIds', coalesce((SELECT jsonb_agg(ps.source_id ORDER BY ps.source_id) FROM next_private.proposal_sources ps WHERE ps.workspace_id=t.workspace_id AND ps.proposal_id=t.id),'[]'::jsonb),
      'status', t.status,
      'reviewReasons', t.review_reasons,
      'decisionAt', t.decision_at,
      'approvedByUserId', t.approved_by_user_id
    ) || CASE WHEN ${ownerReview}::boolean THEN jsonb_build_object(
      'reviewedEffects', ep.effects, 'sourceConnectionId', ep.connection_id
    ) ELSE '{}'::jsonb END || CASE WHEN ${taskReview}::boolean THEN jsonb_build_object(
      'currentTask', (SELECT jsonb_build_object('title',task.title,'id',task.id,'revision',meta.revision,
        'project',p.title,'due',coalesce(task.due_date::text,task.due_at::text))
        FROM next_private.tasks task JOIN next_private.entities meta USING(workspace_id,id)
        LEFT JOIN next_private.projects p ON p.workspace_id=task.workspace_id AND p.id=task.project_id
        WHERE task.workspace_id=t.workspace_id AND task.id=ep.effects->0->>'entityId'
          AND meta.deleted_at IS NULL AND meta.purged_at IS NULL)
    ) ELSE '{}'::jsonb END AS item, e.id AS cursor_id
    FROM next_private.proposals t
    JOIN next_private.entities e USING(workspace_id, id)
    JOIN next_private.effect_plans ep ON ep.workspace_id = t.workspace_id AND ep.id = t.plan_id
    WHERE t.workspace_id = ${access.workspaceId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
      ${effectiveConnectionId ? tx.sql`AND ep.connection_id = ${effectiveConnectionId}` : tx.sql``}
      ${statusParam ? tx.sql`AND t.status = ${statusParam}` : tx.sql``}
      ${pageToken ? tx.sql`AND e.id > ${pageToken}` : tx.sql``}
    ORDER BY e.id ASC
    LIMIT ${limit + 1}
  `;

  const hasMore = rows.length > limit;
  const items = (hasMore ? rows.slice(0, limit) : rows).map((r) => r.item);
  const nextPageToken = hasMore ? String(items[items.length - 1].id) : null;

  return jsonResponse({ items, nextPageToken }, 200);
}

export async function handleGetProposal(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  proposalId: string,
): Promise<Response> {
  if (!(tx instanceof PostgresAuthTransaction)) {
    throw new AuthorizationError("authorization_unavailable", 503);
  }
  const url = new URL(request.url);
  const requestedWorkspaceId = url.searchParams.get("workspaceId");
  if (!requestedWorkspaceId || !DOMAIN_ID.test(requestedWorkspaceId)) {
    throw new AuthorizationError("invalid_request", 400);
  }
  if (requestedWorkspaceId !== access.workspaceId) {
    throw new AuthorizationError("forbidden", 403);
  }

  const rows = await tx.sql`
    SELECT jsonb_build_object(
      'id', e.id,
      'workspaceId', e.workspace_id,
      'revision', e.revision,
      'createdAt', e.created_at,
      'updatedAt', e.updated_at,
      'deletedAt', e.deleted_at,
      'planId', t.plan_id,
      'payloadSha256', t.payload_sha256,
      'targetEntityIds', (SELECT jsonb_agg(pt.target_id ORDER BY pt.target_id) FROM next_private.plan_targets pt WHERE pt.workspace_id=t.workspace_id AND pt.plan_id=t.plan_id),
      'sourceReferenceIds', coalesce((SELECT jsonb_agg(ps.source_id ORDER BY ps.source_id) FROM next_private.proposal_sources ps WHERE ps.workspace_id=t.workspace_id AND ps.proposal_id=t.id),'[]'::jsonb),
      'status', t.status,
      'reviewReasons', t.review_reasons,
      'decisionAt', t.decision_at,
      'approvedByUserId', t.approved_by_user_id
    ) AS item, ep.connection_id
    FROM next_private.proposals t
    JOIN next_private.entities e USING(workspace_id, id)
    JOIN next_private.effect_plans ep ON ep.workspace_id = t.workspace_id AND ep.id = t.plan_id
    WHERE t.workspace_id = ${access.workspaceId}
      AND t.id = ${proposalId}
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
  `;

  if (!rows.length) {
    throw new AuthorizationError("not_found", 404);
  }

  if (access.actorKind === "connector" && rows[0].connection_id !== access.connectionId) {
    throw new AuthorizationError("forbidden", 403);
  }

  return jsonResponse(rows[0].item, 200);
}
