import { AuthorizationError, type createAuthenticator } from "./auth.ts";
import {
  createSignedCursor,
  createSignedPageToken,
  verifySignedCursor,
  verifySignedPageToken,
} from "./cursor.ts";
import { DomainError, invalid } from "./domain_error.ts";
import { type ObjectValue } from "./mutation_json.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";

export function isSyncRoute(request: Request): boolean {
  const path = new URL(request.url).pathname;
  return (
    request.method === "GET" &&
    (path === "/v2/changes" ||
      path === "/v2/sync/pull" ||
      path === "/v2/snapshot")
  );
}

export function createSyncRouter(
  authenticator: ReturnType<typeof createAuthenticator>,
) {
  return async (request: Request): Promise<Response> => {
    const headers = {
      "Cache-Control": "no-store",
      "Content-Type": "application/json",
    };
    const url = new URL(request.url);
    const path = url.pathname;

    try {
      if (!isSyncRoute(request)) {
        return Response.json(
          { code: "not_found", message: "Route not found", retryable: false },
          { status: 404, headers },
        );
      }

      const identity = await authenticator.authenticate(request);
      const requestedWorkspaceId = url.searchParams.get("workspaceId");
      if (
        !requestedWorkspaceId ||
        !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$/.test(requestedWorkspaceId)
      ) {
        invalid();
      }

      if (path === "/v2/changes" || path === "/v2/sync/pull") {
        const cursorParam = url.searchParams.get("cursor");
        if (!cursorParam || cursorParam.trim().length === 0) {
          invalid();
        }

        const limitParam = url.searchParams.get("limit");
        let limit = 100;
        if (limitParam !== null) {
          limit = Number(limitParam);
          if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) {
            invalid();
          }
        }

        const result = await authenticator.withAuthorization(
          identity,
          {
            action: "list",
            selectedWorkspaceId: requestedWorkspaceId,
          },
          async (access, tx) => {
            if (!(tx instanceof PostgresAuthTransaction)) {
              throw new AuthorizationError("authorization_unavailable", 503);
            }

            const cursor = await verifySignedCursor(cursorParam);
            if (cursor.w !== access.workspaceId) {
              throw new AuthorizationError("forbidden", 403);
            }

            // Dual 90-day time & sequence floor expiration check
            const now = Date.now();
            const issuedAt = new Date(cursor.t).getTime();
            if (isNaN(issuedAt) || now >= issuedAt + 90 * 86400 * 1000) {
              throw new DomainError(410, {
                code: "cursor_expired",
                snapshotRequired: true,
                message: "Cursor expired; obtain fresh stable snapshot",
              });
            }

            const [minRow] = await tx.sql`
              SELECT min(sequence) AS min_seq
              FROM next_private.change_events
              WHERE workspace_id = ${access.workspaceId}
            `;
            const minSeq =
              minRow?.min_seq != null ? Number(minRow.min_seq) : null;
            if (minSeq !== null && cursor.s < minSeq - 1) {
              throw new DomainError(410, {
                code: "cursor_expired",
                snapshotRequired: true,
                message:
                  "Position older than retained history; obtain fresh stable snapshot",
              });
            }

            const rows = await tx.sql`
              SELECT change_id, workspace_id, sequence, entity_id, revision, kind, record, committed_at
              FROM next_private.change_events
              WHERE workspace_id = ${access.workspaceId} AND sequence > ${cursor.s}
              ORDER BY sequence ASC
              LIMIT ${limit + 1}
            `;

            let filtered = [...rows];
            if (
              access.actorKind === "connector" &&
              !access.projectScope.allOwned
            ) {
              filtered = rows.filter((r) => {
                const rec = r.record as Record<string, unknown>;
                const proj = rec?.projectId as string | null | undefined;
                if (proj === null || proj === undefined) {
                  return access.projectScope.includeInbox;
                }
                return access.projectScope.projectIds.includes(proj);
              });
            }

            const hasMore = rows.length > limit;
            const pageItems = filtered.slice(0, limit);
            const pageRawItems = rows.slice(0, limit);
            const nextSeq =
              pageRawItems.length > 0
                ? Number(pageRawItems[pageRawItems.length - 1].sequence)
                : cursor.s;
            const nextCursor = await createSignedCursor(
              access.workspaceId,
              nextSeq,
            );

            const changes = pageItems.map((r) => ({
              changeId: String(r.change_id),
              workspaceId: String(r.workspace_id),
              sequence: Number(r.sequence),
              entityType: "task",
              entityId: String(r.entity_id),
              revision: Number(r.revision),
              kind: String(r.kind),
              record: r.record as ObjectValue,
            }));

            return {
              status: 200,
              body: {
                changes,
                nextCursor,
                hasMore,
              },
            };
          },
        );

        return Response.json(result.body, { status: result.status, headers });
      }

      if (path === "/v2/snapshot") {
        const pageTokenParam = url.searchParams.get("pageToken");

        const result = await authenticator.withAuthorization(
          identity,
          {
            action: "list",
            selectedWorkspaceId: requestedWorkspaceId,
          },
          async (access, tx) => {
            if (!(tx instanceof PostgresAuthTransaction)) {
              throw new AuthorizationError("authorization_unavailable", 503);
            }

            let snapshotId: string;
            let cutoffSequence: number;
            let lastEntityId: string | null = null;

            if (!pageTokenParam) {
              snapshotId = crypto.randomUUID();
              const [ws] = await tx.sql`
                SELECT last_sequence, owner_user_id
                FROM next_private.workspaces
                WHERE id = ${access.workspaceId}
              `;
              cutoffSequence = Number(ws?.last_sequence ?? 0);

              await tx.sql`
                INSERT INTO next_private.snapshot_leases
                  (workspace_id, id, user_id, connection_id, grant_version, cutoff_sequence, expires_at)
                VALUES (${access.workspaceId}, ${snapshotId}, ${ws.owner_user_id},
                        ${access.actorKind === "connector" ? access.connectionId : null},
                        ${access.actorKind === "connector" ? access.grantVersion : null},
                        ${cutoffSequence}, now() + interval '23 hours 59 minutes')
              `;
            } else {
              const token = await verifySignedPageToken(pageTokenParam);
              if (token.w !== access.workspaceId) {
                throw new AuthorizationError("forbidden", 403);
              }

              const [lease] = await tx.sql`
                SELECT id, cutoff_sequence, grant_version
                FROM next_private.snapshot_leases
                WHERE workspace_id = ${access.workspaceId}
                  AND id = ${token.id}
                  AND expires_at > clock_timestamp()
              `;

              if (!lease) {
                throw new DomainError(410, {
                  code: "cursor_expired",
                  snapshotRequired: true,
                  message: "Snapshot lease expired; restart snapshot",
                });
              }

              if (
                access.actorKind === "connector" &&
                lease.grant_version !== access.grantVersion
              ) {
                throw new DomainError(410, {
                  code: "cursor_expired",
                  snapshotRequired: true,
                  message: "Connector grant changed; restart snapshot",
                });
              }

              snapshotId = token.id;
              cutoffSequence = Number(lease.cutoff_sequence);
              lastEntityId = token.last;
            }

            const rows = await tx.sql`
              SELECT jsonb_build_object(
                'id',e.id, 'workspaceId',e.workspace_id, 'revision',e.revision, 'createdAt',e.created_at,
                'updatedAt',e.updated_at, 'deletedAt',e.deleted_at, 'projectId',t.project_id, 'parentId',t.parent_id,
                'sortKey',t.sort_key, 'title',t.title, 'descriptionMarkdown',t.description_markdown,
                'status',t.status, 'completedAt',t.completed_at,
                'due',CASE t.due_kind WHEN 'date' THEN jsonb_build_object('kind','date','date',t.due_date) WHEN 'instant' THEN jsonb_build_object('kind','instant','at',t.due_at) ELSE NULL END,
                'priority',t.priority, 'estimateSeconds',t.estimate_seconds, 'spentSeconds',t.spent_seconds,
                'tags',t.tags, 'links',t.links,
                'recurrence',CASE t.recurrence_kind WHEN 'linked' THEN jsonb_build_object('kind','linked','ruleId',t.rule_id,'occurrenceKey',t.occurrence_key,'occurrenceIndex',t.occurrence_index) WHEN 'legacy_unlinked' THEN jsonb_build_object('kind','legacy_unlinked','frequency',t.legacy_frequency,'anchor',t.legacy_anchor,'timeZoneId',t.legacy_time_zone_id) ELSE NULL END,
                'fieldStates',coalesce((SELECT jsonb_agg(jsonb_build_object('field',f.field,'lastWriterKind',f.last_writer_kind,'lastMutationId',f.last_mutation_id,'protected',f.protected,'protectedAt',f.protected_at) ORDER BY f.field) FROM next_private.field_states f WHERE f.workspace_id=t.workspace_id AND f.task_id=t.id),'[]'::jsonb),
                'purgeAfter',e.purge_after
              ) AS record, e.id, t.project_id
              FROM next_private.tasks t
              JOIN next_private.entities e USING(workspace_id, id)
              WHERE e.workspace_id = ${access.workspaceId}
                AND e.deleted_at IS NULL
                AND e.purged_at IS NULL
                AND NOT EXISTS (
                  SELECT 1 FROM next_private.change_events c
                  WHERE c.workspace_id = e.workspace_id AND c.entity_id = e.id AND c.revision = 1 AND c.sequence > ${cutoffSequence}
                )
                ${lastEntityId ? tx.sql`AND e.id > ${lastEntityId}` : tx.sql``}
              ORDER BY e.id ASC
              LIMIT 51
            `;

            let filtered = [...rows];
            if (
              access.actorKind === "connector" &&
              !access.projectScope.allOwned
            ) {
              filtered = rows.filter((r) => {
                const proj = r.project_id as string | null | undefined;
                if (proj === null || proj === undefined) {
                  return access.projectScope.includeInbox;
                }
                return access.projectScope.projectIds.includes(proj);
              });
            }

            const pageSize = 50;
            const hasMore = rows.length > pageSize;
            const pageRows = filtered.slice(0, pageSize);
            const pageRawRows = rows.slice(0, pageSize);

            let nextPageToken: string | null = null;
            let resumeCursor: string | null = null;

            if (hasMore) {
              const nextLastId = String(
                pageRawRows[pageRawRows.length - 1].id,
              );
              nextPageToken = await createSignedPageToken(
                snapshotId,
                access.workspaceId,
                nextLastId,
                cutoffSequence,
              );
              resumeCursor = null;
            } else {
              nextPageToken = null;
              resumeCursor = await createSignedCursor(
                access.workspaceId,
                cutoffSequence,
              );
            }

            return {
              status: 200,
              body: {
                snapshotId,
                records: pageRows.map((r) => r.record as ObjectValue),
                nextPageToken,
                resumeCursor,
              },
            };
          },
        );

        return Response.json(result.body, { status: result.status, headers });
      }

      return Response.json(
        { code: "not_found", message: "Route not found", retryable: false },
        { status: 404, headers },
      );
    } catch (error) {
      if (error instanceof DomainError) {
        return Response.json(error.body, { status: error.status, headers });
      }
      const denied =
        error instanceof AuthorizationError
          ? error
          : new AuthorizationError("authorization_unavailable", 503);
      return Response.json(
        {
          code:
            denied.status === 401
              ? "unauthenticated"
              : denied.status === 503
              ? "temporarily_unavailable"
              : denied.code,
          message: denied.message,
          retryable: denied.status === 503,
        },
        {
          status: denied.status,
          headers: {
            ...headers,
            ...(denied.status === 401 ? { "WWW-Authenticate": "Bearer" } : {}),
          },
        },
      );
    }
  };
}
