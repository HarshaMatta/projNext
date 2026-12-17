import { planningRead, planningTools } from "./planning.ts";
import type { AccessRequest, AuthorizedAccess } from "./auth.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";
import { conforms, type Json } from "./mutation_json.ts";
import {
  executeAttachSource,
  executeCreateProject,
  executeCreateTask,
  executeDeleteTask,
  executeGetTask,
  executeListTasks,
  executeRecordSyncResult,
  executeUpdateProject,
  executeUpdateTask,
  PROJECT_PALETTES,
  type ToolResult,
} from "./mcp_tools.ts";

export interface JsonRpcRequest {
  jsonrpc: "2.0";
  id?: string | number | null;
  method: string;
  params?: Record<string, unknown>;
}

export interface JsonRpcResponse {
  jsonrpc: "2.0";
  id: string | number | null;
  result?: unknown;
  error?: {
    code: number;
    message: string;
    data?: unknown;
  };
}

export interface McpToolDefinition {
  name: string;
  description: string;
  inputSchema: {
    type: "object";
    properties: Record<string, unknown>;
    required?: string[];
    additionalProperties?: boolean;
  };
  annotations?: { readOnlyHint: boolean; destructiveHint: boolean; idempotentHint: boolean; openWorldHint: boolean };
}

export const MCP_SERVER_INFO = {
  name: "Next V2 Hosted MCP Adapter",
  version: "2.0.0",
};

export const MCP_PROTOCOL_VERSION = "2025-06-18";
export const MCP_SUPPORTED_PROTOCOLS = ["2025-03-26", MCP_PROTOCOL_VERSION, "2025-11-25"];

