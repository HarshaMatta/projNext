import { handleStartRun, handleReportRunOutcome } from "./runs_endpoints.ts";
import type { AuthorizedAccess } from "./auth.ts";
import { DomainError } from "./domain_error.ts";
import { type Json, type ObjectValue, payloadHash, validateMutation } from "./mutation_json.ts";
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

  if (inboxPreview && args.projectId != null) return toolError("forbidden", "Only Inbox capture is available");
  return await canonicalMutation(args, "create_task", 0, access, tx, inboxPreview);
}

// Both adapters submit the same normalized command to the transactional service.
async function canonicalMutation(
  args: Record<string, unknown>, action: string, expectedRevision: number,
  access: AuthorizedAccess, tx: PostgresAuthTransaction,
  inboxPreview = false,
): Promise<ToolResult> {
  const workspaceId = access.workspaceId, taskId = String(args.taskId).trim(), mutationId = String(args.mutationId).trim();
  try {
    const data: ObjectValue = {};
    for (const [field, value] of Object.entries(args)) {
      if (["mutationId", "taskId", "expectedRevision"].includes(field)) continue;
      if (field === "sourceRef" && action === "create_task") continue;
      if (field === "reason" && action === "delete_task") continue;
      if (field === "status" && action === "update_task") {
        if (value !== "completed" && value !== "open") return toolError("invalid_request", "Unsupported status");
        data.status = value;
      } else if (field === "scheduledDate") {
        data.due = value === null ? null : typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value)
          ? { kind: "date", date: value } : { kind: "instant", at: value as Json };
      } else {
        data[field === "notes" ? "descriptionMarkdown" : field] = value as Json;
      }
    }
    const status = data.status;
    delete data.status;
    if (status && !Object.keys(data).length) action = status === "completed" ? "complete_task" : "reopen_task";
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
      if (prior && args.projectId != null && prior.payload_sha256 !== await payloadHash(command)) {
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
        });
        if (prepared.status === 202) {
          return toolSuccess({ status: "proposed_for_review", planId, ...prepared.body });
        }
      }
      const result = await engine.mutate(command, access.actorKind === "connector" ? planId : null);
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
