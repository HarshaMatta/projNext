import { handleStartRun, handleReportRunOutcome } from "./runs_endpoints.ts";
import type { AuthorizedAccess } from "./auth.ts";
import { DomainError } from "./domain_error.ts";
import { type Json, type ObjectValue, validateMutation } from "./mutation_json.ts";
import { type MutationExtensions, TaskMutationEngine } from "./task_mutations.ts";
import { PostgresAuthTransaction, type TransactionQuery } from "./postgres_auth.ts";
import { validProjectDate } from "./project_planning.ts";

export async function sha256Hex(str: string): Promise<string> {
  const data = new TextEncoder().encode(str);
  const hash = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(hash))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export interface TaskRecord {
  id: string;
  workspaceId: string;
  projectId: string | null;
  sortKey: string;
  title: string;
  notes: string;
  status: "open" | "completed";
  completedAt: string | null;
  due: { kind: "date"; date: string } | { kind: "instant"; at: string } | null;
  dueDate: string | null;
  dueAt: string | null;
  priority: "P1" | "P2" | "P3" | "P4" | null;
  estimateSeconds: number | null;
  remainingSeconds: number | null;
  spentSeconds: number | null;
  tags: string[];
  links: string[];
  revision: number;
  createdAt: string;
  updatedAt: string;
  sources?: SourceRefRecord[];
}

export interface SourceRefRecord {
  id: string;
  targetEntityId: string;
  provider: string;
  sourceAccountId: string | null;
  sourceContainerId: string;
  sourceItemId: string;
  url: string | null;
  observedAt: string;
}

export interface MutationReceiptRecord {
  receiptId: string;
  mutationId: string;
  workspaceId: string;
  actorId: string;
  action: string;
  entityType: string;
  entityId: string;
  beforeRevision: number;
  afterRevision: number;
  changeId: string;
  sequence: number;
  committedAt: string;
  outcome: "applied";
  payloadSha256: string;
}

export interface ToolResult {
  content: Array<{ type: "text"; text: string }>;
  isError?: boolean;
}

function toolSuccess(data: unknown): ToolResult {
  return {
    content: [
      {
        type: "text",
        text: typeof data === "string" ? data : JSON.stringify(data),
      },
    ],
    isError: false,
  };
}

function toolError(code: string, message: string): ToolResult {
  return {
    content: [
      {
        type: "text",
        text: JSON.stringify({ error: code, message }),
      },
    ],
    isError: true,
  };
}

function inboxTaskSummary(row: Record<string, unknown>) {
  return { id: row.id, title: row.title, status: row.status, revision: Number(row.revision) };
}

export const PROJECT_PALETTES = [
  "matcha",
  "terracotta",
  "slate",
  "warmSand",
  "dustyRose",
  "indigoIris",
  "none",
] as const;

const PALETTE_MAP = new Map<string, string>(
  PROJECT_PALETTES.map((p) => [p.toLowerCase(), p]),
);

function parseProjectColor(value: unknown): { ok: true; value: string | null } | { ok: false; message: string } {
  if (value === null) return { ok: true, value: null };
  if (typeof value !== "string") return { ok: false, message: "color must be a supported palette name or null" };
  const key = value.trim().toLowerCase().replace(/[_-\s]+/g, "");
  const canonical = PALETTE_MAP.get(key);
  if (!canonical) {
    return { ok: false, message: `Unsupported color. Expected one of: ${PROJECT_PALETTES.join(", ")}` };
  }
  return { ok: true, value: canonical === "none" ? null : canonical };
}

function zoneValid(zone: unknown): zone is string {
  if (typeof zone !== "string" || !(/^(UTC|[A-Za-z_]+\/[A-Za-z0-9_+\-/]+)$/.test(zone))) return false;
  try {
    new Intl.DateTimeFormat("en", { timeZone: zone });
    return true;
  } catch {
    return false;
  }
}

function formatTaskRow(r: Record<string, unknown>, workspaceId: string, sources?: SourceRefRecord[]): TaskRecord {
  const dueDate = r.due_date ? String(r.due_date) : null;
  const dueAt = r.due_at ? (r.due_at as Date).toISOString() : null;
  const due = r.due_kind === "date" && dueDate
    ? { kind: "date" as const, date: dueDate }
    : r.due_kind === "instant" && dueAt
    ? { kind: "instant" as const, at: dueAt }
    : null;
  return {
    id: r.id as string,
    workspaceId,
    projectId: (r.project_id as string) ?? null,
    sortKey: r.sort_key as string,
    title: r.title as string,
    notes: (r.description_markdown as string) ?? "",
    status: r.status as "open" | "completed",
    completedAt: r.completed_at ? (r.completed_at as Date).toISOString() : null,
    due,
    dueDate,
    dueAt,
    priority: (r.priority as "P1" | "P2" | "P3" | "P4") ?? null,
    estimateSeconds: r.estimate_seconds == null ? null : Number(r.estimate_seconds),
    remainingSeconds: r.remaining_seconds == null ? null : Number(r.remaining_seconds),
    spentSeconds: r.spent_seconds == null ? null : Number(r.spent_seconds),
    tags: (r.tags as string[]) ?? [],
    links: (r.links as string[]) ?? [],
    revision: Number(r.revision),
    createdAt: (r.created_at as Date).toISOString(),
    updatedAt: (r.updated_at as Date).toISOString(),
    ...(sources ? { sources } : {}),
  };
}