export const MCP_TOOLS: McpToolDefinition[] = [
  {
    name: "list_tasks",
    description: "List tasks within granted project scope or inbox",
    inputSchema: {
      type: "object",
      properties: {
        projectId: {
          type: "string",
          description: "Optional project ID to filter by. Omit or null for inbox.",
        },
        status: {
          type: "string",
          enum: ["open", "completed", "all"],
          description: "Filter by status (default: open)",
        },
        limit: {
          type: "integer",
          minimum: 1,
          maximum: 100,
          description: "Maximum tasks to return (default: 50, max: 100)",
        },
        priority: {
          type: "string",
          enum: ["P1", "P2", "P3", "P4"],
          description: "Optional priority filter",
        },
        query: {
          type: "string",
          description: "Optional case-insensitive text search across task title and notes",
        },
      },
    },
  },
  {
    name: "get_task",
    description: "Get task details and linked external sources by ID",
    inputSchema: {
      type: "object",
      properties: {
        taskId: {
          type: "string",
          description: "The unique task entity ID",
        },
      },
      required: ["taskId"],
    },
  },
  {
    name: "create_task",
    description: "Create a new task within granted project or inbox with transactional receipt",
    inputSchema: {
      type: "object",
      properties: {
        mutationId: {
          type: "string",
          description: "Unique mutation ID for client idempotency",
        },
        taskId: {
          type: "string",
          description: "Unique entity ID for the new task",
        },
        title: {
          type: "string",
          description: "Task title (must contain non-whitespace characters)",
        },
        projectId: {
          type: "string",
          description: "Optional project ID (omit or null for inbox)",
        },
        scheduledDate: {
          anyOf: [{ type: "string" }, { type: "null" }],
          description: "Legacy deadline alias (YYYY-MM-DD or ISO timestamp). Prefer dueDate or dueAt; scheduled work sessions are separate.",
        },
        dueDate: {
          anyOf: [{ type: "string", format: "date" }, { type: "null" }],
          description: "Optional all-day deadline date (YYYY-MM-DD). Distinct from scheduled work sessions.",
        },
        dueAt: {
          anyOf: [{ type: "string" }, { type: "null" }],
          description: "Optional timed deadline (ISO 8601 with offset, or local YYYY-MM-DDTHH:MM[:SS] with timeZone).",
        },
        timeZone: {
          type: "string",
          description: "Optional IANA time zone (e.g. America/New_York) used when dueAt omits a UTC offset.",
        },
        priority: {
          anyOf: [{ type: "string", enum: ["P1", "P2", "P3", "P4"] }, { type: "null" }],
          description: "Optional task priority",
        },
        estimateSeconds: {
          anyOf: [{ type: "integer", minimum: 1 }, { type: "null" }],
          description: "Optional estimated effort in seconds (>= 1).",
        },
        remainingSeconds: {
          anyOf: [{ type: "integer", minimum: 0 }, { type: "null" }],
          description: "Optional remaining effort in seconds (>= 0; defaults to estimateSeconds).",
        },
        notes: {
          type: "string",
          description: "Optional markdown description/notes",
        },
        links: {
          type: "array",
          items: { type: "string" },
          description: "Optional web URLs",
        },
      },
      required: ["mutationId", "taskId", "title"],
    },
  },
  {
    name: "update_task",
    description: "Update an existing task within granted scope with optimistic revision check",
    inputSchema: {
      type: "object",
      properties: {
        mutationId: {
          type: "string",
          description: "Unique mutation ID for client idempotency",
        },
        taskId: {
          type: "string",
          description: "The task entity ID to update",
        },
        expectedRevision: {
          type: "integer",
          minimum: 1,
          description: "Expected current entity revision for concurrency safety",
        },
        title: {
          type: "string",
          description: "Updated task title",
        },
        status: {
          type: "string",
          enum: ["open", "completed"],
          description: "Updated task completion status",
        },
        projectId: {
          type: "string",
          description: "Destination project ID (or null for inbox)",
        },
        scheduledDate: {
          anyOf: [{ type: "string" }, { type: "null" }],
          description: "Legacy deadline alias (YYYY-MM-DD or ISO timestamp, or null to clear). Prefer dueDate or dueAt.",
        },
        dueDate: {
          anyOf: [{ type: "string", format: "date" }, { type: "null" }],
          description: "Updated all-day deadline date (YYYY-MM-DD, or null to clear). Distinct from scheduled work sessions.",
        },
        dueAt: {
          anyOf: [{ type: "string" }, { type: "null" }],
          description: "Updated timed deadline (ISO 8601 with offset, or local YYYY-MM-DDTHH:MM[:SS] with timeZone, or null to clear).",
        },
        timeZone: {
          type: "string",
          description: "Optional IANA time zone (e.g. America/New_York) used when dueAt omits a UTC offset.",
        },
        priority: {
          anyOf: [{ type: "string", enum: ["P1", "P2", "P3", "P4"] }, { type: "null" }],
          description: "Updated task priority (or null to clear)",
        },
        estimateSeconds: {
          anyOf: [{ type: "integer", minimum: 1 }, { type: "null" }],
          description: "Updated estimated effort in seconds (>= 1, or null to clear).",
        },
        remainingSeconds: {
          anyOf: [{ type: "integer", minimum: 0 }, { type: "null" }],
          description: "Updated remaining effort in seconds (>= 0, or null for unknown).",
        },
        notes: {
          type: "string",
          description: "Updated markdown description/notes",
        },
      },
      required: ["mutationId", "taskId", "expectedRevision"],
    },
  },
  {
    name: "delete_task",
    description: "Delete a task within granted scope. Connector calls create an EffectPlan/Proposal requiring owner confirmation.",
    inputSchema: {
      type: "object",
      properties: {
        mutationId: {
          type: "string",
          description: "Unique mutation ID for client idempotency",
        },
        taskId: {
          type: "string",
          description: "The task entity ID to delete",
        },
        expectedRevision: {
          type: "integer",
          minimum: 1,
          description: "Expected current entity revision",
        },
        reason: {
          type: "string",
          description: "Reason for deletion",
        },
      },
      required: ["mutationId", "taskId", "expectedRevision"],
    },
  },
  {
    name: "attach_source",
    description: "Attach or update an external source reference on a task",
    inputSchema: {
      type: "object",
      properties: {
        sourceRefId: {
          type: "string",
          description: "Unique entity ID for the source reference",
        },
        taskId: {
          type: "string",
          description: "Task entity ID to link",
        },
        provider: {
          type: "string",
          description: "External provider name (e.g. chatgpt, muse, gemini)",
        },
        containerId: {
          type: "string",
          description: "Provider container ID (e.g. conversation or thread ID)",
        },
        itemId: {
          type: "string",
          description: "Provider message or item ID",
        },
        url: {
          type: "string",
          description: "Web URL to the external item",
        },
      },
      required: ["sourceRefId", "taskId", "provider", "containerId", "itemId"],
    },
  },
  {
    name: "record_sync_result",
    description: "Log run execution summary, processed counts, and source health",
    inputSchema: {
      type: "object",
      properties: {
        runId: {
          type: "string",
          description: "Unique run entity ID",
        },
        occurrenceKey: {
          type: "string",
          description: "Unique run occurrence key",
        },
        status: {
          type: "string",
          enum: ["succeeded", "partial", "failed"],
          description: "Execution outcome",
        },
        receiptIds: { type: "array", items: { type: "string" }, description: "Committed effect receipts for this run" },
        effectPlanId: { type: "string", description: "Reviewed effect plan for this run" },
        errorCode: {
          type: "string",
          description: "Optional error code if run failed or partial",
        },
        sourceHealth: {
          type: "string",
          enum: ["healthy", "degraded", "unavailable"],
          description: "Provider source health status",
        },
      },
      required: ["runId", "occurrenceKey", "status"],
    },
  },
];

