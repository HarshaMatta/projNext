import type { AuthorizedAccess, AuthTransaction } from "./auth.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import {
  createSignedPageToken,
  cursorScope,
  verifySignedPageToken,
} from "./cursor.ts";
import { sha256Hex, type ToolResult } from "./mcp_tools.ts";

const page = {
  cursor: { type: "string" },
  limit: { type: "integer", minimum: 1, maximum: 100 },
};
export const planningTools = [
  {
    name: "list_projects",
    description:
      "List explicitly shared Next projects. Follow nextCursor until null. Ask the user to choose between duplicate names. Inbox is separate.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        ...page,
        status: { type: "string", enum: ["active", "closed", "all"] },
      },
    },
  },
  {
    name: "get_schedule",
    description:
      "Read Next sessions, deadlines and availability. Use ISO local dates, endDate exclusive (default one day), IANA timeZone. Follow nextCursor. Report source limitations. Never treat unknown time as free.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["date"],
      properties: {
        ...page,
        date: { type: "string" },
        endDate: { type: "string" },
        timeZone: { type: "string" },
      },
    },
  },
].map((t) => ({
  ...t,
  annotations: {
    readOnlyHint: true,
    destructiveHint: false,
    openWorldHint: false,
  },
}));

type Hours = [string, string][];
type Settings = {
  projects: string[];
  details: boolean;
  availability: boolean;
  timeZone: string;
  hours: Hours;
  overrides: Record<string, Hours>;
  calendar: "off" | "unknown" | "snapshot";
  createProjects?: boolean;
  manageCreatedProjects?: boolean;
  snapshot?: {
    from: string;
    to: string;
    asOf: string;
    busy: [string, string][];
  };
};
const defaults: Settings = {
  projects: [],
  details: false,
  availability: false,
  timeZone: "UTC",
  hours: [],
  overrides: {},
  calendar: "unknown",
  createProjects: false,
  manageCreatedProjects: false,
};
const dateOK = (s: unknown): s is string =>
  typeof s === "string" && /^\d{4}-\d\d-\d\d$/.test(s) && s >= "0001-01-01" &&
  s < "9999-12-31" && Number.isFinite(Date.parse(s)) &&
  new Date(s).toISOString().startsWith(s);