/**
 * List tasks within granted scope
 */
export async function executeListTasks(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const statusParam = typeof args.status === "string" ? args.status : "open";
  if (!["open", "completed", "all"].includes(statusParam)) {
    return toolError("invalid_request", "status must be open, completed, or all");
  }
  const maxLimit = inboxPreview ? 50 : 100;
  const limitParam = typeof args.limit === "number" && Number.isSafeInteger(args.limit)
    ? Math.min(Math.max(1, args.limit), maxLimit)
    : 50;
  const priorityParam = typeof args.priority === "string" && ["P1", "P2", "P3", "P4"].includes(args.priority)
    ? args.priority
    : null;
  if (args.priority !== undefined && priorityParam === null) {
    return toolError("invalid_request", "priority must be P1, P2, P3, or P4");
  }
  const rawQuery = !inboxPreview && typeof args.query === "string" ? args.query.trim() : "";
  const searchPattern = rawQuery
    ? `%${rawQuery.replace(/[\\%_]/g, "\\$&")}%`
    : null;

  const projectIdParam = inboxPreview ? null : typeof args.projectId === "string" && args.projectId.trim()
    ? args.projectId.trim()
    : (args.projectId === null ? null : undefined);

  // If connector, enforce project scope
  if (access.actorKind === "connector") {
    if (projectIdParam !== undefined) {
      if (projectIdParam === null && !access.projectScope.includeInbox) {
        return toolError("forbidden", "Inbox is not within granted scope for this connection");
      }
      if (projectIdParam !== null && !access.projectScope.projectIds.includes(projectIdParam)) {
        return toolError("forbidden", `Project ${projectIdParam} is not within granted scope`);
      }
    }
  }

  const workspaceId = access.workspaceId;
  const allowedProjects = [...access.projectScope.projectIds];
  const includeInbox = access.projectScope.includeInbox;
  const specificProject = projectIdParam !== undefined;
  const onlyInbox = projectIdParam === null;
  const specificProjectId = typeof projectIdParam === "string" ? projectIdParam : "";

  const rows = !specificProject && access.actorKind === "connector" && !allowedProjects.length && !includeInbox
    ? []
    : await tx.sql`
      SELECT t.*, t.due_date::text AS due_date, pp.remaining_seconds,
        e.revision, e.created_at, e.updated_at
      FROM next_private.tasks t
      JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
      LEFT JOIN next_private.project_planning pp
        ON pp.workspace_id = t.workspace_id AND pp.entity_id = t.id AND pp.entity_type = 'task'
      WHERE t.workspace_id = ${workspaceId}
        AND e.deleted_at IS NULL AND e.purged_at IS NULL
        AND (${statusParam === "all"} OR t.status = ${statusParam})
        AND (${priorityParam === null} OR t.priority = ${priorityParam})
        AND (${searchPattern === null}
          OR t.title ILIKE ${searchPattern ?? ""} ESCAPE '\'
          OR t.description_markdown ILIKE ${searchPattern ?? ""} ESCAPE '\')
        AND (
          CASE
            WHEN ${specificProject} THEN
              CASE WHEN ${onlyInbox} THEN t.project_id IS NULL ELSE t.project_id = ${specificProjectId} END
            WHEN ${access.actorKind !== "connector"} THEN true
            ELSE (
              (${includeInbox} AND t.project_id IS NULL)
              OR (${allowedProjects.length > 0} AND t.project_id = ANY(${tx.sql.array(allowedProjects)}::text[]))
            )
          END
        )
      ORDER BY t.sort_key ASC
      LIMIT ${limitParam}
    `;

  if (inboxPreview) return toolSuccess({ tasks: rows.map(inboxTaskSummary), count: rows.length });

  const taskIds = rows.map((r) => r.id as string);
  const sourcesByTask = new Map<string, SourceRefRecord[]>();

  if (taskIds.length > 0) {
    const srcRows = await tx.sql`
      SELECT id, target_entity_id, provider, source_account_id, source_container_id, source_item_id, url, observed_at
      FROM next_private.source_refs
      WHERE workspace_id = ${workspaceId}
        AND target_entity_id = ANY(${tx.sql.array(taskIds)}::text[])
    `;
    for (const s of srcRows) {
      const tid = s.target_entity_id as string;
      const list = sourcesByTask.get(tid) ?? [];
      list.push({
        id: s.id as string,
        targetEntityId: tid,
        provider: s.provider as string,
        sourceAccountId: (s.source_account_id as string) ?? null,
        sourceContainerId: s.source_container_id as string,
        sourceItemId: s.source_item_id as string,
        url: (s.url as string) ?? null,
        observedAt: (s.observed_at as Date).toISOString(),
      });
      sourcesByTask.set(tid, list);
    }
  }

  const tasks: TaskRecord[] = rows.map((r) => formatTaskRow(r, workspaceId, sourcesByTask.get(r.id as string) ?? []));
  return toolSuccess({ tasks, count: tasks.length });
}

