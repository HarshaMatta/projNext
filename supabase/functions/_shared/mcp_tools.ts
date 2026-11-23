import { handleStartRun, handleReportRunOutcome } from "./runs_endpoints.ts";
import type { AuthorizedAccess } from "./auth.ts";
import { DomainError } from "./domain_error.ts";
import { type Json, type ObjectValue, validateMutation } from "./mutation_json.ts";
import { TaskMutationEngine } from "./task_mutations.ts";
import { PostgresAuthTransaction, type TransactionQuery } from "./postgres_auth.ts";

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
  dueDate: string | null;
  priority: "P1" | "P2" | "P3" | "P4" | null;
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
  const limitParam = typeof args.limit === "number" && Number.isSafeInteger(args.limit)
    ? Math.min(Math.max(1, args.limit), 50)
    : 50;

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

  // Build query rows
  let rows: Record<string, unknown>[] = [];
  if (projectIdParam !== undefined) {
    if (projectIdParam === null) {
      // Inbox
      if (statusParam === "all") {
        rows = await tx.sql`
          SELECT t.*, e.revision, e.created_at, e.updated_at
          FROM next_private.tasks t
          JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
          WHERE t.workspace_id = ${workspaceId}
            AND t.project_id IS NULL
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
          ORDER BY t.sort_key ASC
          LIMIT ${limitParam}
        `;
      } else {
        rows = await tx.sql`
          SELECT t.*, e.revision, e.created_at, e.updated_at
          FROM next_private.tasks t
          JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
          WHERE t.workspace_id = ${workspaceId}
            AND t.project_id IS NULL
            AND t.status = ${statusParam}
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
          ORDER BY t.sort_key ASC
          LIMIT ${limitParam}
        `;
      }
    } else {
      // Specific project
      if (statusParam === "all") {
        rows = await tx.sql`
          SELECT t.*, e.revision, e.created_at, e.updated_at
          FROM next_private.tasks t
          JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
          WHERE t.workspace_id = ${workspaceId}
            AND t.project_id = ${projectIdParam}
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
          ORDER BY t.sort_key ASC
          LIMIT ${limitParam}
        `;
      } else {
        rows = await tx.sql`
          SELECT t.*, e.revision, e.created_at, e.updated_at
          FROM next_private.tasks t
          JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
          WHERE t.workspace_id = ${workspaceId}
            AND t.project_id = ${projectIdParam}
            AND t.status = ${statusParam}
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
          ORDER BY t.sort_key ASC
          LIMIT ${limitParam}
        `;
      }
    }
  } else {
    // Unspecified project: if connector, scope to allowed projects + inbox if allowed
    if (access.actorKind === "connector") {
      const allowedProjects = [...access.projectScope.projectIds];
      const includeInbox = access.projectScope.includeInbox;
      if (allowedProjects.length > 0 && includeInbox) {
        if (statusParam === "all") {
          rows = await tx.sql`
            SELECT t.*, e.revision, e.created_at, e.updated_at
            FROM next_private.tasks t
            JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
            WHERE t.workspace_id = ${workspaceId}
              AND (t.project_id = ANY(${tx.sql.array(allowedProjects)}::text[]) OR t.project_id IS NULL)
              AND e.deleted_at IS NULL AND e.purged_at IS NULL
            ORDER BY t.sort_key ASC
            LIMIT ${limitParam}
          `;
        } else {
          rows = await tx.sql`
            SELECT t.*, e.revision, e.created_at, e.updated_at
            FROM next_private.tasks t
            JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
            WHERE t.workspace_id = ${workspaceId}
              AND (t.project_id = ANY(${tx.sql.array(allowedProjects)}::text[]) OR t.project_id IS NULL)
              AND t.status = ${statusParam}
              AND e.deleted_at IS NULL AND e.purged_at IS NULL
            ORDER BY t.sort_key ASC
            LIMIT ${limitParam}
          `;
        }
      } else if (allowedProjects.length > 0) {
        if (statusParam === "all") {
          rows = await tx.sql`
            SELECT t.*, e.revision, e.created_at, e.updated_at
            FROM next_private.tasks t
            JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
            WHERE t.workspace_id = ${workspaceId}
              AND t.project_id = ANY(${tx.sql.array(allowedProjects)}::text[])
              AND e.deleted_at IS NULL AND e.purged_at IS NULL
            ORDER BY t.sort_key ASC
            LIMIT ${limitParam}
          `;
        } else {
          rows = await tx.sql`
            SELECT t.*, e.revision, e.created_at, e.updated_at
            FROM next_private.tasks t
            JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
            WHERE t.workspace_id = ${workspaceId}
              AND t.project_id = ANY(${tx.sql.array(allowedProjects)}::text[])
              AND t.status = ${statusParam}
              AND e.deleted_at IS NULL AND e.purged_at IS NULL
            ORDER BY t.sort_key ASC
            LIMIT ${limitParam}
          `;
        }
      } else if (includeInbox) {
        if (statusParam === "all") {
          rows = await tx.sql`
            SELECT t.*, e.revision, e.created_at, e.updated_at
            FROM next_private.tasks t
            JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
            WHERE t.workspace_id = ${workspaceId}
              AND t.project_id IS NULL
              AND e.deleted_at IS NULL AND e.purged_at IS NULL
            ORDER BY t.sort_key ASC
            LIMIT ${limitParam}
          `;
        } else {
          rows = await tx.sql`
            SELECT t.*, e.revision, e.created_at, e.updated_at
            FROM next_private.tasks t
            JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
            WHERE t.workspace_id = ${workspaceId}
              AND t.project_id IS NULL
              AND t.status = ${statusParam}
              AND e.deleted_at IS NULL AND e.purged_at IS NULL
            ORDER BY t.sort_key ASC
            LIMIT ${limitParam}
          `;
        }
      }
    } else {
      // Owner: all tasks
      if (statusParam === "all") {
        rows = await tx.sql`
          SELECT t.*, e.revision, e.created_at, e.updated_at
          FROM next_private.tasks t
          JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
          WHERE t.workspace_id = ${workspaceId}
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
          ORDER BY t.sort_key ASC
          LIMIT ${limitParam}
        `;
      } else {
        rows = await tx.sql`
          SELECT t.*, e.revision, e.created_at, e.updated_at
          FROM next_private.tasks t
          JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
          WHERE t.workspace_id = ${workspaceId}
            AND t.status = ${statusParam}
            AND e.deleted_at IS NULL AND e.purged_at IS NULL
          ORDER BY t.sort_key ASC
          LIMIT ${limitParam}
        `;
      }
    }
  }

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

  const tasks: TaskRecord[] = rows.map((r) => ({
    id: r.id as string,
    workspaceId,
    projectId: (r.project_id as string) ?? null,
    sortKey: r.sort_key as string,
    title: r.title as string,
    notes: (r.description_markdown as string) ?? "",
    status: r.status as "open" | "completed",
    completedAt: r.completed_at ? (r.completed_at as Date).toISOString() : null,
    dueDate: r.due_date ? String(r.due_date) : null,
    priority: (r.priority as "P1" | "P2" | "P3" | "P4") ?? null,
    tags: (r.tags as string[]) ?? [],
    links: (r.links as string[]) ?? [],
    revision: Number(r.revision),
    createdAt: (r.created_at as Date).toISOString(),
    updatedAt: (r.updated_at as Date).toISOString(),
    sources: sourcesByTask.get(r.id as string) ?? [],
  }));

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
    SELECT t.*, e.revision, e.created_at, e.updated_at
    FROM next_private.tasks t
    JOIN next_private.entities e ON e.workspace_id = t.workspace_id AND e.id = t.id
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

  const task: TaskRecord = {
    id: r.id as string,
    workspaceId,
    projectId,
    sortKey: r.sort_key as string,
    title: r.title as string,
    notes: (r.description_markdown as string) ?? "",
    status: r.status as "open" | "completed",
    completedAt: r.completed_at ? (r.completed_at as Date).toISOString() : null,
    dueDate: r.due_date ? String(r.due_date) : null,
    priority: (r.priority as "P1" | "P2" | "P3" | "P4") ?? null,
    tags: (r.tags as string[]) ?? [],
    links: (r.links as string[]) ?? [],
    revision: Number(r.revision),
    createdAt: (r.created_at as Date).toISOString(),
    updatedAt: (r.updated_at as Date).toISOString(),
    sources,
  };

  return toolSuccess(task);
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

  const workspaceId = access.workspaceId;

  if (args.projectId == null) return await inboxMutation(args, "create_task", 0, access, tx, inboxPreview);

  // Idempotency check: see if receipt already exists
  const existingReceipts = await tx.sql`
    SELECT * FROM next_private.mutation_receipts
    WHERE workspace_id = ${workspaceId}
      AND principal_id = ${access.actorId}
      AND mutation_id = ${mutationId}
  `;
  if (existingReceipts.length === 1) {
    const existing = existingReceipts[0];
    if (existing.payload_sha256 !== await sha256Hex(JSON.stringify(args))) {
      return toolError("idempotency_payload_mismatch", "Mutation ID already belongs to a different operation");
    }
    return toolSuccess({
      status: "idempotent_replayed",
      receiptId: existing.receipt_id,
      mutationId: existing.mutation_id,
      sequence: Number(existing.sequence),
      afterRevision: Number(existing.after_revision),
      taskId: existing.entity_id,
    });
  }

  const projectId = typeof args.projectId === "string" && args.projectId.trim()
    ? args.projectId.trim()
    : null;

  // Scope check for project
  if (access.actorKind === "connector") {
    if (projectId === null && !access.projectScope.includeInbox) {
      return toolError("forbidden", "Inbox creation is not permitted for this connection");
    }
    if (projectId !== null && !access.projectScope.projectIds.includes(projectId)) {
      return toolError("forbidden", `Project ${projectId} is not in granted scope`);
    }
  }

  // Verify project exists if specified
  if (projectId !== null) {
    const projCheck = await tx.sql`
      SELECT id FROM next_private.projects
      WHERE workspace_id = ${workspaceId} AND id = ${projectId}
    `;
    if (projCheck.length === 0) {
      return toolError("not_found", `Project ${projectId} not found`);
    }
  }

  const scheduledDate = typeof args.scheduledDate === "string" && /^\d{4}-\d{2}-\d{2}$/.test(args.scheduledDate)
    ? args.scheduledDate
    : null;

  const priority = ["P1", "P2", "P3", "P4"].includes(args.priority as string)
    ? (args.priority as "P1" | "P2" | "P3" | "P4")
    : null;

  const notes = typeof args.notes === "string" ? args.notes : "";
  const links = Array.isArray(args.links) ? args.links.filter((l) => typeof l === "string") : [];
  const sortKey = typeof args.sortKey === "string" && args.sortKey.trim()
    ? args.sortKey.trim()
    : `k_${Date.now()}_${taskId.slice(0, 8)}`;

  // 1. Insert entity row
  await tx.sql`
    INSERT INTO next_private.entities (
      workspace_id, id, entity_type, revision, scope_inbox
    ) VALUES (
      ${workspaceId}, ${taskId}, 'task', 1, ${projectId === null}
    )
  `;

  // 2. Insert task body row
  if (scheduledDate) {
    await tx.sql`
      INSERT INTO next_private.tasks (
        workspace_id, id, project_id, sort_key, title, description_markdown,
        status, due_kind, due_date, priority, links
      ) VALUES (
        ${workspaceId}, ${taskId}, ${projectId}, ${sortKey}, ${title}, ${notes},
        'open', 'date', ${scheduledDate}::date, ${priority}, ${tx.sql.array(links)}::text[]
      )
    `;
  } else {
    await tx.sql`
      INSERT INTO next_private.tasks (
        workspace_id, id, project_id, sort_key, title, description_markdown,
        status, priority, links
      ) VALUES (
        ${workspaceId}, ${taskId}, ${projectId}, ${sortKey}, ${title}, ${notes},
        'open', ${priority}, ${tx.sql.array(links)}::text[]
      )
    `;
  }

  // 3. Optional sourceRef attachment
  let sourceRefId: string | null = null;
  const sourceRefArg = args.sourceRef as Record<string, unknown> | undefined;
  if (sourceRefArg && typeof sourceRefArg === "object") {
    const provider = typeof sourceRefArg.provider === "string" ? sourceRefArg.provider.trim() : "";
    const containerId = typeof sourceRefArg.containerId === "string" ? sourceRefArg.containerId.trim() : "";
    const itemId = typeof sourceRefArg.itemId === "string" ? sourceRefArg.itemId.trim() : "";
    const url = typeof sourceRefArg.url === "string" ? sourceRefArg.url.trim() : null;

    if (provider && containerId && itemId) {
      sourceRefId = crypto.randomUUID();
      await tx.sql`
        INSERT INTO next_private.entities (
          workspace_id, id, entity_type, revision
        ) VALUES (
          ${workspaceId}, ${sourceRefId}, 'source_reference', 1
        )
      `;
      await tx.sql`
        INSERT INTO next_private.source_refs (
          workspace_id, id, target_entity_id, target_entity_type, provider,
          source_container_id, source_item_id, url, observed_at
        ) VALUES (
          ${workspaceId}, ${sourceRefId}, ${taskId}, 'task', ${provider},
          ${containerId}, ${itemId}, ${url}, clock_timestamp()
        )
      `;
    }
  }

  // 4. Allocate sequence
  const [seqRow] = await tx.sql`SELECT next_private.allocate_sequence(${workspaceId}) AS seq`;
  const sequence = Number(seqRow.seq);

  // 5. Record mutation receipt
  const receiptId = crypto.randomUUID();
  const changeId = crypto.randomUUID();
  const payloadSha256 = await sha256Hex(JSON.stringify(args));

  await tx.sql`
    INSERT INTO next_private.mutation_receipts (
      workspace_id, principal_id, mutation_id, receipt_id, actor_id, action,
      entity_id, entity_type, before_revision, after_revision, change_id,
      sequence, outcome, payload_sha256
    ) VALUES (
      ${workspaceId}, ${access.actorId}, ${mutationId}, ${receiptId}, ${access.actorId}, 'create_task',
      ${taskId}, 'task', 0, 1, ${changeId},
      ${sequence}, 'applied', ${payloadSha256}
    )
  `;

  // 6. Record change event
  const nowIso = new Date().toISOString();

  const taskRecord = {
    id: taskId,
    workspaceId,
    projectId,
    sortKey,
    title,
    notes,
    status: "open",
    dueDate: scheduledDate,
    priority,
    links,
    revision: 1,
  };

  await tx.sql`
    INSERT INTO next_private.change_events (
      workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at
    ) VALUES (
      ${workspaceId}, ${changeId}, ${sequence}, ${taskId}, 1, 'upsert',
      ${tx.sql.json(taskRecord)}, ${nowIso}::timestamptz, ${nowIso}::timestamptz + interval '2160 hours'
    )
  `;

  return toolSuccess({
    status: "created",
    receiptId,
    mutationId,
    sequence,
    taskId,
    revision: 1,
    title,
    projectId,
    sourceRefId,
  });
}