function zoneOK(s: unknown): s is string {
  if (
    typeof s !== "string" || !(/^(UTC|[A-Za-z_]+\/[A-Za-z0-9_+\-/]+)$/.test(s))
  ) return false;
  try {
    new Intl.DateTimeFormat("en", { timeZone: s });
    return true;
  } catch {
    return false;
  }
}
function hoursOK(h: Hours) {
  return Array.isArray(h) && h.length <= 12 &&
    h.every((v, i) =>
      Array.isArray(v) && v.length === 2 && v.every((t) =>
        typeof t === "string" && /^([01]\d|2[0-3]):[0-5]\d$/.test(t)
      ) && v[0] < v[1] && (!i || h[i - 1][1] <= v[0])
    );
}
function valid(s: Settings, ids: Set<string>) {
  if (
    !s ||
    Object.keys(s).some((k) =>
      !(Object.hasOwn(defaults, k) || k === "snapshot")
    ) ||
    typeof s.details !== "boolean" || typeof s.availability !== "boolean" ||
    (s.createProjects !== undefined && typeof s.createProjects !== "boolean") ||
    (s.manageCreatedProjects !== undefined && typeof s.manageCreatedProjects !== "boolean") ||
    !zoneOK(s.timeZone) ||
    !Array.isArray(s.projects) || !s.projects.every((p) => ids.has(p)) ||
    new Set(s.projects).size !== s.projects.length ||
    !hoursOK(s.hours) || !s.overrides || typeof s.overrides !== "object" ||
    Array.isArray(s.overrides) ||
    !Object.entries(s.overrides).every(([d, h]) => dateOK(d) && hoursOK(h))
  ) return false;
  const b = s.snapshot;
  if (s.calendar !== "snapshot") {
    return !Object.hasOwn(s, "snapshot") &&
      ["off", "unknown"].includes(s.calendar);
  }
  const instant = (t: string) =>
    typeof t === "string" &&
    /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{3})?Z$/.test(t) &&
    Number.isFinite(Date.parse(t)) &&
    new Date(t).toISOString().slice(0, 19) === t.slice(0, 19);
  return s.availability && b && Object.keys(b).length === 4 &&
    [b.from, b.to, b.asOf].every(instant) && Date.parse(b.asOf) <= Date.now() &&
    Date.parse(b.from) < Date.parse(b.to) &&
    Array.isArray(b.busy) &&
    b.busy.every((v) =>
      Array.isArray(v) && v.length === 2 && v.every(instant) &&
      Date.parse(v[0]) < Date.parse(v[1])
    );
}
async function projects(
  tx: PostgresAuthTransaction,
  w: string,
  ids?: string[],
) {
  return await tx
    .sql`SELECT p.id,p.title AS name,p.palette AS color,pp.start_date::text AS "startDate",
 pp.target_date::text AS target,pp.target_date::text AS "targetDate",e.revision::int AS revision,
 'active' AS status,
 coalesce(stats.open_count,0)::int AS "openTaskCount",
 stats.estimate_seconds::bigint AS "estimateSeconds",
 stats.remaining_seconds::bigint AS "remainingSeconds"
 FROM next_private.projects p JOIN next_private.entities e USING(workspace_id,id)
 LEFT JOIN next_private.project_planning pp ON pp.workspace_id=p.workspace_id AND pp.entity_id=p.id AND pp.entity_type='project'
 LEFT JOIN (
   SELECT t.project_id,
     count(*) FILTER (WHERE t.status='open')::int AS open_count,
     sum(t.estimate_seconds) FILTER (WHERE t.status='open')::bigint AS estimate_seconds,
     sum(tp.remaining_seconds) FILTER (WHERE t.status='open')::bigint AS remaining_seconds
   FROM next_private.tasks t
   JOIN next_private.entities te USING(workspace_id,id)
   LEFT JOIN next_private.project_planning tp ON tp.workspace_id=t.workspace_id AND tp.entity_id=t.id AND tp.entity_type='task'
   WHERE t.workspace_id=${w} AND te.deleted_at IS NULL AND te.purged_at IS NULL AND t.project_id IS NOT NULL
   GROUP BY t.project_id
 ) stats ON stats.project_id=p.id
 WHERE p.workspace_id=${w} AND e.deleted_at IS NULL AND e.purged_at IS NULL
 AND (${ids === undefined} OR p.id=ANY(${
    tx.sql.array(ids ?? [])
  }::text[])) ORDER BY p.title,p.id`;
}

export async function managePlanning(
  req: Request,
  a: AuthorizedAccess,
  tx: AuthTransaction,
) {
  const fail = (status = 400) =>
    Response.json({
      code: status === 409 ? "reload_required" : "invalid_request",
    }, { status });
  if (!(tx instanceof PostgresAuthTransaction) || a.actorKind !== "owner") {
    return fail(403);
  }
  const id = new URL(req.url).searchParams.get("connection");
  if (!id) return fail();
  const w = a.workspaceId;
  const [c] = await tx
    .sql`SELECT grant_version FROM next_private.connections WHERE workspace_id=${w} AND id=${id}
 AND provider='chatgpt' AND status='active' FOR UPDATE`;
  if (!c) return fail(404);
  const [row] = await tx
    .sql`SELECT * FROM next_private.planning_access WHERE workspace_id=${w} AND connection_id=${id}`;
  const available = await projects(tx, w);
  const assistantRows = await tx
    .sql`SELECT project_id FROM next_private.assistant_projects WHERE workspace_id=${w} AND connection_id=${id} ORDER BY project_id`;
  const assistantCreatedIds = assistantRows.map((r) => String(r.project_id));
  const version = Number(row?.version ?? 0),
    grantVersion = Number(c.grant_version);
  if (req.method === "GET") {
    const active = row?.grant_version === c.grant_version ? row.settings : defaults;
    return Response.json({
      version,
      grantVersion,
      projects: available,
      assistantCreatedIds,
      settings: {
        ...defaults,
        ...active,
        createProjects: Boolean(active?.createProjects),
        manageCreatedProjects: Boolean(active?.manageCreatedProjects),
      },
    });
  }
  const raw = await req.text();
  if (raw.length > 100000) return fail();
  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return fail();
  }
  if (body?.version !== version || body.grantVersion !== grantVersion) {
    return fail(409);
  }
  if (!valid(body.settings, new Set(available.map((p) => p.id)))) return fail();
  if (body.revokeAssistantProjectIds !== undefined) {
    if (!Array.isArray(body.revokeAssistantProjectIds) ||
        body.revokeAssistantProjectIds.some((p: unknown) => typeof p !== "string" || !p)) {
      return fail();
    }
    if (body.revokeAssistantProjectIds.length) {
      await tx.sql`DELETE FROM next_private.assistant_projects
        WHERE workspace_id=${w} AND connection_id=${id}
          AND project_id=ANY(${tx.sql.array(body.revokeAssistantProjectIds)}::text[])`;
    }
  }
  await tx
    .sql`INSERT INTO next_private.planning_access(workspace_id,connection_id,grant_version,version,settings)
 VALUES(${w},${id},${grantVersion},${version + 1},${tx.sql.json(body.settings)})
 ON CONFLICT(workspace_id,connection_id) DO UPDATE SET settings=excluded.settings,version=excluded.version,grant_version=excluded.grant_version`;
  return Response.json({ version: version + 1 });
}