// Tool hints describe effects; the live grant and mutation engine remain authoritative.
for (const tool of MCP_TOOLS) {
  const read = ["list_tasks", "get_task"].includes(tool.name);
  tool.annotations = { readOnlyHint: read, destructiveHint: tool.name === "delete_task" || tool.name === "update_task",
    idempotentHint: read || ["create_task", "update_task", "delete_task", "record_sync_result"].includes(tool.name),
    openWorldHint: false };
  tool.inputSchema.additionalProperties = false;
}

const PROJECT_WRITE_TOOLS: McpToolDefinition[] = [
  {
    name: "create_project",
    description:
      "Create a new Next project when project creation is enabled. Generate a stable projectId and reuse mutationId on retries. Duplicate names create separate projects rather than merging.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["mutationId", "projectId", "name"],
      properties: {
        mutationId: {
          type: "string",
          description: "Unique mutation ID for client idempotency",
        },
        projectId: {
          type: "string",
          description: "Stable unique entity ID for the new project",
        },
        name: {
          type: "string",
          minLength: 1,
          pattern: "\\S",
          description: "Project name",
        },
        color: {
          anyOf: [
            { type: "string", enum: [...PROJECT_PALETTES] },
            { type: "null" },
          ],
          description: "Optional project palette color (matcha, terracotta, slate, warmSand, dustyRose, indigoIris, none)",
        },
        startDate: {
          anyOf: [{ type: "string", format: "date" }, { type: "null" }],
          description: "Optional project start date (YYYY-MM-DD)",
        },
        targetDate: {
          anyOf: [{ type: "string", format: "date" }, { type: "null" }],
          description: "Optional project target deadline (YYYY-MM-DD)",
        },
        notes: {
          type: "string",
          description: "Optional markdown project notes",
        },
      },
    },
    annotations: {
      readOnlyHint: false,
      destructiveHint: false,
      idempotentHint: true,
      openWorldHint: false,
    },
  },
  {
    name: "update_project",
    description:
      "Update an assistant-managed Next project (name, color, startDate, targetDate, notes) with optimistic revision check. Does not alter task deadlines.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["mutationId", "projectId", "expectedRevision"],
      properties: {
        mutationId: {
          type: "string",
          description: "Unique mutation ID for client idempotency",
        },
        projectId: {
          type: "string",
          description: "The project entity ID to update",
        },
        expectedRevision: {
          type: "integer",
          minimum: 1,
          description: "Expected current project revision",
        },
        name: {
          type: "string",
          minLength: 1,
          pattern: "\\S",
          description: "Updated project name",
        },
        color: {
          anyOf: [
            { type: "string", enum: [...PROJECT_PALETTES] },
            { type: "null" },
          ],
          description: "Updated project palette color",
        },
        startDate: {
          anyOf: [{ type: "string", format: "date" }, { type: "null" }],
          description: "Updated project start date (YYYY-MM-DD, or null to clear)",
        },
        targetDate: {
          anyOf: [{ type: "string", format: "date" }, { type: "null" }],
          description: "Updated project target deadline (YYYY-MM-DD, or null to clear)",
        },
        notes: {
          type: "string",
          description: "Updated markdown project notes",
        },
      },
    },
    annotations: {
      readOnlyHint: false,
      destructiveHint: false,
      idempotentHint: true,
      openWorldHint: false,
    },
  },
];