/**
 * Get single task by ID
 */
export async function executeGetTask(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const taskId = typeof args.taskId === "string" ? args.taskId.trim() : "";
  if (!taskId) {
    return toolError("invalid_request", "taskId is required");
  }

  const workspaceId = access.workspaceId;

  const rows = await tx.sql`
    SELECT t.*, t.due_date::text AS due_date, pp.remaining_seconds,
      e.revision, e.created_at, e.updated_at
    FROM next_private.tasks t
    JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
    LEFT JOIN next_private.project_planning pp
      ON pp.workspace_id = t.workspace_id AND pp.entity_id = t.id AND pp.entity_type = 'task'
    WHERE t.workspace_id = ${workspaceId}
      AND t.id = ${taskId}
      AND e.deleted_at IS NULL AND e.purged_at IS NULL
  `;

  if (rows.length === 0) {
    return toolError("not_found", `Task not found: ${taskId}`);
  }

  const r = rows[0];
  const projectId = (r.project_id as string) ?? null;

  // Verify scope
  if (access.actorKind === "connector") {
    if (projectId === null && !access.projectScope.includeInbox) {
      return toolError("forbidden", "Task is in inbox which is not in granted scope");
    }
    if (projectId !== null && !access.projectScope.projectIds.includes(projectId)) {
      return toolError("forbidden", `Task is in project ${projectId} which is not in granted scope`);
    }
  }

  if (inboxPreview) return projectId === null ? toolSuccess(inboxTaskSummary(r))
    : toolError("forbidden", "Task is outside the Next Inbox");

  const srcRows = await tx.sql`
    SELECT id, target_entity_id, provider, source_account_id, source_container_id, source_item_id, url, observed_at
    FROM next_private.source_refs
    WHERE workspace_id = ${workspaceId}
      AND target_entity_id = ${taskId}
  `;

  const sources: SourceRefRecord[] = srcRows.map((s) => ({
    id: s.id as string,
    targetEntityId: s.target_entity_id as string,
    provider: s.provider as string,
    sourceAccountId: (s.source_account_id as string) ?? null,
    sourceContainerId: s.source_container_id as string,
    sourceItemId: s.source_item_id as string,
    url: (s.url as string) ?? null,
    observedAt: (s.observed_at as Date).toISOString(),
  }));

  const task = formatTaskRow(r, workspaceId, sources);
  return toolSuccess(task);
}

/**
 * Create a project with explicit permission, canonical receipt, and optional planning dates.
 */