type Interval = { start: string; end: string };
function gaps(window: Interval, occupied: Interval[]) {
  const result: Interval[] = [];
  let start = window.start;
  for (const item of occupied) {
    if (item.end <= start) continue;
    if (item.start >= window.end) break;
    if (item.start > start) result.push({ start, end: item.start });
    start = item.end;
  }
  if (start < window.end) result.push({ start, end: window.end });
  return result;
}
function merge(items: Interval[]) {
  const result: Interval[] = [];
  for (const item of items.sort((a, b) => a.start.localeCompare(b.start))) {
    const last = result.at(-1);
    if (last && item.start <= last.end) {
      if (item.end > last.end) last.end = item.end;
    } else result.push({ ...item });
  }
  return result;
}
async function schedule(
  tx: PostgresAuthTransaction,
  a: AuthorizedAccess,
  s: Settings,
  ids: string[],
  date: string,
  endDate: string,
  zone: string,
  now: number,
) {
  // One statement supplies the entire domain projection. Never send hidden text to the model.
  const [data] = await tx.sql`WITH bounds AS (
 SELECT ${date}::date::timestamp AT TIME ZONE ${zone} AS lo,${endDate}::date::timestamp AT TIME ZONE ${zone} AS hi
 ), tasks AS (
 SELECT t.workspace_id,t.id,t.title,t.due_date,t.due_at,t.status,((t.project_id IS NULL AND ${a.projectScope.includeInbox}) OR coalesce(pe.id IS NOT NULL AND pe.deleted_at IS NULL AND pe.purged_at IS NULL AND t.project_id=ANY(${
    tx.sql.array(ids)
  }::text[]),false)) AS visible
 FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id,id)
 LEFT JOIN next_private.entities pe ON pe.workspace_id=t.workspace_id AND pe.id=t.project_id
 WHERE t.workspace_id=${a.workspaceId} AND e.deleted_at IS NULL AND e.purged_at IS NULL
 ), sessions AS (
 SELECT w.*,t.visible,t.title FROM next_private.work_sessions w JOIN next_private.entities e USING(workspace_id,id)
 JOIN tasks t ON t.id=w.task_id AND t.workspace_id=w.workspace_id CROSS JOIN bounds
 WHERE e.deleted_at IS NULL AND e.purged_at IS NULL AND ((w.start_at<hi AND w.end_at>lo) OR
 (w.local_date>=${date}::date AND w.local_date<${endDate}::date))
 ), days AS (
 SELECT d::date AS day,d AT TIME ZONE ${s.timeZone} AS midnight,
 (d+interval '1 day') AT TIME ZONE ${s.timeZone} AS tomorrow,
 coalesce(${tx.sql.json(s.overrides)}::jsonb->(d::date::text),${
    tx.sql.json(s.hours)
  }::jsonb) AS windows,
 (${s.hours.length > 0} OR ${
    tx.sql.json(s.overrides)
  }::jsonb ? d::date::text) AS configured
 FROM bounds,generate_series((lo AT TIME ZONE ${s.timeZone})::date::timestamp,
 (hi AT TIME ZONE ${s.timeZone})::date::timestamp,interval '1 day') d
 WHERE ${s.availability}
 ), slots AS (
 -- On DST days test actual instants against the local clock. This retains both
 -- repeated hours and cannot invent openings in a skipped hour.
 SELECT (day+(v->>0)::time) AT TIME ZONE ${s.timeZone} AS opening,
 (day+(v->>1)::time) AT TIME ZONE ${s.timeZone} AS closing
 FROM days,jsonb_array_elements(windows) v WHERE tomorrow-midnight=interval '24 hours'
 UNION ALL
 SELECT minute_at,minute_at+interval '1 minute' FROM
 (SELECT * FROM days WHERE tomorrow-midnight<>interval '24 hours') changed
 CROSS JOIN LATERAL generate_series(midnight,tomorrow-interval '1 minute',interval '1 minute') minute_at
 WHERE EXISTS (SELECT FROM jsonb_array_elements(windows) v
 WHERE (minute_at AT TIME ZONE ${s.timeZone})::time >= (v->>0)::time
 AND (minute_at AT TIME ZONE ${s.timeZone})::time < (v->>1)::time)
 )
 SELECT lo,hi,
 (SELECT jsonb_agg(jsonb_build_object('start',opening,'end',closing) ORDER BY opening) FROM slots) AS hours,
 (SELECT jsonb_agg(jsonb_build_object('start',midnight,'end',tomorrow) ORDER BY day) FROM days WHERE configured) AS configured,
 (SELECT jsonb_agg(jsonb_build_object('kind','deadline','taskId',id,'title',title,'date',due_date,'at',due_at,'status',status) ORDER BY due_date,due_at,id)
 FROM tasks WHERE ${s.details} AND visible AND ((due_date>=${date}::date AND due_date<${endDate}::date) OR (due_at>=lo AND due_at<hi))) AS deadlines,
 (SELECT jsonb_agg(jsonb_build_object('start',start_at,'end',end_at) ||
 CASE WHEN visible AND ${s.details} THEN jsonb_build_object('kind','session','id',id,'taskId',task_id,'title',title,'zone',time_zone_id,'localDate',local_date,'startMinute',start_minute,'endMinute',end_minute)
 ELSE '{}'::jsonb END ORDER BY start_at,id) FROM sessions WHERE ${s.availability} OR (visible AND ${s.details})) AS sessions
 FROM bounds`;
  const range = { start: data.lo.toISOString(), end: data.hi.toISOString() };
  const iso = (v: string) => new Date(v).toISOString();
  const clip = (item: Interval) => ({
    start: iso(item.start) > range.start ? iso(item.start) : range.start,
    end: iso(item.end) < range.end ? iso(item.end) : range.end,
  });
  const positive = (item: Interval) => item.start < item.end;
  const items: unknown[] = [...(data.deadlines ?? [])];
  const occupied: Interval[] = [], opaque: Interval[] = [];
  let unresolved = false;
  for (const session of data.sessions ?? []) {
    if (session.kind) items.push(session);
    if (!session.start) {
      unresolved = true;
      continue;
    }
    (session.kind ? occupied : opaque).push(clip(session));
  }
  const b = s.snapshot;
  const calendar = !s.availability
    ? "not shared"
    : s.calendar === "off"
    ? "Next only"
    : !b
    ? "unavailable"
    : now - Date.parse(b.asOf) > 900000
    ? "stale"
    : iso(b.from) > range.start || iso(b.to) < range.end
    ? "incomplete"
    : "current";
  if (calendar === "current" && b) {
    for (const [start, end] of b.busy) opaque.push(clip({ start, end }));
  }
  const hours = s.availability
    ? merge((data.hours ?? []).map(clip).filter(positive))
    : [];
  const add = (kind: string, i: Interval) => items.push({ kind, ...i });
  const busy = merge(opaque.filter(positive));
  busy.forEach((i) => add("busy", i));
  const blocked = merge([...occupied, ...busy]);
  const verified = s.availability && !unresolved &&
    (calendar === "Next only" || calendar === "current");
  if (s.availability) {
    for (const h of hours) {
      add("workingHours", h);
      for (const gap of gaps(h, blocked)) {
        add(verified ? "free" : "unknown", gap);
      }
    }
    const configured = merge(
      (data.configured ?? []).map(clip).filter(positive),
    );
    for (const window of configured) {
      for (const gap of gaps(window, hours)) add("protected", gap);
    }
    for (const window of gaps(range, configured)) {
      for (const gap of gaps(window, blocked)) add("unknown", gap);
    }
  }
  return {
    items,
    info: {
      date,
      endDate,
      timeZone: zone,
      ...range,
      coverage: {
        next: s.details ? "authorized details" : "availability only",
        availability: !s.availability
          ? "not shared"
          : unresolved
          ? "unresolved local sessions"
          : !hours.length
          ? "no configured openings"
          : verified
          ? "hosted snapshot only"
          : "limited",
        calendar,
        calendarAsOf: s.availability ? b?.asOf ?? null : null,
        pendingDeviceChanges: "unknown until devices sync",
        hoursSource: s.availability ? "connection settings" : null,
      },
    },
  };
}

