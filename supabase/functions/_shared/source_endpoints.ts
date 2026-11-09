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

export async function handleListTaskSources(
  request: Request,
  access: AuthorizedAccess,
  tx: AuthTransaction,
  taskId: string,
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
      'entityType', t.target_entity_type,
      'entityId', t.target_entity_id,
      'provider', t.provider,
      'sourceAccountId', t.source_account_id,
      'sourceContainerId', t.source_container_id,
      'sourceItemId', t.source_item_id,
      'url', t.url,
      'observedAt', t.observed_at,
      'purgeAfter', e.purge_after
    ) AS item, e.id AS cursor_id
    FROM next_private.source_refs t
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE t.workspace_id = ${access.workspaceId}
      AND t.target_entity_id = ${taskId}
      AND t.target_entity_type = 'task'
      AND e.deleted_at IS NULL
      AND e.purged_at IS NULL
      ${pageToken ? tx.sql`AND e.id > ${pageToken}` : tx.sql``}
    ORDER BY e.id ASC
    LIMIT ${limit + 1}
  `;

  const hasMore = rows.length > limit;
  const items = (hasMore ? rows.slice(0, limit) : rows).map((r) => r.item);
  const nextPageToken = hasMore ? String(items[items.length - 1].id) : null;

  return jsonResponse({ items, nextPageToken }, 200);
}
