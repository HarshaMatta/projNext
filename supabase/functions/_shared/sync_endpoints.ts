import { DOMAIN_TYPES, mixedSnapshot, requestedEntityTypes } from "./domain_sync.ts";
import { PLANNING_VERSION_HEADER, requestsPlanning } from "./project_planning.ts";
import { AuthorizationError, type createAuthenticator } from "./auth.ts";
import {
  createSignedCursor,
  cursorScope,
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
    const headers: Record<string, string> = { "Cache-Control": "no-store", "Content-Type": "application/json" };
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
      const entityTypes = requestedEntityTypes(url);
      const planning = requestsPlanning(request);
      if (planning && entityTypes.length !== DOMAIN_TYPES.length) invalid("unsupported_content_version");
      if (planning) headers[PLANNING_VERSION_HEADER] = "1";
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
            action: entityTypes.some((kind) => kind !== "task") ? "owner" : "list",
            selectedWorkspaceId: requestedWorkspaceId,
          },
          async (access, tx) => {
            if (!(tx instanceof PostgresAuthTransaction)) {
              throw new AuthorizationError("authorization_unavailable", 503);
            }

            const cursor = await verifySignedCursor(cursorParam, cursorScope(access, entityTypes, planning));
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

            // Use the workspace high-water mark even after all retained
            // events have been removed. Never advance an impossible position.
            const [bounds] = await tx.sql`
              SELECT w.last_sequence, (SELECT min(sequence) FROM next_private.change_events
                WHERE workspace_id = w.id) AS min_seq
              FROM next_private.workspaces w WHERE w.id = ${access.workspaceId}
            `;
            if (!bounds) throw new AuthorizationError("forbidden", 403);
            const high = Number(bounds.last_sequence);
            const floor = bounds.min_seq == null ? high : Number(bounds.min_seq) - 1;
            if (cursor.s > high || cursor.s < floor) {
              throw new DomainError(410, {
                code: "cursor_expired",
                snapshotRequired: true,
                message:
                  "Position outside retained history; obtain fresh stable snapshot",
              });
            }

            const rows = await tx.sql`
              SELECT c.change_id, c.workspace_id, c.sequence, c.entity_id, c.revision, c.kind, c.record, c.planning, c.committed_at, e.entity_type
              FROM next_private.change_events c JOIN next_private.entities e ON e.workspace_id=c.workspace_id AND e.id=c.entity_id
              WHERE c.workspace_id = ${access.workspaceId} AND c.sequence > ${cursor.s}
                AND e.entity_type=ANY(${tx.sql.array(entityTypes)}::text[])
                AND (${access.projectScope.allOwned}
                  OR (record ? 'projectId' AND record->>'projectId' IS NULL AND ${access.projectScope.includeInbox})
                  OR record->>'projectId' = ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[])
                  OR (e.entity_type='project' AND e.id=ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[]))
                  OR (e.entity_type='work_session' AND ((e.scope_inbox AND ${access.projectScope.includeInbox}) OR EXISTS(
                    SELECT FROM next_private.entity_project_scopes scopes WHERE scopes.workspace_id=e.workspace_id AND scopes.entity_id=e.id
                      AND scopes.project_id=ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[])))))
              ORDER BY sequence ASC
              LIMIT ${limit + 1}
            `;
            const hasMore = rows.length > limit;
            const pageItems = rows.slice(0, limit);
            const nextSeq = pageItems.length ? Number(pageItems[pageItems.length - 1].sequence) : cursor.s;
            const nextCursor = await createSignedCursor(
              cursorScope(access, entityTypes, planning),
              nextSeq,
            );

            // Historical project MCP events predate canonical task records.
            // They cannot be safely decoded or reconstructed from current data.
            if (pageItems.some((r) => (r.entity_type === "task" && !Array.isArray(r.record?.fieldStates)) ||
                (planning && (r.entity_type === "task" || r.entity_type === "project") && !r.planning))) {
              throw new DomainError(410, { code: "cursor_expired", snapshotRequired: true,
                message: "A legacy event requires a fresh snapshot" });
            }
            const changes = pageItems.map((r) => ({
              changeId: String(r.change_id),
              workspaceId: String(r.workspace_id),
              sequence: Number(r.sequence),
              entityType: String(r.entity_type),
              entityId: String(r.entity_id),
              revision: Number(r.revision),
              kind: String(r.kind),
              record: planning && r.planning ? { ...r.record, planning: r.planning } : r.record as ObjectValue,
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
        const pageSize = Number(url.searchParams.get("limit") ?? "50");
        if (!Number.isSafeInteger(pageSize) || pageSize < 1 || pageSize > 500) invalid();
        const pageTokenParam = url.searchParams.get("pageToken");

        const result = await authenticator.withAuthorization(
          identity,
          {
            action: entityTypes.some((kind) => kind !== "task") ? "owner" : "list",
            selectedWorkspaceId: requestedWorkspaceId,
          },
          async (access, tx) => {
            if (!(tx instanceof PostgresAuthTransaction)) {
              throw new AuthorizationError("authorization_unavailable", 503);
            }

            if (!pageTokenParam) {
              // Both snapshot formats share a workspace budget. Serialize
              // admission through commit so concurrent starts cannot overbook.
              await tx.sql`SELECT pg_advisory_xact_lock(hashtextextended(${access.workspaceId}::text, 6601))`;
              const [usage] = await tx.sql`
                SELECT count(*)::int AS starts FROM next_private.snapshot_leases
                WHERE workspace_id = ${access.workspaceId}
                  AND created_at > clock_timestamp() - interval '24 hours'
              `;
              // Reserve the last daily slot for owner recovery even when
              // multiple connectors share the workspace.
              const ceiling = access.actorKind === "owner" ? 5 : 4;
              if (usage.starts >= ceiling) {
                throw new DomainError(429, {
                  code: "rate_limited",
                  message: "Snapshot limit reached. Try again later.",
                  retryable: true,
                });
              }
            }

            if (entityTypes.length !== 1 || entityTypes[0] !== "task") {
              return { status: 200, body: await mixedSnapshot(tx, access, url, entityTypes, planning) };
            }

            let snapshotId: string;
            let cutoffSequence: number;
            let lastEntityId: string | null = null;

            if (!pageTokenParam) {
              snapshotId = crypto.randomUUID();
              // The cutoff and all captured records share a single PostgreSQL statement snapshot.
              const [created] = await tx.sql`
                WITH lease AS (
                  INSERT INTO next_private.snapshot_leases
                    (workspace_id,id,user_id,connection_id,grant_version,cutoff_sequence,expires_at,tasks_materialized)
                  SELECT id,${snapshotId},owner_user_id,${access.connectionId},${access.grantVersion},
                         last_sequence,now() + interval '23 hours 59 minutes',true
                  FROM next_private.workspaces WHERE id=${access.workspaceId}
                  RETURNING id,cutoff_sequence
                ), capture AS (
                  INSERT INTO next_private.snapshot_task_records(record,workspace_id,snapshot_id,entity_id)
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
              ), e.workspace_id, lease.id, e.id
              FROM next_private.tasks t
              JOIN next_private.entities e USING(workspace_id,id)
              CROSS JOIN lease
              WHERE e.workspace_id=${access.workspaceId} AND e.deleted_at IS NULL AND e.purged_at IS NULL
                AND (${access.projectScope.allOwned}
                  OR (t.project_id IS NULL AND ${access.projectScope.includeInbox})
                  OR t.project_id = ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[]))
                )
                SELECT cutoff_sequence FROM lease
              `;
              cutoffSequence = Number(created.cutoff_sequence);
            } else {
              const token = await verifySignedPageToken(pageTokenParam, cursorScope(access, entityTypes, planning));
              if (token.w !== access.workspaceId) {
                throw new AuthorizationError("forbidden", 403);
              }

              const [lease] = await tx.sql`
                SELECT id, cutoff_sequence, grant_version
                FROM next_private.snapshot_leases
                WHERE workspace_id = ${access.workspaceId}
                  AND id = ${token.id}
                  AND tasks_materialized AND expires_at > clock_timestamp()
                  AND connection_id IS NOT DISTINCT FROM ${access.connectionId}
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
                Number(lease.grant_version) !== access.grantVersion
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
              SELECT entity_id AS id, record FROM next_private.snapshot_task_records
              WHERE workspace_id=${access.workspaceId} AND snapshot_id=${snapshotId}
                ${lastEntityId ? tx.sql`AND entity_id > ${lastEntityId}` : tx.sql``}
              ORDER BY entity_id LIMIT ${pageSize + 1}
            `;
            const hasMore = rows.length > pageSize;
            const pageRows = rows.slice(0, pageSize);
            let nextPageToken: string | null = null;
            let resumeCursor: string | null = null;

            if (hasMore) {
              const nextLastId = String(
                pageRows[pageRows.length - 1].id,
              );
              nextPageToken = await createSignedPageToken(
                snapshotId,
                cursorScope(access, entityTypes, planning),
                nextLastId,
                cutoffSequence,
              );
              resumeCursor = null;
            } else {
              nextPageToken = null;
              resumeCursor = await createSignedCursor(
                cursorScope(access, entityTypes, planning),
                cutoffSequence,
              );
            }

            return {
              status: 200,
              body: {
                snapshotId,
                coverage: { entityTypes: ["task"] },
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