const inboxId = { type: "string", pattern: "^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$" };
const inboxWriteFields = {
  mutationId: { ...inboxId, description: "New ID for each deliberate write. Reuse it and all arguments when retrying." },
  taskId: { ...inboxId, description: "Task ID. For a new task, generate an ID and keep it unchanged for retries." },
  title: { type: "string", minLength: 1, pattern: "\\S", description: "The Inbox task title." },
};

function inboxTool(
  name: string, description: string, properties: Record<string, unknown>, required: string[] = [], write = false,
): McpToolDefinition {
  return { name, description, inputSchema: { type: "object", properties, required, additionalProperties: false },
    annotations: { readOnlyHint: !write, destructiveHint: write, idempotentHint: true, openWorldHint: false } };
}

const GEMINI_INBOX_TOOLS = [
  inboxTool("list_tasks", "List tasks in your Next Inbox with their current revisions.", {
    status: { type: "string", enum: ["open", "completed", "all"], description: "Defaults to open." },
    limit: { type: "integer", minimum: 1, maximum: 50, description: "Defaults to 50." },
  }),
  inboxTool("get_task", "Get an Inbox task's title, status, and revision by task ID.", { taskId: inboxId }, ["taskId"]),
  inboxTool("create_task", "Create one task in your Next Inbox. A successful write returns a receipt.",
    inboxWriteFields, ["mutationId", "taskId", "title"], true),
  inboxTool("update_task", "Rename one Inbox task. A protected title may require owner approval in Next.",
    { ...inboxWriteFields, expectedRevision: { type: "integer", minimum: 1, description: "Revision returned by list or get." } },
    ["mutationId", "taskId", "expectedRevision", "title"], true),
];

/**
 * Inspect incoming JSON-RPC request to dynamically resolve the required AccessRequest
 * for authenticator.protect
 */
export async function resolveMcpAccessRequest(request: Request): Promise<AccessRequest> {
  let body: Record<string, unknown> | null = null;
  try {
    body = await request.clone().json();
  } catch {
    return { action: "list" };
  }

  if (!body || typeof body !== "object") {
    return { action: "list" };
  }

  const method = body.method;
  if (method === "initialize" || method === "tools/list") {
    return { action: "list" };
  }

  if (method === "tools/call") {
    const params = body.params as Record<string, unknown> | undefined;
    const toolName = typeof params?.name === "string" ? params.name : "";
    const args = (params?.arguments ?? {}) as Record<string, unknown>;

    if (toolName === "list_tasks") {
      const projId = typeof args.projectId === "string" && args.projectId.trim()
        ? args.projectId.trim()
        : undefined;
      return projId !== undefined
        ? { action: "list", listProjectId: projId }
        : { action: "list" };
    }

    if (toolName === "get_task") {
      const taskId = typeof args.taskId === "string" && args.taskId.trim()
        ? args.taskId.trim()
        : "nonexistent";
      return { action: "read", resourceIds: [taskId] };
    }

    if (toolName === "create_task") {
      const projId = typeof args.projectId === "string" && args.projectId.trim()
        ? args.projectId.trim()
        : null;
      return { action: "routine_write", mutation: true, newTaskProjectId: projId };
    }

    if (toolName === "update_task") {
      const taskId = typeof args.taskId === "string" && args.taskId.trim()
        ? args.taskId.trim()
        : "nonexistent";
      const destProjId = typeof args.projectId === "string" && args.projectId.trim()
        ? args.projectId.trim()
        : undefined;
      if (destProjId !== undefined) {
        return {
          action: "routine_write",
          mutation: true,
          resourceIds: [taskId],
          destinationProjectId: destProjId,
        };
      }
      return {
        action: "routine_write",
        mutation: true,
        resourceIds: [taskId],
      };
    }

    if (toolName === "delete_task") {
      const taskId = typeof args.taskId === "string" && args.taskId.trim()
        ? args.taskId.trim()
        : "nonexistent";
      return {
        action: "routine_write",
        mutation: true,
        resourceIds: [taskId],
      };
    }

    if (toolName === "attach_source") {
      const taskId = typeof args.taskId === "string" && args.taskId.trim()
        ? args.taskId.trim()
        : "nonexistent";
      return {
        action: "routine_write",
        mutation: true,
        resourceIds: [taskId],
      };
    }

    if (toolName === "record_sync_result") {
      return { action: "list", mutation: true };
    }

    if (toolName === "create_project") {
      return { action: "routine_write", mutation: true, newProject: true };
    }

    if (toolName === "update_project") {
      const projectId = typeof args.projectId === "string" && args.projectId.trim()
        ? args.projectId.trim()
        : "nonexistent";
      return {
        action: "routine_write",
        mutation: true,
        resourceIds: [projectId],
      };
    }
  }

  return { action: "list" };
}

