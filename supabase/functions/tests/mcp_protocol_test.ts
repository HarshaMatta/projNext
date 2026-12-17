import type { AuthorizedAccess } from "../_shared/auth.ts";
import { handleMcpRequest } from "../_shared/mcp.ts";
import { PostgresAuthTransaction, type TransactionQuery } from "../_shared/postgres_auth.ts";

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${JSON.stringify(actual)} != ${JSON.stringify(expected)}`);
  }
}

const versions = ["2025-03-26", "2025-06-18", "2025-11-25"];
const access: AuthorizedAccess = {
  subjectUserId: "11111111-1111-4111-8111-111111111111",
  workspaceId: "synthetic-workspace",
  actorId: "synthetic-connector",
  actorKind: "connector",
  connectionId: "synthetic-connection",
  connectionProvider: "gemini",
  grantVersion: 1,
  capabilities: ["read", "routine_write"],
  projectScope: { allOwned: false, projectIds: [], includeInbox: true },
  resourceIds: [],
};
const noDatabase = new PostgresAuthTransaction((() => {
  throw new Error("Protocol negotiation and notifications must not access the database");
}) as unknown as TransactionQuery);

function post(body: unknown, version?: string, provider = "gemini") {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (version !== undefined) headers.set("MCP-Protocol-Version", version);
  const request = new Request("https://synthetic.example.invalid/v2/mcp", {
    method: "POST", headers, body: JSON.stringify(body),
  });
  return handleMcpRequest(request, { ...access, connectionProvider: provider }, noDatabase);
}

Deno.test("MCP negotiates supported Gemini and legacy protocol versions", async () => {
  for (const version of versions) {
    const response = await post({ jsonrpc: "2.0", id: 1, method: "initialize", params: {
      protocolVersion: version, capabilities: {}, clientInfo: { name: "Synthetic", version: "1" },
    } }, version);
    equal(response.status, 200);
    const json = await response.json();
    equal(json.id, 1);
    equal(json.result.protocolVersion, version);
    equal(json.result.capabilities, { tools: {} });
  }
});

Deno.test("MCP version support preserves Gemini and ChatGPT tool discovery", async () => {
  for (const version of versions) {
    const gemini = await post({ jsonrpc: "2.0", id: "tools", method: "tools/list" }, version);
    equal(gemini.status, 200);
    const preview = (await gemini.json()).result.tools;
    equal(preview.map((tool: { name: string }) => tool.name), ["list_tasks", "get_task", "create_task", "update_task"]);
    const chatgpt = await post({ jsonrpc: "2.0", id: "tools", method: "tools/list" }, version, "chatgpt");
    equal(chatgpt.status, 200);
    equal((await chatgpt.json()).result.tools.length, 11);
  }
});

Deno.test("MCP retains the existing headerless and unsupported-body fallback", async () => {
  for (const params of [undefined, { protocolVersion: "2024-11-05" }]) {
    const response = await post({ jsonrpc: "2.0", id: 1, method: "initialize", params });
    equal(response.status, 200);
    equal((await response.json()).result.protocolVersion, "2025-06-18");
  }
  const unsupported = await post({ jsonrpc: "2.0", id: 1, method: "initialize", params: {
    protocolVersion: "2025-11-25",
  } }, "2099-01-01");
  equal(unsupported.status, 400);
  equal((await unsupported.json()).error.message, "Unsupported MCP protocol version");
});

Deno.test("MCP supported-version notifications preserve no-response and no-write boundaries", async () => {
  for (const version of versions) {
    for (const method of ["notifications/initialized", "notifications/cancelled"]) {
      const response = await post({ jsonrpc: "2.0", method }, version);
      equal(response.status, 202);
      equal(await response.text(), "");
    }
    const write = await post({ jsonrpc: "2.0", method: "tools/call", params: {
      name: "create_task", arguments: { taskId: "synthetic-task", mutationId: "synthetic-mutation", title: "Synthetic" },
    } }, version);
    equal(write.status, 400);
    equal(await write.text(), "");
    const malformed = await post([], version);
    equal(malformed.status, 400);
    equal((await malformed.json()).error.code, -32600);
  }
});