// Both adapters submit the same normalized command to the transactional service.
async function inboxMutation(
  args: Record<string, unknown>, action: string, expectedRevision: number,
  access: AuthorizedAccess, tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const workspaceId = access.workspaceId, taskId = String(args.taskId).trim(), mutationId = String(args.mutationId).trim();
  try {
    const data: ObjectValue = {};
    for (const [field, value] of Object.entries(args)) {
      if (["mutationId", "taskId", "expectedRevision"].includes(field)) continue;
      if (field === "reason" && action === "delete_task") continue;
      if (field === "status" && action === "update_task") {
        if (value !== "completed" && value !== "open") return toolError("invalid_request", "Unsupported status");
        action = value === "completed" ? "complete_task" : "reopen_task";
      } else if (field === "scheduledDate") {
        data.due = value === null ? null : typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value)
          ? { kind: "date", date: value } : { kind: "instant", at: value as Json };
      } else {
        data[field === "notes" ? "descriptionMarkdown" : field] = value as Json;
      }
    }
    const command = validateMutation({
      workspaceId, mutationId, entityId: taskId, expectedRevision, action,
      ...(Object.keys(data).length ? { data } : {}),
    });
    const key = await sha256Hex(JSON.stringify([workspaceId, access.actorId, mutationId]));
    const planId = "mcp-title-plan:" + key;
    return await tx.sql.savepoint(async (sql) => {
      const engine = new TaskMutationEngine(new PostgresAuthTransaction(sql as TransactionQuery), access);
      if (access.actorKind === "connector") {
        const prepared = await engine.prepare({
          workspaceId, planId, mutationId: "mcp-title-prepare:" + key,
          expectedRevision: 0, effects: [command],
        });
        if (prepared.status === 202) {
          return toolSuccess({ status: "proposed_for_review", planId, ...prepared.body });
        }
      }
      const result = await engine.mutate(command, access.actorKind === "connector" ? planId : null);
      const committed = inboxPreview ? result : await engine.canonicalTaskResult(result);
      return toolSuccess({ ...committed.body, status: action === "create_task" ? "created" :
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
  if (target?.project_id === null || (Object.hasOwn(args, "projectId") && args.projectId === null)) {
    return await inboxMutation(args, "update_task", expectedRevision, access, tx, inboxPreview);
  }

  // Preserve exact retries of receipts issued by the original MCP adapter.
  const existingReceipts = await tx.sql`
    SELECT * FROM next_private.mutation_receipts
    WHERE workspace_id = ${workspaceId}
      AND principal_id = ${access.actorId}
      AND mutation_id = ${mutationId}
  `;
  const existing = existingReceipts[0];
  if (existing?.action === "update_task" && existing.entity_id === taskId &&
      existing.payload_sha256 === await sha256Hex(JSON.stringify(args))) {
    return toolSuccess({
      status: "idempotent_replayed",
      receiptId: existing.receipt_id,
      mutationId: existing.mutation_id,
      sequence: Number(existing.sequence),
      afterRevision: Number(existing.after_revision),
      taskId: existing.entity_id,
    });
  }

  // A legacy field update must not consume a mutation ID already reserved for a reviewed edit.
  const [reserved] = await tx.sql`SELECT 1 FROM next_private.plan_operation_bindings
    WHERE workspace_id=${workspaceId} AND principal_id=${access.actorId}
      AND (mutation_id=${mutationId} OR child_mutation_id=${mutationId})`;
  if (existing || reserved) {
    return toolError("idempotency_payload_mismatch", "Mutation ID already belongs to a different operation");
  }

  // Lock existing entity and task
  const rows = await tx.sql`
    SELECT e.revision, e.deleted_at, t.*
    FROM next_private.entities e
    JOIN next_private.tasks t ON t.workspace_id = e.workspace_id AND t.id = e.id
    WHERE e.workspace_id = ${workspaceId} AND e.id = ${taskId}
    FOR UPDATE OF e, t
  `;

  if (rows.length === 0 || rows[0].deleted_at !== null) {
    return toolError("not_found", `Task ${taskId} not found or deleted`);
  }

  const currentTask = rows[0];
  const currentRev = Number(currentTask.revision);

  // Revision conflict check
  if (currentRev !== expectedRevision) {
    return toolError("conflict", `Revision mismatch: expected ${expectedRevision}, current is ${currentRev}`);
  }

  // Destination project check if moving
  const currentProjectId: string | null = (currentTask.project_id as string | null) ?? null;
  let newProjectId: string | null = currentProjectId;
  if ("projectId" in args) {
    newProjectId = typeof args.projectId === "string" && args.projectId.trim()
      ? args.projectId.trim()
      : null;
    if (access.actorKind === "connector") {
      if (newProjectId === null && !access.projectScope.includeInbox) {
        return toolError("forbidden", "Destination project (inbox) not in granted scope");
      }
      if (newProjectId !== null && !access.projectScope.projectIds.includes(newProjectId)) {
        return toolError("forbidden", `Destination project ${newProjectId} not in granted scope`);
      }
    }
    if (newProjectId !== null) {
      const pCheck = await tx.sql`SELECT id FROM next_private.projects WHERE workspace_id = ${workspaceId} AND id = ${newProjectId}`;
      if (pCheck.length === 0) {
        return toolError("not_found", `Project ${newProjectId} not found`);
      }
    }
  }

  const newTitle = typeof args.title === "string" && args.title.trim()
    ? args.title.trim()
    : (currentTask.title as string);

  const newNotes = typeof args.notes === "string"
    ? args.notes
    : (currentTask.description_markdown as string);

  const newStatus = args.status === "completed" || args.status === "open"
    ? args.status
    : (currentTask.status as string);

  const newPriority = ["P1", "P2", "P3", "P4"].includes(args.priority as string)
    ? args.priority
    : ("priority" in args && args.priority === null ? null : currentTask.priority);

  // 1. Advance entity revision
  const nextRev = expectedRevision + 1;
  await tx.sql`
    UPDATE next_private.entities
    SET revision = ${nextRev}, updated_at = clock_timestamp(), scope_inbox = ${newProjectId === null}
    WHERE workspace_id = ${workspaceId} AND id = ${taskId}
  `;

  // 2. Update task fields
  if (newStatus === "completed") {
    await tx.sql`
      UPDATE next_private.tasks SET
        title = ${newTitle},
        description_markdown = ${newNotes},
        status = ${newStatus},
        completed_at = COALESCE(completed_at, clock_timestamp()),
        project_id = ${newProjectId},
        priority = ${newPriority}
      WHERE workspace_id = ${workspaceId} AND id = ${taskId}
    `;
  } else {
    await tx.sql`
      UPDATE next_private.tasks SET
        title = ${newTitle},
        description_markdown = ${newNotes},
        status = ${newStatus},
        completed_at = NULL,
        project_id = ${newProjectId},
        priority = ${newPriority}
      WHERE workspace_id = ${workspaceId} AND id = ${taskId}
    `;
  }

  // 3. Allocate sequence
  const [seqRow] = await tx.sql`SELECT next_private.allocate_sequence(${workspaceId}) AS seq`;
  const sequence = Number(seqRow.seq);

  // 4. Record mutation receipt
  const receiptId = crypto.randomUUID();
  const changeId = crypto.randomUUID();
  const payloadSha256 = await sha256Hex(JSON.stringify(args));

  await tx.sql`
    INSERT INTO next_private.mutation_receipts (
      workspace_id, principal_id, mutation_id, receipt_id, actor_id, action,
      entity_id, entity_type, before_revision, after_revision, change_id,
      sequence, outcome, payload_sha256
    ) VALUES (
      ${workspaceId}, ${access.actorId}, ${mutationId}, ${receiptId}, ${access.actorId}, 'update_task',
      ${taskId}, 'task', ${expectedRevision}, ${nextRev}, ${changeId},
      ${sequence}, 'applied', ${payloadSha256}
    )
  `;

  // 5. Change event
  const nowIso = new Date().toISOString();

  const updatedRecord = {
    id: taskId,
    workspaceId,
    projectId: newProjectId,
    title: newTitle,
    notes: newNotes,
    status: newStatus,
    priority: newPriority,
    revision: nextRev,
  };

  await tx.sql`
    INSERT INTO next_private.change_events (
      workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at
    ) VALUES (
      ${workspaceId}, ${changeId}, ${sequence}, ${taskId}, ${nextRev}, 'upsert',
      ${tx.sql.json(updatedRecord)}, ${nowIso}::timestamptz, ${nowIso}::timestamptz + interval '2160 hours'
    )
  `;

  return toolSuccess({
    status: "updated",
    receiptId,
    mutationId,
    sequence,
    taskId,
    beforeRevision: expectedRevision,
    afterRevision: nextRev,
    title: newTitle,
    taskStatus: newStatus,
    projectId: newProjectId,
  });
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

  const workspaceId = access.workspaceId;

  const [target] = await tx.sql`SELECT project_id FROM next_private.tasks
    WHERE workspace_id=${workspaceId} AND id=${taskId}`;
  if (target?.project_id === null) return await inboxMutation(args, "delete_task", expectedRevision, access, tx);

  // Idempotency check
  const existingReceipts = await tx.sql`
    SELECT * FROM next_private.mutation_receipts
    WHERE workspace_id = ${workspaceId}
      AND principal_id = ${access.actorId}
      AND mutation_id = ${mutationId}
  `;
  if (existingReceipts.length === 1) {
    const existing = existingReceipts[0];
    if (existing.payload_sha256 !== await sha256Hex(JSON.stringify(args))) {
      return toolError("idempotency_payload_mismatch", "Mutation ID already belongs to a different operation");
    }
    return toolSuccess({
      status: "idempotent_replayed",
      receiptId: existing.receipt_id,
      mutationId: existing.mutation_id,
      sequence: Number(existing.sequence),
      afterRevision: Number(existing.after_revision),
      taskId: existing.entity_id,
    });
  }

  // Lock existing entity
  const rows = await tx.sql`
    SELECT e.revision, e.deleted_at, t.project_id
    FROM next_private.entities e
    JOIN next_private.tasks t ON t.workspace_id = e.workspace_id AND t.id = e.id
    WHERE e.workspace_id = ${workspaceId} AND e.id = ${taskId}
    FOR UPDATE OF e
  `;

  if (rows.length === 0 || rows[0].deleted_at !== null) {
    return toolError("not_found", `Task ${taskId} not found or already deleted`);
  }

  const currentRev = Number(rows[0].revision);
  if (currentRev !== expectedRevision) {
    return toolError("conflict", `Revision mismatch: expected ${expectedRevision}, current is ${currentRev}`);
  }

  const payloadSha256 = await sha256Hex(JSON.stringify(args));
  const reason = typeof args.reason === "string" ? args.reason : "assistant_task_deletion";

  // If connector: Next V2 Safety Specification requires proposal submission, NOT unattended destructive delete
  if (access.actorKind === "connector") {
    const planId = crypto.randomUUID();
    const proposalId = crypto.randomUUID();

    // 1. Insert effect_plan entity
    await tx.sql`
      INSERT INTO next_private.entities (workspace_id, id, entity_type, revision)
      VALUES (${workspaceId}, ${planId}, 'effect_plan', 1)
    `;

    // 2. Insert effect_plan body
    const effects = [
      {
        action: "delete_task",
        taskId,
        expectedRevision,
        reason,
      },
    ];

    await tx.sql`
      INSERT INTO next_private.effect_plans (
        workspace_id, id, payload_sha256, origin, connection_id, requires_review,
        review_reasons, status, effects
      ) VALUES (
        ${workspaceId}, ${planId}, ${payloadSha256}, 'connector', ${access.connectionId}, true,
        ARRAY['assistant_task_deletion']::text[], 'awaiting_review', ${tx.sql.json(effects)}
      )
    `;

    // 3. Insert proposal entity
    await tx.sql`
      INSERT INTO next_private.entities (workspace_id, id, entity_type, revision)
      VALUES (${workspaceId}, ${proposalId}, 'proposal', 1)
    `;

    // 4. Insert proposal body
    await tx.sql`
      INSERT INTO next_private.proposals (
        workspace_id, id, plan_id, payload_sha256, status, review_reasons
      ) VALUES (
        ${workspaceId}, ${proposalId}, ${planId}, ${payloadSha256}, 'pending',
        ARRAY['assistant_task_deletion']::text[]
      )
    `;

    // 5. Link plan target
    await tx.sql`
      INSERT INTO next_private.plan_targets (workspace_id, plan_id, target_id)
      VALUES (${workspaceId}, ${planId}, ${taskId})
    `;

    // Allocate sequence and record receipt
    const [seqRow] = await tx.sql`SELECT next_private.allocate_sequence(${workspaceId}) AS seq`;
    const sequence = Number(seqRow.seq);
    const receiptId = crypto.randomUUID();
    const changeId = crypto.randomUUID();

    await tx.sql`
      INSERT INTO next_private.mutation_receipts (
        workspace_id, principal_id, mutation_id, receipt_id, actor_id, action,
        entity_id, entity_type, before_revision, after_revision, change_id,
        sequence, outcome, payload_sha256
      ) VALUES (
        ${workspaceId}, ${access.actorId}, ${mutationId}, ${receiptId}, ${access.actorId}, 'propose_delete_task',
        ${proposalId}, 'proposal', 0, 1, ${changeId},
        ${sequence}, 'applied', ${payloadSha256}
      )
    `;

    return toolSuccess({
      status: "proposed_for_review",
      message: "Destructive task deletion submitted as proposal requiring owner review",
      proposalId,
      planId,
      receiptId,
      sequence,
      taskId,
    });
  }

  // If owner: perform direct soft delete
  const nextRev = expectedRevision + 1;
  const nowIso = new Date().toISOString();
  await tx.sql`
    UPDATE next_private.entities SET
      revision = ${nextRev},
      updated_at = ${nowIso}::timestamptz,
      deleted_at = ${nowIso}::timestamptz,
      purge_after = ${nowIso}::timestamptz + interval '720 hours'
    WHERE workspace_id = ${workspaceId} AND id = ${taskId}
  `;

  const [seqRow] = await tx.sql`SELECT next_private.allocate_sequence(${workspaceId}) AS seq`;
  const sequence = Number(seqRow.seq);
  const receiptId = crypto.randomUUID();
  const changeId = crypto.randomUUID();

  await tx.sql`
    INSERT INTO next_private.mutation_receipts (
      workspace_id, principal_id, mutation_id, receipt_id, actor_id, action,
      entity_id, entity_type, before_revision, after_revision, change_id,
      sequence, outcome, payload_sha256
    ) VALUES (
      ${workspaceId}, ${access.actorId}, ${mutationId}, ${receiptId}, ${access.actorId}, 'delete_task',
      ${taskId}, 'task', ${expectedRevision}, ${nextRev}, ${changeId},
      ${sequence}, 'applied', ${payloadSha256}
    )
  `;

  await tx.sql`
    INSERT INTO next_private.change_events (
      workspace_id, change_id, sequence, entity_id, revision, kind, record, committed_at, expires_at
    ) VALUES (
      ${workspaceId}, ${changeId}, ${sequence}, ${taskId}, ${nextRev}, 'tombstone',
      ${tx.sql.json({ id: taskId, deletedAt: nowIso })}, ${nowIso}::timestamptz, ${nowIso}::timestamptz + interval '2160 hours'
    )
  `;

  return toolSuccess({
    status: "deleted",
    receiptId,
    mutationId,
    sequence,
    taskId,
    beforeRevision: expectedRevision,
    afterRevision: nextRev,
  });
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

  const workspaceId = access.workspaceId;

  // Check task exists
  const taskRows = await tx.sql`
    SELECT id, project_id FROM next_private.tasks
    WHERE workspace_id = ${workspaceId} AND id = ${taskId}
  `;
  if (taskRows.length === 0) {
    return toolError("not_found", `Task ${taskId} not found`);
  }

  // Check if sourceRef entity already exists
  const existingEntities = await tx.sql`
    SELECT id FROM next_private.entities
    WHERE workspace_id = ${workspaceId} AND id = ${sourceRefId}
  `;

  if (existingEntities.length === 0) {
    await tx.sql`
      INSERT INTO next_private.entities (workspace_id, id, entity_type, revision)
      VALUES (${workspaceId}, ${sourceRefId}, 'source_reference', 1)
    `;
  }

  // Insert or update source reference
  await tx.sql`
    INSERT INTO next_private.source_refs (
      workspace_id, id, target_entity_id, target_entity_type, provider,
      source_container_id, source_item_id, url, observed_at
    ) VALUES (
      ${workspaceId}, ${sourceRefId}, ${taskId}, 'task', ${provider},
      ${containerId}, ${itemId}, ${url}, clock_timestamp()
    )
    ON CONFLICT (workspace_id, provider, source_account_id, source_container_id, source_item_id)
    DO UPDATE SET
      target_entity_id = EXCLUDED.target_entity_id,
      url = EXCLUDED.url,
      observed_at = EXCLUDED.observed_at
  `;

  return toolSuccess({
    status: "source_attached",
    sourceRefId,
    taskId,
    provider,
    containerId,
    itemId,
    url,
  });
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