/**
 * Handle incoming MCP JSON-RPC call
 */
export async function handleMcpJsonRpc(
  rpc: JsonRpcRequest,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<JsonRpcResponse> {
  const id = rpc.id ?? null;
  const inboxPreview = ["gemini", "muse"].includes(access.connectionProvider ?? "");

  if (rpc.jsonrpc !== "2.0") {
    return {
      jsonrpc: "2.0",
      id,
      error: { code: -32600, message: "Invalid Request: jsonrpc must be '2.0'" },
    };
  }

  if (typeof rpc.method !== "string") {
    return {
      jsonrpc: "2.0",
      id,
      error: { code: -32600, message: "Invalid Request: method must be string" },
    };
  }

  // 1. initialize
  if (rpc.method === "initialize") {
    return {
      jsonrpc: "2.0",
      id,
      result: {
        protocolVersion: MCP_SUPPORTED_PROTOCOLS.includes(String(rpc.params?.protocolVersion))
          ? rpc.params!.protocolVersion : MCP_PROTOCOL_VERSION,
        capabilities: {
          tools: {},
        },
        serverInfo: MCP_SERVER_INFO,
      },
    };
  }

  // 2. tools/list
  if (rpc.method === "tools/list") {
    return {
      jsonrpc: "2.0",
      id,
      result: {
        tools: inboxPreview
          ? GEMINI_INBOX_TOOLS
          : access.connectionProvider === "chatgpt"
          ? [...MCP_TOOLS, ...planningTools, ...PROJECT_WRITE_TOOLS]
          : MCP_TOOLS,
      },
    };
  }

  // 3. tools/call
  if (rpc.method === "tools/call") {
    const params = rpc.params;
    if (!params || typeof params !== "object") {
      return {
        jsonrpc: "2.0",
        id,
        error: { code: -32602, message: "Invalid params: params object is required" },
      };
    }

    const toolName = params.name;
    if (typeof toolName !== "string" || !toolName) {
      return {
        jsonrpc: "2.0",
        id,
        error: { code: -32602, message: "Invalid params: tool name is required" },
      };
    }

    const args = (params.arguments === undefined ? {} : params.arguments) as Record<string, unknown>;
    const planning = planningTools.find(tool => tool.name === toolName);
    if (planning && access.connectionProvider === "chatgpt" && access.connectionId) {
      if (!conforms(args as Json, planning.inputSchema)) {
        return { jsonrpc: "2.0", id, error: { code: -32602, message: "Invalid planning arguments" } };
      }
      return { jsonrpc: "2.0", id, result: await planningRead(toolName, args, access, tx) };
    }
    if (inboxPreview) {
      const tool = GEMINI_INBOX_TOOLS.find((candidate) => candidate.name === toolName);
      if (!tool) return { jsonrpc: "2.0", id, error: { code: -32601, message: "Tool is unavailable for this connection" } };
      if (!conforms(args as Json, tool.inputSchema)) {
        return { jsonrpc: "2.0", id, error: { code: -32602, message: "Invalid arguments for this Inbox tool" } };
      }
    }
    // Preserve the legacy explicit-null behavior for other clients.
    const toolArgs = args ?? {};
    let toolResult: ToolResult;

    switch (toolName) {
      case "list_tasks":
        toolResult = await executeListTasks(toolArgs, access, tx, inboxPreview);
        break;
      case "get_task":
        toolResult = await executeGetTask(toolArgs, access, tx, inboxPreview);
        break;
      case "create_task":
        toolResult = await executeCreateTask(toolArgs, access, tx, inboxPreview);
        break;
      case "update_task":
        toolResult = await executeUpdateTask(toolArgs, access, tx, inboxPreview);
        break;
      case "delete_task":
        toolResult = await executeDeleteTask(toolArgs, access, tx);
        break;
      case "attach_source":
        toolResult = await executeAttachSource(toolArgs, access, tx);
        break;
      case "record_sync_result":
        toolResult = await executeRecordSyncResult(toolArgs, access, tx);
        break;
      case "create_project":
        if (access.actorKind === "connector" && access.connectionProvider !== "chatgpt") {
          return { jsonrpc: "2.0", id, error: { code: -32601, message: "Tool is unavailable for this connection" } };
        }
        toolResult = await executeCreateProject(toolArgs, access, tx);
        break;
      case "update_project":
        if (access.actorKind === "connector" && access.connectionProvider !== "chatgpt") {
          return { jsonrpc: "2.0", id, error: { code: -32601, message: "Tool is unavailable for this connection" } };
        }
        toolResult = await executeUpdateProject(toolArgs, access, tx);
        break;
      default:
        return {
          jsonrpc: "2.0",
          id,
          error: { code: -32601, message: `Method not found: unknown tool '${toolName}'` },
        };
    }

    return {
      jsonrpc: "2.0",
      id,
      result: toolResult,
    };
  }

  // Unknown method
  return {
    jsonrpc: "2.0",
    id,
    error: { code: -32601, message: `Method not found: '${rpc.method}'` },
  };
}

/**
 * HTTP handler for MCP POST requests
 */
export async function handleMcpRequest(
  request: Request,
  access: AuthorizedAccess,
  tx: PostgresAuthTransaction,
): Promise<Response> {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return Response.json(
      {
        jsonrpc: "2.0",
        id: null,
        error: { code: -32700, message: "Parse error: invalid JSON" },
      },
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }

  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return Response.json(
      {
        jsonrpc: "2.0",
        id: null,
        error: { code: -32600, message: "Invalid Request: expected JSON object" },
      },
      { status: 400, headers: { "Content-Type": "application/json" } },
    );
  }

  const rpc = body as JsonRpcRequest;
  const version = request.headers.get("MCP-Protocol-Version");
  if (version !== null && !MCP_SUPPORTED_PROTOCOLS.includes(version)) {
    return Response.json({ jsonrpc: "2.0", id: rpc.id ?? null,
      error: { code: -32600, message: "Unsupported MCP protocol version" } }, { status: 400 });
  }
  if (rpc.jsonrpc !== "2.0" || typeof rpc.method !== "string" ||
    (rpc.id !== undefined && typeof rpc.id !== "string" && typeof rpc.id !== "number" && rpc.id !== null) ||
    (rpc.params !== undefined && (!rpc.params || typeof rpc.params !== "object" || Array.isArray(rpc.params)))) {
    return Response.json({ jsonrpc: "2.0", id: null, error: { code: -32600, message: "Invalid Request" } }, { status: 400 });
  }
  if (rpc.id === undefined) {
    // Unknown or write notifications cannot perform effects. No JSON-RPC response to a notification.
    if (rpc.method !== "notifications/initialized" && rpc.method !== "notifications/cancelled") {
      return new Response(null, { status: 400 });
    }
    return new Response(null, { status: 202 });
  }
  const response = await handleMcpJsonRpc(rpc, access, tx);
  return Response.json(response, {
    status: 200,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });
}