export async function planningRead(
  name: string,
  args: Record<string, unknown>,
  a: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<ToolResult> {
  const reply = (data: unknown, isError = false): ToolResult => ({
    content: [{ type: "text", text: JSON.stringify(data) }],
    isError,
  });
  const error = (error: string) =>
    reply({
      error,
      settings: "Next → Manage assistant access → ChatGPT planning",
    }, true);
  const [row] = await tx
    .sql`SELECT settings,version FROM next_private.planning_access WHERE workspace_id=${a.workspaceId}
 AND connection_id=${a.connectionId} AND grant_version=${a.grantVersion}`;
  const s: Settings = row?.settings ?? defaults;
  const ids = [...new Set([...s.projects, ...a.projectScope.projectIds])];
  const { cursor, limit = 50, ...query } = args;
  if (
    typeof limit !== "number" || !Number.isInteger(limit) || limit < 1 ||
    limit > 100
  ) return error("invalid_limit");
  const binding = cursorScope(a, [
    "planning:" +
    await sha256Hex(
      JSON.stringify([name, row?.version ?? 0, Object.entries(query).sort()]),
    ),
  ]);
  // Signed cursors are readable. Keep project IDs out of their payload.
  binding.filter = await sha256Hex(binding.filter);
  let position;
  if (cursor !== undefined) {
    if (typeof cursor !== "string" || cursor.length > 32000) {
      return error("invalid_cursor");
    }
    try {
      position = await verifySignedPageToken(cursor, binding);
    } catch {
      return error("restart_snapshot");
    }
  }
  const now = Date.now(), cutoff = position?.cutoff ?? now;
  if (now - cutoff > 900000) return error("restart_snapshot");
  let items: unknown[], info: unknown;
  if (name === "list_projects") {
    items = query.status === "closed"
      ? []
      : await projects(tx, a.workspaceId, ids);
    info = {
      inbox: a.projectScope.includeInbox,
      coverage: "Explicit grants only. Next stores active projects only.",
      actions: [
        "read project",
        ...(s.details ? ["read schedule details"] : []),
        ...(s.createProjects ? ["create project"] : []),
        ...(s.manageCreatedProjects ? ["manage created projects"] : []),
      ],
      settings: "Next → Manage assistant access → ChatGPT planning",
    };
  } else {
    if (!s.details && !s.availability) return error("consent_required");
    const date = query.date, zone = query.timeZone ?? s.timeZone;
    if (!dateOK(date) || !zoneOK(zone)) return error("invalid_date_or_zone");
    const end = query.endDate ??
      new Date(Date.parse(date) + 86400000).toISOString().slice(0, 10);
    if (
      !dateOK(end) || end <= date ||
      Date.parse(end) - Date.parse(date) > 366 * 86400000
    ) return error("request_up_to_366_days");
    ({ items, info } = await schedule(tx, a, s, ids, date, end, zone, now));
  }
  const snapshotId = await sha256Hex(
    JSON.stringify([binding, cutoff, info, items]),
  );
  if (position && position.id !== snapshotId) return error("restart_snapshot");
  const start = Number(position?.last ?? 0), next = start + limit;
  return reply({
    snapshotId,
    asOf: new Date(cutoff).toISOString(),
    ...info as object,
    [name === "list_projects" ? "projects" : "items"]: items.slice(start, next),
    nextCursor: next < items.length
      ? await createSignedPageToken(snapshotId, binding, String(next), cutoff)
      : null,
  });
}