export async function executeCreateProject(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<ToolResult> {
  const mutationId = typeof args.mutationId === "string" ? args.mutationId.trim() : "";
  const projectId = typeof args.projectId === "string" ? args.projectId.trim() : "";
  const name = typeof args.name === "string" ? args.name.trim() : "";
  if (!mutationId || !projectId || !name) {
    return toolError("invalid_request", "mutationId, projectId, and non-empty name are required");
  }
  if (access.actorKind === "connector") {
    if (access.connectionProvider !== "chatgpt" || !access.capabilities.includes("routine_write") || !access.canCreateProjects) {
      return toolError("forbidden", "Project creation is not enabled for this connection. Enable it in Next -> Manage assistant access -> ChatGPT planning.");
    }
  }
  const data: ObjectValue = { title: name };
  if (Object.hasOwn(args, "notes")) {
    if (typeof args.notes !== "string") return toolError("invalid_request", "notes must be a string");
    data.notesMarkdown = args.notes;
  }
  if (Object.hasOwn(args, "color")) {
    const parsedColor = parseProjectColor(args.color);
    if (!parsedColor.ok) return toolError("invalid_request", parsedColor.message);
    data.palette = parsedColor.value;
  }
  const hasStart = Object.hasOwn(args, "startDate");
  const hasTarget = Object.hasOwn(args, "targetDate");
  if (hasStart && !validProjectDate(args.startDate)) {
    return toolError("invalid_request", "startDate must be YYYY-MM-DD or null");
  }
  if (hasTarget && !validProjectDate(args.targetDate)) {
    return toolError("invalid_request", "targetDate must be YYYY-MM-DD or null");
  }
  const extensions: MutationExtensions | undefined = hasStart || hasTarget
    ? {
      projectDates: {
        ...(hasStart ? { startDate: args.startDate as string | null } : {}),
        ...(hasTarget ? { targetDate: args.targetDate as string | null } : {}),
      },
    }
    : undefined;
  const workspaceId = access.workspaceId;
  try {
    const command = validateMutation({
      workspaceId,
      mutationId,
      entityId: projectId,
      expectedRevision: 0,
      action: "create_project",
      data,
    });
    const key = await sha256Hex(JSON.stringify([workspaceId, access.actorId, mutationId]));
    const planId = "mcp-project-plan:" + key;
    return await tx.sql.savepoint(async (sql) => {
      const child = new PostgresAuthTransaction(sql as TransactionQuery);
      const engine = new TaskMutationEngine(child, access);
      const prior = await engine.readReceipt(mutationId);
      if (access.actorKind === "connector") {
        await engine.prepare({
          workspaceId,
          planId,
          mutationId: "mcp-project-prepare:" + key,
          expectedRevision: 0,
          effects: [command],
        }, null, extensions);
      }
      const result = await engine.mutate(command, access.actorKind === "connector" ? planId : null, false, extensions);
      const [row] = await child.sql`
        SELECT p.id, p.title AS name, p.palette AS color,
          pp.start_date::text AS "startDate", pp.target_date::text AS "targetDate",
          e.revision::int AS revision
        FROM next_private.projects p
        JOIN next_private.entities e USING(workspace_id, id)
        LEFT JOIN next_private.project_planning pp
          ON pp.workspace_id = p.workspace_id AND pp.entity_id = p.id AND pp.entity_type = 'project'
        WHERE p.workspace_id = ${workspaceId} AND p.id = ${projectId}
      `;
      const visibleIds = [...new Set([...access.projectScope.projectIds, ...(access.assistantProjectIds ?? [])])];
      const [dup] = visibleIds.length
        ? await child.sql`
          SELECT count(*)::int AS count
          FROM next_private.projects p
          JOIN next_private.entities e USING(workspace_id, id)
          WHERE p.workspace_id = ${workspaceId}
            AND p.id <> ${projectId}
            AND p.title = ${row.name}
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
            AND (${access.projectScope.allOwned} OR p.id = ANY(${child.sql.array(visibleIds)}::text[]))
        `
        : [{ count: 0 }];
      return toolSuccess({
        status: prior ? "idempotent_replayed" : "created",
        projectId,
        revision: Number(result.body.afterRevision),
        receipt: result.body,
        project: {
          id: row.id,
          name: row.name,
          color: row.color ?? null,
          startDate: row.startDate ?? null,
          targetDate: row.targetDate ?? null,
          revision: Number(row.revision),
        },
        ...(Number(dup?.count ?? 0) > 0 ? { duplicateNameCount: Number(dup.count) } : {}),
      });
    });
  } catch (error) {
    if (!(error instanceof DomainError)) throw error;
    return toolError(error.body.code === "revision_conflict" ? "conflict" : String(error.body.code), error.message);
  }
}

/**
 * Update an authorized assistant-created (or owned) project with optimistic revision check.
 */
export async function executeUpdateProject(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<ToolResult> {
  const mutationId = typeof args.mutationId === "string" ? args.mutationId.trim() : "";
  const projectId = typeof args.projectId === "string" ? args.projectId.trim() : "";
  const expectedRevision = typeof args.expectedRevision === "number" && Number.isSafeInteger(args.expectedRevision)
    ? args.expectedRevision
    : null;
  if (!mutationId || !projectId || expectedRevision === null || expectedRevision < 1) {
    return toolError("invalid_request", "mutationId, projectId, and valid expectedRevision are required");
  }
  if (access.actorKind === "connector") {
    if (
      access.connectionProvider !== "chatgpt" ||
      !access.capabilities.includes("routine_write") ||
      !access.manageCreatedProjects ||
      !(access.assistantProjectIds ?? []).includes(projectId)
    ) {
      return toolError("forbidden", "Managing this project is not enabled for this connection.");
    }
  }
  const patch: ObjectValue = {};
  if (Object.hasOwn(args, "name")) {
    if (typeof args.name !== "string" || !args.name.trim()) {
      return toolError("invalid_request", "name must be a non-empty string");
    }
    patch.title = args.name.trim();
  }
  if (Object.hasOwn(args, "notes")) {
    if (typeof args.notes !== "string") return toolError("invalid_request", "notes must be a string");
    patch.notesMarkdown = args.notes;
  }
  if (Object.hasOwn(args, "color")) {
    const parsedColor = parseProjectColor(args.color);
    if (!parsedColor.ok) return toolError("invalid_request", parsedColor.message);
    patch.palette = parsedColor.value;
  }
  const hasStart = Object.hasOwn(args, "startDate");
  const hasTarget = Object.hasOwn(args, "targetDate");
  if (hasStart && !validProjectDate(args.startDate)) {
    return toolError("invalid_request", "startDate must be YYYY-MM-DD or null");
  }
  if (hasTarget && !validProjectDate(args.targetDate)) {
    return toolError("invalid_request", "targetDate must be YYYY-MM-DD or null");
  }
  if (!Object.keys(patch).length && !hasStart && !hasTarget) {
    return toolError("invalid_request", "At least one updatable field (name, color, startDate, targetDate, notes) is required");
  }
  const workspaceId = access.workspaceId;
  const [current] = await tx.sql`
    SELECT p.title FROM next_private.projects p
    JOIN next_private.entities e USING(workspace_id, id)
    WHERE p.workspace_id = ${workspaceId} AND p.id = ${projectId}
      AND e.deleted_at IS NULL AND e.purged_at IS NULL
  `;
  if (!current) return toolError("not_found", `Project not found: ${projectId}`);
  if (!Object.keys(patch).length) patch.title = String(current.title);
  const extensions: MutationExtensions | undefined = hasStart || hasTarget
    ? {
      projectDates: {
        ...(hasStart ? { startDate: args.startDate as string | null } : {}),
        ...(hasTarget ? { targetDate: args.targetDate as string | null } : {}),
      },
    }
    : undefined;
  try {
    const command = validateMutation({
      workspaceId,
      mutationId,
      entityId: projectId,
      expectedRevision,
      action: "update_project",
      data: patch,
    });
    const key = await sha256Hex(JSON.stringify([workspaceId, access.actorId, mutationId]));
    const planId = "mcp-project-plan:" + key;
    return await tx.sql.savepoint(async (sql) => {
      const child = new PostgresAuthTransaction(sql as TransactionQuery);
      const engine = new TaskMutationEngine(child, access);
      const prior = await engine.readReceipt(mutationId);
      if (access.actorKind === "connector") {
        await engine.prepare({
          workspaceId,
          planId,
          mutationId: "mcp-project-prepare:" + key,
          expectedRevision: 0,
          effects: [command],
        }, null, extensions);
      }
      const result = await engine.mutate(command, access.actorKind === "connector" ? planId : null, false, extensions);
      const [row] = await child.sql`
        SELECT p.id, p.title AS name, p.palette AS color,
          pp.start_date::text AS "startDate", pp.target_date::text AS "targetDate",
          e.revision::int AS revision
        FROM next_private.projects p
        JOIN next_private.entities e USING(workspace_id, id)
        LEFT JOIN next_private.project_planning pp
          ON pp.workspace_id = p.workspace_id AND pp.entity_id = p.id AND pp.entity_type = 'project'
        WHERE p.workspace_id = ${workspaceId} AND p.id = ${projectId}
      `;
      return toolSuccess({
        status: prior ? "idempotent_replayed" : "updated",
        projectId,
        revision: Number(result.body.afterRevision),
        receipt: result.body,
        project: {
          id: row.id,
          name: row.name,
          color: row.color ?? null,
          startDate: row.startDate ?? null,
          targetDate: row.targetDate ?? null,
          revision: Number(row.revision),
        },
      });
    });
  } catch (error) {
    if (!(error instanceof DomainError)) throw error;
    return toolError(error.body.code === "revision_conflict" ? "conflict" : String(error.body.code), error.message);
  }
}

/**
 * Create task with transactional sequence allocation, mutation receipt, and optional sourceRef
 */
export async function executeCreateTask(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const mutationId = typeof args.mutationId === "string" ? args.mutationId.trim() : "";
  const taskId = typeof args.taskId === "string" ? args.taskId.trim() : "";
  const title = typeof args.title === "string" ? args.title.trim() : "";

  if (!mutationId || !taskId || !title) {
    return toolError("invalid_request", "mutationId, taskId, and non-empty title are required");
  }

  if (inboxPreview && args.projectId != null) return toolError("forbidden", "Only Inbox capture is available");
  return await canonicalMutation(args, "create_task", 0, access, tx, inboxPreview);
}

async function resolveDueInput(
  args: Record<string, unknown>,
  tx: PostgresAuthTransaction,
): Promise<{ ok: true; hasDue: boolean; due: Json } | { ok: false; message: string }> {
  const hasScheduled = Object.hasOwn(args, "scheduledDate");
  const hasDueDate = Object.hasOwn(args, "dueDate");
  const hasDueAt = Object.hasOwn(args, "dueAt");
  const hasTimeZone = Object.hasOwn(args, "timeZone");
  if ([hasScheduled, hasDueDate, hasDueAt].filter(Boolean).length > 1) {
    return { ok: false, message: "Specify at most one of dueDate, dueAt, or scheduledDate" };
  }
  if (hasTimeZone && !zoneValid(args.timeZone)) {
    return { ok: false, message: "Invalid IANA timeZone" };
  }
  if (hasScheduled) {
    const value = args.scheduledDate;
    return {
      ok: true,
      hasDue: true,
      due: value === null ? null : typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value)
        ? { kind: "date", date: value }
        : { kind: "instant", at: value as Json },
    };
  }
  if (hasDueDate) {
    if (!validProjectDate(args.dueDate)) {
      return { ok: false, message: "dueDate must be YYYY-MM-DD or null" };
    }
    return {
      ok: true,
      hasDue: true,
      due: args.dueDate === null ? null : { kind: "date", date: args.dueDate },
    };
  }
  if (hasDueAt) {
    if (args.dueAt === null) return { ok: true, hasDue: true, due: null };
    if (typeof args.dueAt !== "string") return { ok: false, message: "dueAt must be an ISO 8601 date-time or null" };
    const raw = args.dueAt.trim();
    const withOffset = /^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?)(?:Z|[+-]\d{2}:\d{2})$/i.exec(raw);
    if (withOffset) {
      if (!validProjectDate(withOffset[1]) || !Number.isFinite(Date.parse(raw))) {
        return { ok: false, message: "dueAt is not a valid ISO 8601 timestamp" };
      }
      return { ok: true, hasDue: true, due: { kind: "instant", at: new Date(raw).toISOString() } };
    }
    const naive = /^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2}(?::\d{2})?)$/.exec(raw);
    if (!naive) {
      return { ok: false, message: "dueAt must be an ISO 8601 timestamp (YYYY-MM-DDTHH:MM:SSZ or local YYYY-MM-DDTHH:MM[:SS] with timeZone)" };
    }
    if (!validProjectDate(naive[1]) || !hasTimeZone) {
      return { ok: false, message: "timeZone is required when dueAt omits a UTC offset" };
    }
    const localTimestamp = naive[2].length === 5 ? `${naive[1]} ${naive[2]}:00` : `${naive[1]} ${naive[2]}`;
    const [resolved] = await tx.sql`
      SELECT to_char((${localTimestamp}::text::timestamp AT TIME ZONE ${String(args.timeZone)}) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS utc_iso
    `;
    if (!resolved?.utc_iso) return { ok: false, message: "Could not resolve dueAt in timeZone" };
    return { ok: true, hasDue: true, due: { kind: "instant", at: new Date(String(resolved.utc_iso)).toISOString() } };
  }
  return { ok: true, hasDue: false, due: null };
}

