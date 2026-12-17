import { invalid } from "./domain_error.ts";
import { AuthorizationError } from "./auth.ts";
import { createSignedCursor, createSignedPageToken, cursorScope, verifySignedPageToken } from "./cursor.ts";
import { type AuthorizedAccess } from "./auth.ts";
import { type PostgresAuthTransaction } from "./postgres_auth.ts";
import { type ObjectValue } from "./mutation_json.ts";

export const DOMAIN_TYPES = ["task", "project", "work_session"] as const;
export function requestedEntityTypes(url: URL): string[] {
  const value = url.searchParams.get("entityTypes");
  if (value === null) return ["task"];
  const types = value.split(",");
  if (!types.length || new Set(types).size !== types.length ||
    types.some((t) => !DOMAIN_TYPES.includes(t as typeof DOMAIN_TYPES[number]))) invalid();
  return [...types].sort();
}

export async function readDomainRecord(tx: PostgresAuthTransaction, id: string): Promise<ObjectValue | null> {
  const [row] = await tx.sql`SELECT next_private.canonical_record(${id}) AS record`;
  return row?.record ?? null;
}

/** Authorization filtering is derived from the entity and its live parent task. */
export function visibleDomainIds(tx: PostgresAuthTransaction, access: AuthorizedAccess, types: string[]) {
  const rows = tx.sql`SELECT e.id,e.entity_type FROM next_private.entities e
    LEFT JOIN next_private.tasks t ON t.workspace_id=e.workspace_id AND t.id=e.id AND e.entity_type='task'
    LEFT JOIN next_private.work_sessions s ON s.workspace_id=e.workspace_id AND s.id=e.id AND e.entity_type='work_session'
    LEFT JOIN next_private.tasks parent ON parent.workspace_id=s.workspace_id AND parent.id=s.task_id
    LEFT JOIN next_private.entities pe ON pe.workspace_id=parent.workspace_id AND pe.id=parent.id
    WHERE e.workspace_id=${access.workspaceId} AND e.entity_type=ANY(${tx.sql.array(types)}::text[])
      AND e.deleted_at IS NULL AND e.purged_at IS NULL
      AND (e.entity_type<>'work_session' OR (pe.deleted_at IS NULL AND pe.purged_at IS NULL AND parent.id IS NOT NULL))
      AND (${access.projectScope.allOwned} OR CASE e.entity_type
        WHEN 'project' THEN e.id=ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[])
        WHEN 'task' THEN (t.project_id IS NULL AND ${access.projectScope.includeInbox}) OR t.project_id=ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[])
        WHEN 'work_session' THEN (parent.project_id IS NULL AND ${access.projectScope.includeInbox}) OR parent.project_id=ANY(${tx.sql.array([...access.projectScope.projectIds])}::text[])
        ELSE false END)
    ORDER BY e.id`;
  return rows;
}

export async function mixedSnapshot(tx: PostgresAuthTransaction, access: AuthorizedAccess, url: URL, types: string[], planning = false) {
  const limit = Number(url.searchParams.get("limit") ?? "50");
  if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) invalid();
  const token = url.searchParams.get("pageToken"), binding = cursorScope(access, types, planning);
  let id: string, cutoff: number, last: string | null = null;
  if (token) {
    const value = await verifySignedPageToken(token, binding);
    const [lease] = await tx.sql`SELECT id,cutoff_sequence FROM next_private.snapshot_leases
      WHERE workspace_id=${access.workspaceId} AND id=${value.id} AND domain_materialized
        AND entity_types=${tx.sql.array(types)}::text[] AND expires_at>clock_timestamp()
        AND connection_id IS NOT DISTINCT FROM ${access.connectionId}`;
    if (!lease) throw new AuthorizationError("snapshot_expired", 410);
    id = value.id; cutoff = Number(lease.cutoff_sequence); last = value.last;
  } else {
    id = crypto.randomUUID();
    const [created] = await tx.sql`WITH lease AS (
      INSERT INTO next_private.snapshot_leases(workspace_id,id,user_id,connection_id,grant_version,cutoff_sequence,expires_at,entity_types,domain_materialized)
      SELECT id,${id},owner_user_id,${access.connectionId},${access.grantVersion},last_sequence,
        clock_timestamp()+interval '23 hours 59 minutes',${tx.sql.array(types)}::text[],true
      FROM next_private.workspaces WHERE id=${access.workspaceId} RETURNING id,cutoff_sequence
    ), captured AS (
      INSERT INTO next_private.snapshot_domain_records(workspace_id,snapshot_id,entity_id,entity_type,record)
      SELECT ${access.workspaceId},lease.id,visible.id,visible.entity_type,next_private.canonical_record(visible.id)
        || CASE WHEN ${planning} AND visible.entity_type IN ('task','project')
          THEN jsonb_build_object('planning',next_private.planning_record(${access.workspaceId},visible.id))
          ELSE '{}'::jsonb END
      FROM (${visibleDomainIds(tx, access, types)}) visible CROSS JOIN lease
    ) SELECT cutoff_sequence FROM lease`;
    cutoff = Number(created.cutoff_sequence);
  }
  const rows = await tx.sql`SELECT entity_id,record FROM next_private.snapshot_domain_records
    WHERE workspace_id=${access.workspaceId} AND snapshot_id=${id}
      ${last ? tx.sql`AND entity_id>${last}` : tx.sql``} ORDER BY entity_id LIMIT ${limit + 1}`;
  const more = rows.length > limit, page = rows.slice(0,limit);
  return { snapshotId: id, coverage: { entityTypes: types }, records: page.map(r => r.record),
    nextPageToken: more ? await createSignedPageToken(id,binding,String(page.at(-1)!.entity_id),cutoff) : null,
    resumeCursor: more ? null : await createSignedCursor(binding,cutoff) };
}