// Both adapters submit the same normalized command to the transactional service.
async function canonicalMutation(
  args: Record<string, unknown>, action: string, expectedRevision: number,
  access: AuthorizedAccess, tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const workspaceId = access.workspaceId, taskId = String(args.taskId).trim(), mutationId = String(args.mutationId).trim();
  try {
    const resolvedDue = await resolveDueInput(args, tx);
    if (!resolvedDue.ok) return toolError("invalid_request", resolvedDue.message);
    let extensions: MutationExtensions | undefined;
    if (Object.hasOwn(args, "remainingSeconds") && (action === "create_task" || action === "update_task")) {
      const rem = args.remainingSeconds;
      if (rem !== null && (typeof rem !== "number" || !Number.isSafeInteger(rem) || rem < 0)) {
        return toolError("invalid_request", "remainingSeconds must be a non-negative integer or null");
      }
      extensions = { remainingSeconds: rem as number | null };
    }
    const data: ObjectValue = {};
    for (const [field, value] of Object.entries(args)) {
      if (["mutationId", "taskId", "expectedRevision", "scheduledDate", "dueDate", "dueAt", "timeZone", "remainingSeconds"].includes(field)) continue;
      if (field === "sourceRef" && action === "create_task") continue;
      if (field === "reason" && action === "delete_task") continue;
      if (field === "status" && action === "update_task") {
        if (value !== "completed" && value !== "open") return toolError("invalid_request", "Unsupported status");
        data.status = value;
      } else {
        data[field === "notes" ? "descriptionMarkdown" : field] = value as Json;
      }
    }
    if (resolvedDue.hasDue) data.due = resolvedDue.due;
    const status = data.status;
    delete data.status;
    if (status && !Object.keys(data).length && !extensions) action = status === "completed" ? "complete_task" : "reopen_task";
    const command = validateMutation({
      workspaceId, mutationId, entityId: taskId, expectedRevision, action,
      ...(Object.keys(data).length ? { data } : {}),
    });
    // A combined MCP title/status edit is one reviewed effect, one revision.
    if (status && action === "update_task") data.status = status;
    const key = await sha256Hex(JSON.stringify([workspaceId, access.actorId, mutationId]));
    const planId = "mcp-title-plan:" + key;
    return await tx.sql.savepoint(async (sql) => {
      const child = new PostgresAuthTransaction(sql as TransactionQuery);
      const engine = new TaskMutationEngine(child, access);
      const [prior] = await child.sql`SELECT r.*, c.record AS original, t.id AS current_task_id, t.project_id AS current_project
        FROM next_private.mutation_receipts r LEFT JOIN next_private.change_events c USING(workspace_id,change_id)
        LEFT JOIN next_private.tasks t ON t.workspace_id=r.workspace_id AND t.id=r.entity_id
        WHERE r.workspace_id=${workspaceId} AND r.principal_id=${access.actorId} AND r.mutation_id=${mutationId}`;
      // Pre-canonical MCP receipts hashed the original tool arguments. Only
      // return minimal metadata when both project scopes are still provable.
      if (prior && prior.payload_sha256 === await sha256Hex(JSON.stringify(args)) &&
          prior.entity_type === "task" && prior.entity_id === taskId && prior.actor_id === access.actorId &&
          prior.action === (expectedRevision > 0 && action !== "delete_task" ? "update_task" : action) &&
          Number(prior.before_revision) === expectedRevision && prior.original?.id === taskId &&
          typeof prior.original.projectId === "string" && !Object.hasOwn(prior.original, "fieldStates")) {
        const allowed = (project: string | null) => access.projectScope.allOwned ||
          (project == null ? access.projectScope.includeInbox : access.projectScope.projectIds.includes(project));
        if (!prior.current_task_id || !allowed(prior.original.projectId) || !allowed(prior.current_project)) {
          return toolError("forbidden", "Access changed");
        }
        return toolSuccess({ status: "idempotent_replayed", receiptId: prior.receipt_id, mutationId,
          sequence: Number(prior.sequence), afterRevision: Number(prior.after_revision), taskId });
      }
      if (prior && args.projectId != null && prior.payload_sha256 !== await engine.commandHash(command, extensions)) {
        return toolError("idempotency_payload_mismatch", "Mutation ID already belongs to another request");
      }
      if (prior && action === "create_task") {
        const [source] = await child.sql`SELECT id FROM next_private.source_refs
          WHERE workspace_id=${workspaceId} AND id=${"mcp-source-ref:" + key}`;
        if (Boolean(source) !== Boolean(args.sourceRef)) return toolError("idempotency_payload_mismatch", "Source differs");
      }
      if (access.actorKind === "connector") {
        const prepared = await engine.prepare({
          workspaceId, planId, mutationId: "mcp-title-prepare:" + key,
          expectedRevision: 0, effects: [command],
        }, null, extensions);
        if (prepared.status === 202) {
          return toolSuccess({ status: "proposed_for_review", planId, ...prepared.body });
        }
      }
      const result = await engine.mutate(command, access.actorKind === "connector" ? planId : null, false, extensions);
      const committed = inboxPreview ? result : await engine.canonicalTaskResult(result);
      const sourceRefId = args.sourceRef && action === "create_task" ? "mcp-source-ref:" + key : null;
      if (sourceRefId) {
        const attached = await attachReference(child, access, taskId, sourceRefId, args.sourceRef as Record<string, unknown>);
        if (attached.status !== 200) throw new DomainError(409, { code: "source_review_required" });
      }
      return toolSuccess({ ...committed.body, ...(sourceRefId ? { sourceRefId } : {}),
        status: prior && args.projectId != null ? "idempotent_replayed" : action === "create_task" ? "created" :
        action === "delete_task" ? "deleted" : "updated", taskId, revision: result.body.afterRevision });

    });
  } catch (error) {
    // The savepoint rolls back before a domain rejection becomes an MCP tool result.
    if (!(error instanceof DomainError)) throw error;
    return toolError(error.body.code === "revision_conflict" ? "conflict" : String(error.body.code), error.message);
  }
}

/**
 * Update task with revision conflict check, receipt, and audit trail
 */
export async function executeUpdateTask(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const mutationId = typeof args.mutationId === "string" ? args.mutationId.trim() : "";
  const taskId = typeof args.taskId === "string" ? args.taskId.trim() : "";
  const expectedRevision = typeof args.expectedRevision === "number" && Number.isSafeInteger(args.expectedRevision)
    ? args.expectedRevision
    : null;

  if (!mutationId || !taskId || expectedRevision === null || expectedRevision < 1) {
    return toolError("invalid_request", "mutationId, taskId, and valid expectedRevision are required");
  }

  const workspaceId = access.workspaceId;

  const [target] = await tx.sql`SELECT project_id FROM next_private.tasks
    WHERE workspace_id=${workspaceId} AND id=${taskId}`;
  if (inboxPreview && target?.project_id !== null) return toolError("forbidden", "Task is outside the Next Inbox");
  if (inboxPreview && args.projectId != null) return toolError("forbidden", "Only Inbox updates are available");
  return await canonicalMutation(args, "update_task", expectedRevision, access, tx, inboxPreview);
}

/**
 * Delete task: Owner performs soft deletion; Connector creates effect plan proposal
 */
export async function executeDeleteTask(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<ToolResult> {
  const mutationId = typeof args.mutationId === "string" ? args.mutationId.trim() : "";
  const taskId = typeof args.taskId === "string" ? args.taskId.trim() : "";
  const expectedRevision = typeof args.expectedRevision === "number" && Number.isSafeInteger(args.expectedRevision)
    ? args.expectedRevision
    : null;

  if (!mutationId || !taskId || expectedRevision === null || expectedRevision < 1) {
    return toolError("invalid_request", "mutationId, taskId, and valid expectedRevision are required");
  }

  return await canonicalMutation(args, "delete_task", expectedRevision, access, tx);
}

/**
 * Attach source reference
 */
export async function executeAttachSource(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<ToolResult> {
  const sourceRefId = typeof args.sourceRefId === "string" ? args.sourceRefId.trim() : "";
  const taskId = typeof args.taskId === "string" ? args.taskId.trim() : "";
  const provider = typeof args.provider === "string" ? args.provider.trim() : "";
  const containerId = typeof args.containerId === "string" ? args.containerId.trim() : "";
  const itemId = typeof args.itemId === "string" ? args.itemId.trim() : "";
  const url = typeof args.url === "string" ? args.url.trim() : null;

  if (!sourceRefId || !taskId || !provider || !containerId || !itemId) {
    return toolError("invalid_request", "sourceRefId, taskId, provider, containerId, and itemId are required");
  }

  try {
    const result = await tx.sql.savepoint(async (sql) => {
      const child = new PostgresAuthTransaction(sql as TransactionQuery);
      return await attachReference(child, access, taskId, sourceRefId, { provider, containerId, itemId, url });
    });
    if (result.status === 202) return toolSuccess({ ...result.body, status: "proposed_for_review" });
    return toolSuccess({ status: "source_attached", sourceRefId, taskId, provider, containerId, itemId, url });
  } catch (error) {
    if (!(error instanceof DomainError)) throw error;
    return toolError(String(error.body.code), error.message);
  }
}

async function attachReference(tx: PostgresAuthTransaction, access: AuthorizedAccess, taskId: string,
  sourceRefId: string, ref: Record<string, unknown>) {
  const workspaceId = access.workspaceId;
  const [target] = await tx.sql`SELECT t.project_id FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id,id)
    WHERE t.workspace_id=${workspaceId} AND t.id=${taskId} AND e.deleted_at IS NULL AND e.purged_at IS NULL`;
  if (!target || (!access.projectScope.allOwned && (target.project_id == null
      ? !access.projectScope.includeInbox : !access.projectScope.projectIds.includes(target.project_id)))) {
    throw new DomainError(403, { code: "forbidden" });
  }
  const key = await sha256Hex(JSON.stringify([workspaceId, access.actorId, sourceRefId]));
  const planId = "mcp-source-plan:" + key;
  const [previous] = await tx.sql`SELECT observed_at FROM next_private.source_refs
    WHERE workspace_id=${workspaceId} AND id=${sourceRefId} AND target_entity_id=${taskId}`;
  const command = validateMutation({ workspaceId, action: "add_source_reference", mutationId: "mcp-source:" + key,
    entityId: sourceRefId, expectedRevision: 0, data: { entityType: "task", entityId: taskId,
      provider: ref.provider as Json, sourceAccountId: null, sourceContainerId: ref.containerId as Json,
      sourceItemId: ref.itemId as Json, url: (ref.url ?? null) as Json,
      observedAt: previous ? new Date(previous.observed_at).toISOString() : new Date().toISOString() } });
  const engine = new TaskMutationEngine(tx, access);
  if (access.actorKind === "connector") {
    const plan = await engine.prepare({ workspaceId, planId, expectedRevision: 0,
      mutationId: "mcp-source-prepare:" + key, effects: [command] });
    if (plan.status === 202) return plan;
  }
  return await engine.mutate(command, access.actorKind === "connector" ? planId : null);
}

/**
 * Record sync run execution outcome
 */
export async function executeRecordSyncResult(
  args: Record<string, unknown>,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<ToolResult> {
  const runId = typeof args.runId === "string" ? args.runId.trim() : "";
  const occurrenceKey = typeof args.occurrenceKey === "string" ? args.occurrenceKey.trim() : "";
  const status = typeof args.status === "string" && ["succeeded", "partial", "failed"].includes(args.status)
    ? (args.status as "succeeded" | "partial" | "failed")
    : null;

  if (!runId || !occurrenceKey || !status) {
    return toolError("invalid_request", "runId, occurrenceKey, and status (succeeded|partial|failed) are required");
  }

  const connectionId = access.connectionId;
  if (!connectionId) return toolError("forbidden", "Active connection required");
  const key = await sha256Hex(JSON.stringify([access.workspaceId, connectionId, occurrenceKey, runId]));
  try {
    return await tx.sql.savepoint(async (sql) => {
      const transaction = new PostgresAuthTransaction(sql as TransactionQuery);
      await handleStartRun({ runId, connectionId, occurrenceKey, expectedRevision: 0,
        mutationId: "mcp-run-start:" + key, scheduledFor: null }, access, transaction);
      const outcome = await handleReportRunOutcome(runId, { expectedRevision: 1, status,
        mutationId: "mcp-run-outcome:" + key, effectPlanId: args.effectPlanId as Json ?? null,
        receiptIds: args.receiptIds as Json ?? [], errorCode: args.errorCode as Json ?? null,
        sourceHealth: args.sourceHealth as Json ?? "unknown" }, access, transaction);
      const record = outcome.body.record as ObjectValue;
      return toolSuccess({ status: "recorded", runId, occurrenceKey, syncStatus: record.status,
        ...record.counts as ObjectValue, receipt: outcome.body.receipt });
    });
  } catch (error) {
    if (!(error instanceof DomainError)) throw error;
    return toolError(String(error.body.code), error.message);
  }
}
