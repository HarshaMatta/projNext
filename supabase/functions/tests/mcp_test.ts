import { sha256Hex } from "../_shared/mcp_tools.ts";
import { payloadHash } from "../_shared/mutation_json.ts";
import postgres from "postgres";
import {
  createLocalJWKSet,
  exportJWK,
  generateKeyPair,
  SignJWT,
} from "jose";
import {
  createAuthenticator,
} from "../_shared/auth.ts";
import {
  PostgresAuthStore,
} from "../_shared/postgres_auth.ts";
import {
  MemoryConsentStore,
} from "../_shared/consent.ts";
import {
  createGatewayRouter,
} from "../_shared/endpoints.ts";

const A = "11111111-1111-4111-8111-111111111111";
const OWNER = "10000000-0000-4000-8000-000000000001";
const CONNECTOR = "20000000-0000-4000-8000-000000000001";
const CLIENT = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const ISSUER = "https://synthetic.example.invalid/auth/v1";

function assert(value: unknown, message = "Assertion failed"): asserts value {
  if (!value) throw new Error(message);
}

function equal(a: unknown, b: unknown) {
  assert(
    JSON.stringify(a) === JSON.stringify(b),
    `${JSON.stringify(a)} != ${JSON.stringify(b)}`,
  );
}

Deno.test("Hosted MCP adapter and AI connector routes over PostgreSQL", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/check_next_v2_auth.py for the isolated synthetic database",
  );

  const admin = postgres(url, {
    max: 4,
    onnotice: () => {},
    connection: { application_name: "mcp-test-admin" },
  });

  const pools: ReturnType<typeof postgres>[] = [];
  function gateway(name: string, timeout = 5000) {
    const pool = postgres(url!, {
      username: "next_auth_test_login",
      max: 1,
      onnotice: () => {},
      connection: { application_name: name },
    });
    pools.push(pool);
    const store = new PostgresAuthStore(pool, timeout);
    const auth = createAuthenticator({
      issuer: ISSUER,
      audiences: ["authenticated"],
      keyResolver: resolver,
    }, store);
    return { pool, store, auth };
  }

  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({
    keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }],
  });

  const app = gateway("mcp-test-main");
  const seed = await Deno.readTextFile(
    new URL("./fixtures/postgres_auth_seed.sql", import.meta.url),
  );

  const consentStore = new MemoryConsentStore();
  const router = createGatewayRouter(app.auth, consentStore);

  async function token(overrides: Record<string, unknown> = {}) {
    const now = Math.floor(Date.now() / 1000);
    return await new SignJWT({
      role: "authenticated",
      session_id: OWNER,
      iss: ISSUER,
      aud: "authenticated",
      sub: A,
      iat: now - 1,
      exp: now + 600,
      ...overrides,
    })
      .setProtectedHeader({ alg: "ES256", kid: "local" })
      .sign(pair.privateKey);
  }

  async function connectorToken(overrides: Record<string, unknown> = {}) {
    return await token({
      sub: A,
      session_id: CONNECTOR,
      client_id: CLIENT,
      ...overrides,
    });
  }

  async function resetDb() {
    await admin.unsafe(seed);
  }

  try {
    await t.step(
      "Closed devices: authenticated planning, isolation, DST, exact replay and two reconnecting clients",
      async () => {
        await resetDb();
        await admin.unsafe(`
            UPDATE next_private.connections SET provider='chatgpt',include_inbox=true;
            DELETE FROM next_private.connection_projects;
            UPDATE next_private.projects SET title='Research';
            UPDATE next_private.tasks SET title='Application',due_kind='instant',due_at='2026-12-18 15:00Z' WHERE id='task-a';
            UPDATE next_private.work_sessions SET start_at='2026-12-18 04:30Z',end_at='2026-12-18 05:30Z';
            INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES
              ('workspace-a','secret-project','project'),('workspace-a','secret-task','task'),('workspace-a','secret-session','work_session');
            INSERT INTO next_private.projects(workspace_id,id,title) VALUES ('workspace-a','secret-project','Secret');
            INSERT INTO next_private.tasks(workspace_id,id,project_id,sort_key,title) VALUES ('workspace-a','secret-task','secret-project','c','Secret');
            INSERT INTO next_private.work_sessions(workspace_id,id,task_id,timing_kind,start_at,end_at,time_zone_id)
              VALUES ('workspace-a','secret-session','secret-task','resolved','2026-12-18 19:00Z','2026-12-18 20:00Z','UTC');
          `);
        const owner = await token(), chat = await connectorToken();
        const other = await token({
          sub: "22222222-2222-4222-8222-222222222222",
          session_id: "10000000-0000-4000-8000-000000000002",
        });
        const path = "/planning-access?connection=connection-a";
        function request(t: string, path: string, body?: unknown, app = router) {
          return app(
            new Request("https://local.example.invalid/v2" + path, {
              method: body ? "POST" : "GET",
              headers: { authorization: "Bearer " + t, "content-type": "application/json" },
              body: JSON.stringify(body),
            }),
          );
        }
        async function call(name: string, args: unknown = {}, app = router) {
          const res = await request(chat, "/mcp", {
            jsonrpc: "2.0",
            id: 1,
            method: "tools/call",
            params: { name, arguments: args },
          }, app);
          const rpc = await res.json();
          assert(rpc.result, JSON.stringify(rpc));
          const raw = rpc.result.content[0].text;
          assert(!/secret|project-b/i.test(raw));
          return JSON.parse(raw);
        }
        const day = { date: "2026-12-18", timeZone: "America/New_York" };
        equal((await call("list_projects")).projects, []);
        equal((await call("get_schedule", day)).error, "consent_required");
        equal((await request(chat, path)).status, 403);
        equal((await request(other, path)).status, 404);
        const config = await (await request(owner, path)).json();
        equal(config.projects.length, 3);
        const settings = {
          ...config.settings,
          details: true,
          projects: ["project-a", "project-other"],
          timeZone: day.timeZone,
          hours: [["09:00", "12:00"], ["13:00", "17:00"]],
        };
        const save = (version: number) =>
          request(owner, path, { version, grantVersion: config.grantVersion, settings });
        equal((await save(0)).status, 200);
        equal((await save(0)).status, 409);
        const first = await call("list_projects", { limit: 1 });
        const second = await call("list_projects", { cursor: first.nextCursor });
        equal(first.snapshotId, second.snapshotId);
        equal((await call("list_projects", { cursor: first.nextCursor + "!" })).error, "restart_snapshot");
        equal((await call("list_projects", { status: "closed" })).projects, []);
        equal(
          (await request(owner, path, {
            version: 1,
            grantVersion: config.grantVersion,
            settings: { ...settings, projects: ["project-b"] },
          })).status,
          400,
        );
        equal(first.projects[0].name, second.projects[0].name);
        assert(first.projects[0].id !== second.projects[0].id);
        const limited = await call("get_schedule", day);
        equal(limited.items.map((i: Record<string, string>) => i.kind), ["deadline", "session"]);
        equal(limited.coverage.availability, "not shared");
        settings.availability = true;
        equal((await save(1)).status, 200);
        const missing = await call("get_schedule", day);
        equal(missing.coverage.calendar, "unavailable");
        assert(!missing.items.some((i: Record<string, string>) => i.kind === "free"));
        settings.calendar = "snapshot";
        settings.snapshot = {
          asOf: new Date().toISOString(),
          from: "2026-12-18T05:00:00Z",
          to: "2026-12-19T05:00:00Z",
          busy: [["2026-12-18T15:00:00Z", "2026-12-18T15:30:00Z"]],
        };
        equal((await save(2)).status, 200);
        const full = await call("get_schedule", day);
        equal(full.items[0].title, "Application");
        equal(new Date(full.items[0].at).toISOString(), "2026-12-18T15:00:00.000Z");
        equal(full.items[1].id, "session-a");
        assert(!JSON.stringify(full).includes("project-b"));
        equal(full.coverage.calendar, "current");
        const intervals = (kind: string) =>
          full.items.filter((i: Record<string, string>) => i.kind === kind).map((
            i: Record<string, string>,
          ) => [i.start.slice(11, 16), i.end.slice(11, 16)]);
        equal(intervals("free"), [["14:00", "15:00"], ["15:30", "17:00"], ["18:00", "19:00"], [
          "20:00",
          "22:00",
        ]]);
        equal(intervals("busy"), [["15:00", "15:30"], ["19:00", "20:00"]]);
        const page = await call("get_schedule", { ...day, limit: 1 });
        const rest = await call("get_schedule", { ...day, cursor: page.nextCursor });
        equal(rest.snapshotId, page.snapshotId);
        equal([...page.items, ...rest.items], full.items);
        await admin`UPDATE next_private.tasks SET title='Revised' WHERE id='task-a'`;
        equal((await call("get_schedule", { ...day, cursor: page.nextCursor })).error, "restart_snapshot");
        await admin`UPDATE next_private.tasks SET title='Application' WHERE id='task-a'`;
        settings.snapshot.asOf = new Date(Date.now() - 3600000).toISOString();
        equal((await save(3)).status, 200);
        const stale = await call("get_schedule", day);
        equal(stale.coverage.calendar, "stale");
        assert(!stale.items.some((i: Record<string, string>) => i.kind === "free"));
        settings.calendar = "off";
        delete settings.snapshot;
        settings.overrides = { "2026-11-01": [["01:15", "01:45"]], "2026-03-08": [["02:00", "02:30"]] };
        settings.details = false;
        equal((await save(4)).status, 200);
        equal((await call("get_schedule", { ...day, cursor: page.nextCursor })).error, "restart_snapshot");
        for (const [date, hours] of [["2026-03-08", 23], ["2026-11-01", 25]]) {
          const result = await call("get_schedule", { date });
          equal(result.coverage.calendar, "Next only");
          equal(
            result.items.filter((i: Record<string, string>) => i.kind === "free").length,
            hours === 25 ? 2 : 0,
          );
          equal((Date.parse(result.end) - Date.parse(result.start)) / 3600000, hours);
        }
        const anonymous = await call("get_schedule", day);
        assert(!JSON.stringify(anonymous).includes("Application"));
        equal(anonymous.coverage.next, "availability only");
        equal(
          (await request(chat, "/mcp", {
            jsonrpc: "2.0",
            id: 1,
            method: "tools/call",
            params: { name: "get_task", arguments: { taskId: "task-a" } },
          })).status,
          403,
        );
        const create = { taskId: "offline-task", mutationId: "offline-create", title: "Offline capture" };
        const original = await call("create_task", create);
        equal(original.status, "created");
        const restarted = createGatewayRouter(gateway("after-restart").auth);
        const replay = await call("create_task", create, restarted);
        equal(replay, original); // Inbox retries return the original receipt.
        assert(typeof original.receiptId === "string" && original.receiptId === replay.receiptId);
        equal((await call("get_task", { taskId: create.taskId }, restarted)).title, create.title);
        equal((await call("get_schedule", day, restarted)).coverage.calendar, "Next only");
        const update = {
          taskId: create.taskId,
          mutationId: "offline-update",
          expectedRevision: 1,
          title: "Offline revision",
        };
        const changed = await call("update_task", update, restarted);
        equal(changed.status, "updated");
        equal(await call("update_task", update), changed);
        const deletion = {
          taskId: create.taskId,
          mutationId: "offline-delete",
          expectedRevision: 2,
          reason: "Synthetic review",
        };
        const proposed = await call("delete_task", deletion, restarted);
        equal(proposed.status, "proposed_for_review");
        equal((await call("delete_task", deletion)).proposalId, proposed.proposalId);
        const clients = ["phone", "mac"].map((label) => createGatewayRouter(gateway(label).auth));
        const snapshots = await Promise.all(
          clients.map(async (client) =>
            (await request(
              owner,
              "/snapshot?workspaceId=workspace-a&entityTypes=task,project,work_session",
              undefined,
              client,
            )).json()
          ),
        );
        equal(snapshots[0].records, snapshots[1].records);
        equal(snapshots[0].records.filter((r: Record<string, string>) => r.id === create.taskId).length, 1);
        equal(
          snapshots[0].records.find((r: Record<string, string>) => r.id === create.taskId).title,
          update.title,
        );
        const reviewPath =
          "/proposals?workspaceId=workspace-a&connectionId=connection-a&view=owner_task_review&status=pending";
        equal((await request(chat, reviewPath)).status, 403);
        const review = (await (await request(owner, reviewPath)).json()).items[0];
        equal(review.currentTask.title, update.title);
        equal(review.reviewedEffects.length, 1);
        equal(review.reviewedEffects[0].action, "delete_task");
        equal(review.reviewedEffects[0].expectedRevision, review.currentTask.revision);
        const decision = {
          planId: review.planId,
          mutationId: "offline-decision",
          expectedRevision: review.revision,
          payloadSha256: review.payloadSha256,
          decision: "accept",
        };
        const decisionPath = "/proposals/" + review.id + "/decision";
        equal((await request(chat, decisionPath, decision)).status, 403);
        const approved = await (await request(owner, decisionPath, decision)).json();
        equal(approved.effects[0].afterRevision, 3);
        equal(
          (await (await request(owner, decisionPath, decision, restarted)).json()).receipt.receiptId,
          approved.receipt.receiptId,
        );
        for (const [index, client] of clients.entries()) {
          const feed =
            await (await request(
              owner,
              "/changes?workspaceId=workspace-a&entityTypes=task,project,work_session&cursor=" +
                encodeURIComponent(snapshots[index].resumeCursor),
              undefined,
              client,
            )).json();
          equal(feed.changes.map((c: Record<string, string>) => c.entityId), [create.taskId]);
          equal(feed.changes[0].kind, "tombstone");
        }
        settings.projects = [];
        settings.availability = false;
        equal((await save(5)).status, 200);
        equal((await call("list_projects")).projects, []);
        equal((await call("get_schedule", day)).error, "consent_required");
        await admin`UPDATE next_private.connections SET status='revoked',revoked_at=now() WHERE id='connection-a'`;
        equal(
          (await request(chat, "/mcp", {
            jsonrpc: "2.0",
            id: 1,
            method: "tools/call",
            params: { name: "get_schedule", arguments: day },
          })).status,
          403,
        );
      },
    );

    // 1. CORS preflight OPTIONS /v2/mcp
    await t.step("CORS preflight OPTIONS /v2/mcp returns 204", async () => {
      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "OPTIONS",
      });
      const res = await router(req);
      equal(res.status, 204);
      equal(res.headers.get("access-control-allow-origin"), null);
      assert(res.headers.get("access-control-allow-methods")?.includes("POST"));
    });

    await t.step("MCP GET authenticates and rejects unsupported SSE", async () => {
      await resetDb();
      const unauthorized = await router(new Request("https://local.example.invalid/v2/mcp"));
      equal(unauthorized.status, 401);
      const response = await router(new Request("https://local.example.invalid/v2/mcp", {
        headers: { authorization: "Bearer " + await connectorToken(), accept: "text/event-stream" },
      }));
      equal(response.status, 405);
      equal(await response.text(), "");
    });

    // 3. MCP JSON-RPC initialize
    await t.step("MCP initialize returns protocol version and capabilities", async () => {
      await resetDb();
      const tkn = await connectorToken();
      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method: "initialize",
          params: {
            protocolVersion: "2024-11-05",
            clientInfo: { name: "test-client", version: "1.0.0" },
          },
        }),
      });

      const res = await router(req);
      equal(res.status, 200);
      const json = await res.json();
      equal(json.jsonrpc, "2.0");
      equal(json.id, 1);
      equal(json.result.protocolVersion, "2025-06-18");
      equal(json.result.serverInfo.name, "Next V2 Hosted MCP Adapter");
      assert(json.result.capabilities.tools !== undefined);
    });

    // 4. MCP tools/list
    await t.step("MCP tools/list returns all 7 tool descriptors with schemas", async () => {
      await resetDb();
      const tkn = await connectorToken();
      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 2,
          method: "tools/list",
        }),
      });

      const res = await router(req);
      equal(res.status, 200);
      const json = await res.json();
      equal(json.jsonrpc, "2.0");
      equal(json.id, 2);
      const tools = json.result.tools;
      equal(tools.length, 7);
      const toolNames = tools.map((t: { name: string }) => t.name).sort();
      equal(toolNames, [
        "attach_source",
        "create_task",
        "delete_task",
        "get_task",
        "list_tasks",
        "record_sync_result",
        "update_task",
      ]);
    });

    await t.step("legacy project receipts replay metadata without reapplying or emitting malformed changes", async () => {
      await resetDb();
      const args = { mutationId: "legacy-mcp", taskId: "task-a", projectId: "project-a", title: "Synthetic A" };
      const hash = await sha256Hex(JSON.stringify(args));
      const owner = await token(), connector = await connectorToken();
      const snapshot = await (await router(new Request("https://local.example.invalid/v2/snapshot?workspaceId=workspace-a",
        { headers: { authorization: "Bearer " + owner } }))).json();
      await admin`INSERT INTO next_private.mutation_receipts
        (workspace_id,principal_id,mutation_id,receipt_id,actor_id,action,entity_id,entity_type,before_revision,after_revision,change_id,sequence,payload_sha256)
        VALUES ('workspace-a','connector:connection-a','legacy-mcp','old-receipt','connector:connection-a','create_task','task-a','task',0,1,'old-event',1,${hash})`;
      await admin`INSERT INTO next_private.change_events(workspace_id,change_id,sequence,entity_id,revision,kind,record,committed_at,expires_at)
        VALUES ('workspace-a','old-event',1,'task-a',1,'upsert','{"id":"task-a","projectId":"project-a","notes":""}',now(),now()+interval '2160 hours')`;
      await admin`UPDATE next_private.workspaces SET last_sequence=1 WHERE id='workspace-a'`;
      const retry = () => router(new Request("https://local.example.invalid/v2/mcp", {
        method: "POST", headers: { authorization: "Bearer " + connector, "content-type": "application/json" },
        body: JSON.stringify({ jsonrpc: "2.0", id: 12, method: "tools/call", params: { name: "create_task", arguments: args } }),
      }));
      const replay = JSON.parse((await (await retry()).json()).result.content[0].text);
      equal(replay.status, "idempotent_replayed");
      equal(replay.receiptId, "old-receipt");
      const feed = await router(new Request("https://local.example.invalid/v2/changes?workspaceId=workspace-a&cursor=" +
        encodeURIComponent(snapshot.resumeCursor), { headers: { authorization: "Bearer " + owner } }));
      equal(feed.status, 410);
      equal((await feed.json()).snapshotRequired, true);
      // An absent task body cannot establish that a retained receipt is in scope.
      await admin.begin(async (sql) => {
        await sql.unsafe(`UPDATE next_private.entities SET revision=revision+1, updated_at=clock_timestamp(),
          deleted_at=now()-interval '31 days', purge_after=now()-interval '1 day', purged_at=now()
          WHERE workspace_id='workspace-a' AND id='task-a'`);
        await sql.unsafe("DELETE FROM next_private.tasks WHERE workspace_id='workspace-a' AND id='task-a'");
      });
      const refused = (await (await retry()).json()).result;
      equal(refused.isError, true);
      assert(!refused.content[0].text.includes("old-receipt"));
    });

    // 5. tools/call create_task in granted project with receipt and events
    await t.step("tools/call create_task inserts task, allocates sequence, and records receipt", async () => {
      await resetDb();
      const tkn = await connectorToken();
      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 3,
          method: "tools/call",
          params: {
            name: "create_task",
            arguments: {
              mutationId: "mut-create-001",
              taskId: "task-created-001",
              title: "Review quarterly targets",
              projectId: "project-a",
              priority: "P2",
              notes: "Detailed quarterly targets for team review",
              links: ["https://example.com/target-sheet"],
            },
          },
        }),
      });

      const res = await router(req);
      equal(res.status, 200);
      const json = await res.json();
      equal(json.jsonrpc, "2.0");
      equal(json.id, 3);
      assert(!json.result.isError);

      const data = JSON.parse(json.result.content[0].text);
      equal(data.status, "created");
      equal(data.taskId, "task-created-001");
      equal(data.revision, 1);
      assert(data.sequence > 0);
      assert(typeof data.receiptId === "string");

      // Verify in PostgreSQL database
      const [dbTask] = await admin`SELECT * FROM next_private.tasks WHERE id = 'task-created-001'`;
      equal(dbTask.title, "Review quarterly targets");
      equal(dbTask.project_id, "project-a");
      equal(dbTask.priority, "P2");

      const [dbEntity] = await admin`SELECT * FROM next_private.entities WHERE id = 'task-created-001'`;
      equal(Number(dbEntity.revision), 1);
      equal(dbEntity.entity_type, "task");

      const [dbReceipt] = await admin`
        SELECT * FROM next_private.mutation_receipts
        WHERE workspace_id = 'workspace-a' AND mutation_id = 'mut-create-001'
      `;
      equal(dbReceipt.action, "create_task");
      equal(Number(dbReceipt.after_revision), 1);
      equal(dbReceipt.outcome, "applied");

      const [dbEvent] = await admin`
        SELECT * FROM next_private.change_events
        WHERE workspace_id = 'workspace-a' AND entity_id = 'task-created-001'
      `;
      equal(dbEvent.kind, "upsert");
      equal(Number(dbEvent.revision), 1);
      equal(dbEvent.record.descriptionMarkdown, "Detailed quarterly targets for team review");
      assert(Array.isArray(dbEvent.record.fieldStates));
      assert(typeof dbEvent.record.createdAt === "string");
      equal(dbEvent.record.deletedAt, null);
    });

    // 6. Idempotency replay on duplicate mutationId
    await t.step("tools/call create_task is idempotent when replayed with same mutationId", async () => {
      const tkn = await connectorToken();
      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 4,
          method: "tools/call",
          params: {
            name: "create_task",
            arguments: {
              mutationId: "mut-create-001", // Duplicate
              taskId: "task-created-001",
              title: "Review quarterly targets",
              projectId: "project-a",
              priority: "P2",
              notes: "Detailed quarterly targets for team review",
              links: ["https://example.com/target-sheet"],
            },
          },
        }),
      });

      const res = await router(req);
      equal(res.status, 200);
      const json = await res.json();
      assert(!json.result.isError);
      const data = JSON.parse(json.result.content[0].text);
      equal(data.status, "idempotent_replayed");
      equal(data.mutationId, "mut-create-001");
      equal(data.taskId, "task-created-001");
    });

    // 7. create_task with sourceRef
    await t.step("tools/call create_task with sourceRef attaches external reference", async () => {
      const tkn = await connectorToken();
      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 5,
          method: "tools/call",
          params: {
            name: "create_task",
            arguments: {
              mutationId: "mut-create-002",
              taskId: "task-created-002",
              title: "Follow up from chat",
              projectId: "project-a",
              sourceRef: {
                provider: "chatgpt",
                containerId: "conv-12345",
                itemId: "msg-67890",
                url: "https://chatgpt.com/c/conv-12345",
              },
            },
          },
        }),
      });

      const res = await router(req);
      equal(res.status, 200);
      const json = await res.json();
      assert(!json.result.isError);
      const data = JSON.parse(json.result.content[0].text);
      equal(data.status, "created");
      assert(typeof data.sourceRefId === "string");

      const [dbSource] = await admin`
        SELECT * FROM next_private.source_refs WHERE target_entity_id = 'task-created-002'
      `;
      equal(dbSource.provider, "chatgpt");
      equal(dbSource.source_container_id, "conv-12345");
      equal(dbSource.source_item_id, "msg-67890");
    });

    // 8. list_tasks and get_task
    await t.step("tools/call list_tasks and get_task retrieve tasks with attached sources", async () => {
      const tkn = await connectorToken();

      // List tasks in project-a
      const listReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 6,
          method: "tools/call",
          params: {
            name: "list_tasks",
            arguments: { projectId: "project-a" },
          },
        }),
      });

      const listRes = await router(listReq);
      equal(listRes.status, 200);
      const listJson = await listRes.json();
      assert(!listJson.result.isError);
      const listData = JSON.parse(listJson.result.content[0].text);
      assert(listData.tasks.length >= 3); // task-a, task-created-001, task-created-002

      // Find task-created-002 and verify its sources
      const foundTask = listData.tasks.find((t: { id: string }) => t.id === "task-created-002");
      assert(foundTask !== undefined);
      equal(foundTask.sources.length, 1);
      equal(foundTask.sources[0].provider, "chatgpt");

      // get_task for task-created-002
      const getReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 7,
          method: "tools/call",
          params: {
            name: "get_task",
            arguments: { taskId: "task-created-002" },
          },
        }),
      });

      const getRes = await router(getReq);
      equal(getRes.status, 200);
      const getJson = await getRes.json();
      assert(!getJson.result.isError);
      const getData = JSON.parse(getJson.result.content[0].text);
      equal(getData.id, "task-created-002");
      equal(getData.title, "Follow up from chat");
      equal(getData.sources.length, 1);
    });

    // 9. update_task with optimistic concurrency check
    await t.step("tools/call update_task advances revision and rejects concurrency conflict", async () => {
      const tkn = await connectorToken();

      // Successful update from revision 1 -> 2
      const updateReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 8,
          method: "tools/call",
          params: {
            name: "update_task",
            arguments: {
              mutationId: "mut-update-001",
              taskId: "task-created-001",
              expectedRevision: 1,
              title: "Review quarterly targets (approved)",
              status: "completed",
            },
          },
        }),
      });

      const updateRes = await router(updateReq);
      equal(updateRes.status, 200);
      const updateJson = await updateRes.json();
      assert(!updateJson.result.isError);
      const updateData = JSON.parse(updateJson.result.content[0].text);
      equal(updateData.status, "updated");
      equal(updateData.beforeRevision, 1);
      equal(updateData.afterRevision, 2);

      // Verify DB entity revision is 2
      const [dbEntity] = await admin`SELECT revision FROM next_private.entities WHERE id = 'task-created-001'`;
      equal(Number(dbEntity.revision), 2);

      // Stale update attempt with expectedRevision 1 -> Conflict error
      const staleReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 9,
          method: "tools/call",
          params: {
            name: "update_task",
            arguments: {
              mutationId: "mut-update-stale",
              taskId: "task-created-001",
              expectedRevision: 1, // Stale! Current is 2
              title: "Overwritten title",
            },
          },
        }),
      });

      const staleRes = await router(staleReq);
      equal(staleRes.status, 200);
      const staleJson = await staleRes.json();
      equal(staleJson.result.isError, true);
      const errorData = JSON.parse(staleJson.result.content[0].text);
      equal(errorData.error, "conflict");
    });

    // 10. Destructive delete by connector creates EffectPlan and Proposal
    await t.step("tools/call delete_task by connector creates EffectPlan/Proposal instead of hard deleting", async () => {
      const tkn = await connectorToken();

      const delReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 10,
          method: "tools/call",
          params: {
            name: "delete_task",
            arguments: {
              mutationId: "mut-delete-prop-001",
              taskId: "task-created-001",
              expectedRevision: 2,
              reason: "User requested task cleanup in conversation",
            },
          },
        }),
      });

      const delRes = await router(delReq);
      equal(delRes.status, 200);
      const delJson = await delRes.json();
      assert(!delJson.result.isError);
      const delData = JSON.parse(delJson.result.content[0].text);
      equal(delData.status, "proposed_for_review");
      assert(typeof delData.proposalId === "string");
      assert(typeof delData.planId === "string");

      // Verify task is NOT deleted in PostgreSQL
      const [dbTask] = await admin`SELECT * FROM next_private.tasks WHERE id = 'task-created-001'`;
      assert(dbTask !== undefined);

      const [dbEntity] = await admin`SELECT deleted_at FROM next_private.entities WHERE id = 'task-created-001'`;
      equal(dbEntity.deleted_at, null);

      // Verify EffectPlan and Proposal exist in PostgreSQL
      const [dbPlan] = await admin`SELECT * FROM next_private.effect_plans WHERE id = ${delData.planId}`;
      equal(dbPlan.origin, "connector");
      equal(dbPlan.status, "awaiting_review");
      equal(dbPlan.principal_id, "connector:connection-a");
      equal(dbPlan.requires_review, true);

      const [dbProp] = await admin`SELECT * FROM next_private.proposals WHERE id = ${delData.proposalId}`;
      equal(dbProp.status, "pending");
    });

    // 11. Destructive delete by owner performs soft deletion
    await t.step("tools/call delete_task by owner soft-deletes task directly", async () => {
      const ownerTkn = await token();

      const delReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${ownerTkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 11,
          method: "tools/call",
          params: {
            name: "delete_task",
            arguments: {
              mutationId: "mut-delete-owner-001",
              taskId: "task-created-002",
              expectedRevision: 1,
            },
          },
        }),
      });

      const delRes = await router(delReq);
      equal(delRes.status, 200);
      const delJson = await delRes.json();
      assert(!delJson.result.isError);
      const delData = JSON.parse(delJson.result.content[0].text);
      equal(delData.status, "deleted");
      equal(delData.afterRevision, 2);

      // Verify entity deleted_at is set in PostgreSQL
      const [dbEntity] = await admin`
        SELECT deleted_at, purge_after FROM next_private.entities WHERE id = 'task-created-002'
      `;
      assert(dbEntity.deleted_at !== null);
      assert(dbEntity.purge_after !== null);
    });

    // 12. attach_source tool
    await t.step("tools/call attach_source links external provenance reference", async () => {
      const tkn = await connectorToken();

      const attReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 12,
          method: "tools/call",
          params: {
            name: "attach_source",
            arguments: {
              sourceRefId: "source-attached-001",
              taskId: "task-a",
              provider: "muse",
              containerId: "thread-muse-1",
              itemId: "card-muse-9",
              url: "https://muse.internal/t/1",
            },
          },
        }),
      });

      const attRes = await router(attReq);
      equal(attRes.status, 200);
      const attJson = await attRes.json();
      assert(!attJson.result.isError);
      const attData = JSON.parse(attJson.result.content[0].text);
      equal(attData.status, "source_attached");
      equal(attData.provider, "muse");

      const [dbSource] = await admin`
        SELECT * FROM next_private.source_refs WHERE id = 'source-attached-001'
      `;
      equal(dbSource.provider, "muse");
      equal(dbSource.source_container_id, "thread-muse-1");
    });

    // 13. record_sync_result tool
    await t.step("tools/call record_sync_result writes execution counts and source health", async () => {
      const tkn = await connectorToken();

      const runReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 13,
          method: "tools/call",
          params: {
            name: "record_sync_result",
            arguments: {
              runId: "run-001",
              occurrenceKey: "occ-20261106-01",
              status: "succeeded",
              observed: 12,
              applied: 2,
              proposed: 1,
              rejected: 0,
              sourceHealth: "healthy",
            },
          },
        }),
      });

      const runRes = await router(runReq);
      equal(runRes.status, 200);
      const runJson = await runRes.json();
      assert(!runJson.result.isError);
      const runData = JSON.parse(runJson.result.content[0].text);
      equal(runData.status, "recorded");
      equal(runData.syncStatus, "succeeded");

      const [dbRun] = await admin`
        SELECT * FROM next_private.sync_runs WHERE id = 'run-001'
      `;
      equal(dbRun.occurrence_key, "occ-20261106-01");
      equal(Number(dbRun.observed), 0);
      equal(Number(dbRun.applied), 0);
      equal(dbRun.source_health, "healthy");
    });

    // 14. Project scope boundary enforcement (403 Forbidden)
    await t.step("Connector attempting to write to ungranted project is rejected with 403", async () => {
      const tkn = await connectorToken();

      // Attempt create in project-other (ungranted)
      const ungrantedReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 14,
          method: "tools/call",
          params: {
            name: "create_task",
            arguments: {
              mutationId: "mut-ungranted-001",
              taskId: "task-ungranted-001",
              title: "Intruder task",
              projectId: "project-other", // Not in connection-a projectScope!
            },
          },
        }),
      });

      const ungrantedRes = await router(ungrantedReq);
      equal(ungrantedRes.status, 403);
    });

    // 15. Inbox scope boundary enforcement (403 Forbidden)
    await t.step("Connector without includeInbox attempting inbox write is rejected with 403", async () => {
      const tkn = await connectorToken();

      // Attempt create in inbox (projectId: null) - connection-a has include_inbox: false
      const inboxReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 15,
          method: "tools/call",
          params: {
            name: "create_task",
            arguments: {
              mutationId: "mut-inbox-001",
              taskId: "task-inbox-001",
              title: "Inbox intruder task",
              projectId: null,
            },
          },
        }),
      });

      const inboxRes = await router(inboxReq);
      equal(inboxRes.status, 403);
    });

    // 16. Two-user tenant boundary isolation
    await t.step("User A cannot read or mutate User B resources via MCP", async () => {
      const tknA = await token(); // User A

      const getReq = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${tknA}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 16,
          method: "tools/call",
          params: {
            name: "get_task",
            arguments: { taskId: "task-b" }, // Belongs to User B / workspace-b
          },
        }),
      });

      const getRes = await router(getReq);
      equal(getRes.status, 403);
    });

    // 17. Expired or invalid token rejection
    await t.step("Expired token is rejected with 401 unauthenticated", async () => {
      const expTkn = await token({ exp: Math.floor(Date.now() / 1000) - 10 });

      const req = new Request("https://local.example.invalid/v2/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${expTkn}`,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 17,
          method: "initialize",
        }),
      });

      const res = await router(req);
      equal(res.status, 401);
    });
    await t.step("mixed MCP creation, REST date edits and reviewed MCP deletion share canonical events", async () => {
      await resetDb();
      await admin`UPDATE next_private.connections SET include_inbox=true WHERE id='connection-a'`;
      const owner = await token(), connector = await connectorToken();
      const workspaceId = "workspace-a", entityId = "mixed-inbox";
      async function call(path: string, bearer: string, body?: unknown) {
        return await router(new Request("https://local.example.invalid" + path, {
          method: body ? "POST" : "GET",
          headers: { authorization: "Bearer " + bearer, "content-type": "application/json" },
          body: body ? JSON.stringify(body) : undefined,
        }));
      }
      async function tool(name: string, args: Record<string, unknown>) {
        const res = await call("/v2/mcp", connector, { jsonrpc: "2.0", id: 7, method: "tools/call",
          params: { name, arguments: args } });
        equal(res.status, 200);
        const rpc = await res.json();
        return JSON.parse(rpc.result.content[0].text);
      }
      const snapshot = await (await call("/v2/snapshot?workspaceId=workspace-a", owner)).json();
      const args = { taskId: entityId, mutationId: "mixed-create", title: "Inbox", scheduledDate: "2026-11-19" };
      const created = await tool("create_task", args);
      equal(created.confirmedRecord.due, { date: "2026-11-19", kind: "date" });
      equal((await tool("create_task", args)).receiptId, created.receiptId);
      equal((await tool("create_task", { ...args, title: "Different" })).error, "idempotency_payload_mismatch");
      for (const [index, due] of [{ kind: "instant", at: "2026-11-19T07:00:00-05:00" }, null].entries()) {
        const res = await call("/v2/mutations", owner, { workspaceId, entityId, action: "update_task",
          expectedRevision: index + 1, mutationId: "mixed-edit-" + index, data: { due } });
        const result = await res.json();
        equal(res.status, 200);
        equal(result.confirmedRecord.revision, index + 2);
        if (!due) equal(result.confirmedRecord.due, null);
      }
      const deletion = { taskId: entityId, expectedRevision: 3, mutationId: "mixed-delete" };
      const proposal = await tool("delete_task", deletion);
      equal(proposal.status, "proposed_for_review");
      const command = { entityId, expectedRevision: 3, mutationId: deletion.mutationId, action: "delete_task", workspaceId };
      const decision = { planId: proposal.planId, mutationId: "approve-mixed-delete",
        expectedRevision: proposal.creationReceipt.afterRevision, payloadSha256: await payloadHash([command]), decision: "accept" };
      const path = "/v2/proposals/" + proposal.proposalId + "/decision";
      const approved = await call(path, owner, decision);
      equal(approved.status, 200);
      const decisionBody = await approved.json();
      equal(decisionBody.effects.length, 1);
      equal(decisionBody.effects[0].entityId, entityId);
      equal(decisionBody.effects[0].action, "delete_task");
      equal(decisionBody.effects[0].afterRevision, 4);
      const replayedDecision = await (await call(path, owner, decision)).json();
      equal(replayedDecision.receipt.receiptId, decisionBody.receipt.receiptId);
      equal(replayedDecision.effects, decisionBody.effects);
      const feed = await call("/v2/changes?workspaceId=workspace-a&cursor=" + snapshot.resumeCursor, owner);
      equal(feed.status, 200);
      const bytes = await feed.text();
      const changes = JSON.parse(bytes).changes;
      equal(changes.map((c: { revision: number }) => c.revision), [1, 2, 3, 4]);
      equal(changes[3].kind, "tombstone");
      equal(changes[3].record.projectId, null);
      console.log("NX061_MIXED_FEED " + bytes);
      await admin`UPDATE next_private.connections SET include_inbox=false,grant_version=grant_version+1 WHERE id='connection-a'`;
      const switchedScope = await tool("create_task", { ...args, projectId: "project-a" });
      equal(switchedScope.error, "idempotency_payload_mismatch");
      assert(!JSON.stringify(switchedScope).includes(created.receiptId));
      const denied = await call("/v2/mcp", connector, { jsonrpc: "2.0", id: 8, method: "tools/call",
        params: { name: "create_task", arguments: args } });
      equal(denied.status, 403);
      assert(!(await denied.text()).includes(created.receiptId));
    });
    await t.step("protected titles in Inbox and a granted project use common review, replay and canonical publication", async () => {
      async function post(path: string, body: unknown, bearer: string) {
        return await router(new Request("https://local.example.invalid" + path, {
          method: path.endsWith("/protection") ? "PUT" : "POST",
          headers: { authorization: "Bearer " + bearer, "content-type": "application/json" },
          body: JSON.stringify(body),
        }));
      }
      const workspaceId = "workspace-a";
      for (const [adapter, entityId, oldTitle] of [
        ["rest", "task-inbox", "Synthetic inbox"], ["mcp", "task-inbox", "Synthetic inbox"], ["mcp", "task-a", "Synthetic A"],
      ]) {
        const title = entityId === "task-inbox" ? "Approved Inbox title" : "Approved project title";
        await resetDb();
        if (entityId === "task-inbox") await admin`UPDATE next_private.connections SET include_inbox=true WHERE id='connection-a'`;
        const owner = await token(), connector = await connectorToken();
        const protect = await post("/v2/tasks/" + entityId + "/protection", {
          workspaceId, entityId, expectedRevision: 1, action: "set_field_protection",
          mutationId: "protect-title", data: { fields: ["title"], enabled: true },
        }, owner);
        equal(protect.status, 200);
        const command = {
          workspaceId, entityId, mutationId: "title-edit", expectedRevision: 2,
          action: "update_task", data: { title },
        };
        const requestEdit = async (value: string) => {
          if (adapter === "rest") {
            const res = await post("/v2/effect-plans", {
              workspaceId, planId: "rest-title-plan", mutationId: "prepare-title", expectedRevision: 0,
              effects: [{ ...command, data: { title: value } }],
            }, connector);
            return { ...await res.json(), planId: "rest-title-plan" };
          }
          const res = await post("/v2/mcp", {
            jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "update_task", arguments: {
              taskId: entityId, mutationId: command.mutationId, expectedRevision: 2, title: value,
            } },
          }, connector);
          const rpc = await res.json();
          return JSON.parse(rpc.result.content[0].text);
        };
        const review = await requestEdit(title);
        assert(review.creationReceipt?.receiptId, "Expected a durable review receipt: " + JSON.stringify(review));
        assert(review.reasons.includes("protected_field"));
        equal((await requestEdit(title)).creationReceipt.receiptId, review.creationReceipt.receiptId);
        const crossAdapter = await post("/v2/effect-plans", {
          workspaceId, planId: review.planId, mutationId: review.creationReceipt.mutationId,
          expectedRevision: 0, effects: [command],
        }, connector);
        equal(crossAdapter.status, 202);
        equal((await crossAdapter.json()).creationReceipt.receiptId, review.creationReceipt.receiptId);
        const different = await requestEdit("Different operation");
        equal(different.code ?? different.error, "idempotency_payload_mismatch");
        if (adapter === "mcp") {
          const changedFields = await post("/v2/mcp", {
            jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "update_task", arguments: {
              taskId: entityId, mutationId: command.mutationId, expectedRevision: 2, notes: "Unrelated",
            } },
          }, connector);
          equal(JSON.parse((await changedFields.json()).result.content[0].text).error, "idempotency_payload_mismatch");
        }
        const [before] = await admin`SELECT title FROM next_private.tasks WHERE id=${entityId}`;
        equal(before.title, oldTitle);
        const decision = {
          mutationId: "accept-title", planId: review.planId, expectedRevision: review.creationReceipt.afterRevision,
          payloadSha256: await payloadHash([command]), decision: "accept",
        };
        const path = "/v2/proposals/" + review.proposalId + "/decision";
        const approved = await post(path, decision, owner);
        equal(approved.status, 200);
        const approvedBody = await approved.json();
        const again = await post(path, decision, owner);
        equal((await again.json()).receipt.receiptId, approvedBody.receipt.receiptId);
        const events = await admin`SELECT record FROM next_private.change_events
          WHERE entity_id=${entityId} AND revision=3`;
        equal(events.length, 1);
        equal(events[0].record.title, title);
        equal(events[0].record.projectId, entityId === "task-inbox" ? null : "project-a");
        assert(events[0].record.fieldStates.find((field: { field: string; protected: boolean }) =>
          field.field === "title" && field.protected));
        const snapshot = await router(new Request("https://local.example.invalid/v2/snapshot?workspaceId=workspace-a", {
          headers: { authorization: "Bearer " + owner },
        }));
        equal(snapshot.status, 200);
        const bytes = await snapshot.text();
        const task = JSON.parse(bytes).records.find((r: {id: string}) => r.id === entityId);
        equal(task.title, title);
        equal(task.revision, 3);
        if (adapter === "mcp" && entityId === "task-inbox") console.log("NX072_SNAPSHOT " + bytes);
      }
    });
    await t.step("ChatGPT workspace management: project creation, updates, task metadata, permissions, and native sync", async () => {
      await resetDb();
      await admin.begin(async (sql) => {
        await sql.unsafe(`
          DELETE FROM next_private.connection_projects WHERE workspace_id='workspace-a';
          DELETE FROM next_private.source_refs WHERE workspace_id='workspace-a';
          DELETE FROM next_private.work_sessions WHERE workspace_id='workspace-a';
          DELETE FROM next_private.tasks WHERE workspace_id='workspace-a';
          DELETE FROM next_private.projects WHERE workspace_id='workspace-a';
          DELETE FROM next_private.entities WHERE workspace_id='workspace-a' AND entity_type IN ('source_reference','work_session','task','project');
          UPDATE next_private.connections SET provider='chatgpt', include_inbox=true, capabilities=ARRAY['read','routine_write']
            WHERE workspace_id='workspace-a' AND id='connection-a';
        `);
      });
      const owner = await token(), chat = await connectorToken();
      const mcpCall = async (name: string, args: Record<string, unknown>, auth = chat) => {
        const res = await router(new Request("https://local.example.invalid/v2/mcp", {
          method: "POST",
          headers: { authorization: "Bearer " + auth, "content-type": "application/json" },
          body: JSON.stringify({ jsonrpc: "2.0", id: name, method: "tools/call", params: { name, arguments: args } }),
        }));
        const body = await res.json();
        return { status: res.status, body, parsed: body.result?.content?.[0]?.text ? JSON.parse(body.result.content[0].text) : null };
      };

      // 1. Empty workspace & default-deny project creation
      equal((await mcpCall("list_projects", {})).parsed.projects, []);
      equal((await mcpCall("list_tasks", {})).parsed.tasks, []);
      const deniedCreate = await mcpCall("create_project", {
        mutationId: "cp-denied", projectId: "ws-p1", name: "Denied",
      });
      equal(deniedCreate.status, 403);

      // Opt in to createProjects ONLY (manageCreatedProjects stays false)
      const planningPath = "/v2/planning-access?connection=connection-a";
      const getPlanning = async () => (await router(new Request("https://local.example.invalid" + planningPath, {
        headers: { authorization: "Bearer " + owner },
      }))).json();
      const savePlanning = async (settings: Record<string, unknown>, extra: Record<string, unknown> = {}) => {
        const cur = await getPlanning();
        return await router(new Request("https://local.example.invalid" + planningPath, {
          method: "POST",
          headers: { authorization: "Bearer " + owner, "content-type": "application/json" },
          body: JSON.stringify({ version: cur.version, grantVersion: cur.grantVersion, settings, ...extra }),
        }));
      };
      const cfg0 = await getPlanning();
      equal(cfg0.settings.createProjects, false);
      equal(cfg0.settings.manageCreatedProjects, false);
      equal((await savePlanning({ ...cfg0.settings, createProjects: true })).status, 200);

      // 2a. Create project 1 while manageCreatedProjects=false -> created, idempotent replay works, but task/edit access is denied
      const p1Res = await mcpCall("create_project", {
        mutationId: "m-cp-1", projectId: "ws-p1", name: "Alpha Launch",
        color: "matcha", startDate: "2026-12-18", targetDate: "2026-12-30",
      });
      equal(p1Res.status, 200);
      equal(p1Res.parsed.status, "created");
      equal(p1Res.parsed.projectId, "ws-p1");
      equal(p1Res.parsed.revision, 1);
      assert(p1Res.parsed.receipt?.receiptId);
      equal((await mcpCall("create_project", {
        mutationId: "m-cp-1", projectId: "ws-p1", name: "Alpha Launch",
        color: "matcha", startDate: "2026-12-18", targetDate: "2026-12-30",
      })).parsed.status, "idempotent_replayed");
      equal((await mcpCall("create_task", {
        mutationId: "m-t-denied", taskId: "t-denied", title: "Blocked", projectId: "ws-p1",
      })).status, 403);
      equal((await mcpCall("update_project", {
        mutationId: "m-up-denied", projectId: "ws-p1", expectedRevision: 1, name: "Blocked",
      })).status, 403);

      // Enable manageCreatedProjects + details
      equal((await savePlanning({
        ...cfg0.settings, createProjects: true, manageCreatedProjects: true, details: true,
        timeZone: "America/New_York", hours: [["09:00", "17:00"]], calendar: "off",
      })).status, 200);

      // 2b. Create projects 2..6 (including duplicate name "Sprint Alpha" on ws-p2 & ws-p3 without merging)
      const specs = [
        { id: "ws-p2", name: "Sprint Alpha", color: "terracotta", startDate: "2026-12-19", targetDate: "2026-12-28" },
        { id: "ws-p3", name: "Sprint Alpha", color: "slate", startDate: "2026-12-20", targetDate: "2027-01-05" },
        { id: "ws-p4", name: "Operations", color: "warmSand", startDate: "2026-12-21", targetDate: "2027-01-10" },
        { id: "ws-p5", name: "Research", color: "dustyRose", startDate: "2026-12-22", targetDate: "2027-01-12" },
        { id: "ws-p6", name: "Archive Prep", color: "indigoIris", startDate: "2026-12-23", targetDate: "2027-01-20" },
      ];
      for (const [idx, s] of specs.entries()) {
        const res = await mcpCall("create_project", {
          mutationId: `m-cp-${idx + 2}`, projectId: s.id, name: s.name,
          color: s.color, startDate: s.startDate, targetDate: s.targetDate,
        });
        equal(res.status, 200);
        equal(res.parsed.status, "created");
        equal(res.parsed.project.color, s.color);
        if (s.id === "ws-p3") equal(res.parsed.duplicateNameCount, 1);
      }
      // Validation & idempotency mismatch checks
      equal((await mcpCall("create_project", {
        mutationId: "m-cp-1", projectId: "ws-p1", name: "Alpha Launch",
        color: "matcha", startDate: "2026-12-18", targetDate: "2026-12-31",
      })).parsed.error, "idempotency_payload_mismatch");
      equal((await mcpCall("create_project", {
        mutationId: "m-bad-date", projectId: "ws-bad", name: "Bad",
        startDate: "2026-12-30", targetDate: "2026-12-20",
      })).parsed.error, "invalid_project_dates");

      // 3 & 4. Create 5 tasks in each of the 6 projects (30 total) with priorities, estimates, remaining effort, dueDate & dueAt+timeZone
      const priorities = ["P1", "P2", "P3", "P4", "P2"] as const;
      const allProjectIds = ["ws-p1", "ws-p2", "ws-p3", "ws-p4", "ws-p5", "ws-p6"];
      for (const pid of allProjectIds) {
        for (let i = 1; i <= 5; i++) {
          const tid = `${pid}-t${i}`;
          const isTimed = i % 2 === 0;
          const res = await mcpCall("create_task", {
            mutationId: `m-ct-${tid}`,
            taskId: tid,
            projectId: pid,
            title: `${pid} task ${i}${i === 1 ? " urgent" : ""}`,
            priority: priorities[i - 1],
            estimateSeconds: i * 1800,
            remainingSeconds: i * 900,
            ...(isTimed
              ? { dueAt: `2026-12-${19 + i}T14:30:00`, timeZone: "America/New_York" }
              : { dueDate: `2026-12-${19 + i}` }),
          });
          equal(res.status, 200);
          equal(res.parsed.status, "created");
        }
      }
      // Verify invalid timezone/conflicting due inputs fail cleanly
      equal((await mcpCall("create_task", {
        mutationId: "m-bad-tz", taskId: "t-bad-tz", projectId: "ws-p1", title: "Bad TZ",
        dueAt: "2026-12-20T10:00:00",
      })).parsed.error, "invalid_request");
      equal((await mcpCall("create_task", {
        mutationId: "m-bad-due", taskId: "t-bad-due", projectId: "ws-p1", title: "Bad Due",
        dueDate: "2026-12-20", dueAt: "2026-12-20T10:00:00Z",
      })).parsed.error, "invalid_request");

      // 5. Update project 1 name and target date; ensure ticket deadlines do NOT change automatically
      const upRes = await mcpCall("update_project", {
        mutationId: "m-up-1", projectId: "ws-p1", expectedRevision: 1,
        name: "Alpha Renamed", targetDate: "2027-01-15", color: "indigoIris",
      });
      equal(upRes.status, 200);
      equal(upRes.parsed.status, "updated");
      equal(upRes.parsed.revision, 2);
      equal(upRes.parsed.project.name, "Alpha Renamed");
      equal(upRes.parsed.project.targetDate, "2027-01-15");
      equal(upRes.parsed.project.color, "indigoIris");
      // Stale revision conflict
      equal((await mcpCall("update_project", {
        mutationId: "m-up-stale", projectId: "ws-p1", expectedRevision: 1, name: "Stale",
      })).parsed.error, "conflict");
      // Verify ticket deadlines in ws-p1 stayed intact
      const p1t2 = (await mcpCall("get_task", { taskId: "ws-p1-t2" })).parsed;
      equal(p1t2.dueAt, "2026-12-21T19:30:00.000Z"); // 14:30 America/New_York (EST, UTC-5) -> 19:30Z
      equal(p1t2.estimateSeconds, 3600);
      equal(p1t2.remainingSeconds, 1800);

      // Update task planning metadata via update_task
      const utRes = await mcpCall("update_task", {
        mutationId: "m-ut-1", taskId: "ws-p1-t1", expectedRevision: 1,
        estimateSeconds: 7200, remainingSeconds: 3000, dueAt: "2026-12-25T09:00:00", timeZone: "America/New_York",
      });
      equal(utRes.status, 200);
      equal(utRes.parsed.revision, 2);
      const p1t1After = (await mcpCall("get_task", { taskId: "ws-p1-t1" })).parsed;
      equal(p1t1After.dueAt, "2026-12-25T14:00:00.000Z");
      equal(p1t1After.estimateSeconds, 7200);
      equal(p1t1After.remainingSeconds, 3000);

      // 6. Retrieve all 6 projects and all 30 tasks + search/priority filtering + schedule
      const listedProjects = (await mcpCall("list_projects", {})).parsed.projects;
      equal(listedProjects.length, 6);
      const listedP1 = listedProjects.find((p: { id: string }) => p.id === "ws-p1");
      equal(listedP1.name, "Alpha Renamed");
      equal(listedP1.revision, 2);
      equal(listedP1.openTaskCount, 5);
      const listedAllTasks = (await mcpCall("list_tasks", { limit: 100 })).parsed;
      equal(listedAllTasks.count, 30);
      const urgentP1 = (await mcpCall("list_tasks", { query: "urgent", priority: "P1", limit: 100 })).parsed;
      equal(urgentP1.count, 6);
      const sched = (await mcpCall("get_schedule", { date: "2026-12-21", timeZone: "America/New_York" })).parsed;
      assert(sched.items.some((item: { kind: string; taskId?: string }) => item.kind === "deadline" && item.taskId === "ws-p1-t2"));

      // 7 & 8. Retry selected mutations with identical IDs and confirm exact DB counts (6 projects, 30 tasks)
      equal((await mcpCall("update_project", {
        mutationId: "m-up-1", projectId: "ws-p1", expectedRevision: 1,
        name: "Alpha Renamed", targetDate: "2027-01-15", color: "indigoIris",
      })).parsed.status, "idempotent_replayed");
      equal((await mcpCall("create_task", {
        mutationId: "m-ct-ws-p2-t1", taskId: "ws-p2-t1", projectId: "ws-p2",
        title: "ws-p2 task 1 urgent", priority: "P1", estimateSeconds: 1800, remainingSeconds: 900, dueDate: "2026-12-20",
      })).parsed.status, "idempotent_replayed");
      const utReplay = (await mcpCall("update_task", {
        mutationId: "m-ut-1", taskId: "ws-p1-t1", expectedRevision: 1,
        estimateSeconds: 7200, remainingSeconds: 3000, dueAt: "2026-12-25T09:00:00", timeZone: "America/New_York",
      })).parsed;
      equal(utReplay.receiptId, utRes.parsed.receiptId);
      equal(utReplay.revision, 2);
      const [counts] = await admin`
        SELECT
          (SELECT count(*)::int FROM next_private.projects p JOIN next_private.entities e USING(workspace_id,id)
            WHERE p.workspace_id='workspace-a' AND e.deleted_at IS NULL) AS projects,
          (SELECT count(*)::int FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id,id)
            WHERE t.workspace_id='workspace-a' AND e.deleted_at IS NULL) AS tasks
      `;
      equal(counts, { projects: 6, tasks: 30 });

      // 9. Unauthorized projects remain inaccessible (private owner project & legacy task-only project)
      const ownerMut = async (body: Record<string, unknown>) => await router(new Request("https://local.example.invalid/v2/mutations", {
        method: "POST",
        headers: { authorization: "Bearer " + owner, "content-type": "application/json" },
        body: JSON.stringify({ workspaceId: "workspace-a", ...body }),
      }));
      equal((await ownerMut({
        mutationId: "o-priv-p", entityId: "owner-private-proj", action: "create_project", expectedRevision: 0,
        data: { title: "Private Secret Project" },
      })).status, 200);
      equal((await ownerMut({
        mutationId: "o-priv-t", entityId: "owner-private-task", action: "create_task", expectedRevision: 0,
        data: { title: "Private Secret Task", projectId: "owner-private-proj" },
      })).status, 200);
      equal((await ownerMut({
        mutationId: "o-leg-p", entityId: "legacy-shared-proj", action: "create_project", expectedRevision: 0,
        data: { title: "Legacy Task Only" },
      })).status, 200);
      await admin`INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id)
        VALUES ('workspace-a','connection-a','legacy-shared-proj')`;

      const visibleAfterPrivate = (await mcpCall("list_projects", {})).parsed.projects.map((p: { id: string }) => p.id);
      assert(!visibleAfterPrivate.includes("owner-private-proj"));
      assert(visibleAfterPrivate.includes("legacy-shared-proj"));
      equal((await mcpCall("list_tasks", { projectId: "owner-private-proj" })).status, 403);
      equal((await mcpCall("get_task", { taskId: "owner-private-task" })).status, 403);
      equal((await mcpCall("create_task", {
        mutationId: "m-priv-write", taskId: "t-priv-write", projectId: "owner-private-proj", title: "Nope",
      })).status, 403);
      equal((await mcpCall("update_project", {
        mutationId: "m-priv-up", projectId: "owner-private-proj", expectedRevision: 1, name: "Hacked",
      })).status, 403);
      // Pre-existing legacy-shared-proj cannot be edited via update_project (not assistant-created)
      equal((await mcpCall("update_project", {
        mutationId: "m-leg-up", projectId: "legacy-shared-proj", expectedRevision: 1, name: "Hacked",
      })).parsed.error, "forbidden");

      // 11. Verify native repository synchronization (/v2/snapshot & /v2/changes with X-Next-Content-Version: 1)
      const snapRes = await router(new Request(
        "https://local.example.invalid/v2/snapshot?workspaceId=workspace-a&entityTypes=project,task,work_session&limit=500",
        { headers: { authorization: "Bearer " + owner, "X-Next-Content-Version": "1" } },
      ));
      equal(snapRes.status, 200);
      const snap = await snapRes.json();
      const snapP1 = snap.records.find((r: { id: string }) => r.id === "ws-p1");
      equal(snapP1.title, "Alpha Renamed");
      equal(snapP1.palette, "indigoIris");
      equal(snapP1.planning, { version: 1, startDate: "2026-12-18", targetDate: "2027-01-15" });
      const snapT1 = snap.records.find((r: { id: string }) => r.id === "ws-p1-t1");
      equal(snapT1.estimateSeconds, 7200);
      equal(snapT1.due?.kind, "instant");
      equal(snapT1.due?.at, "2026-12-25T14:00:00.000Z");
      equal(snapT1.planning.remainingSeconds, 3000);
      assert(snap.resumeCursor);

      // 10. Revoke per-project assistant management, turn off manageCreatedProjects, and revoke connection
      const curSettings = (await getPlanning()).settings;
      equal((await savePlanning(curSettings, { revokeAssistantProjectIds: ["ws-p6"] })).status, 200);
      assert(!(await mcpCall("list_projects", {})).parsed.projects.some((p: { id: string }) => p.id === "ws-p6"));
      equal((await mcpCall("create_task", {
        mutationId: "m-p6-revoked", taskId: "t-p6-rev", projectId: "ws-p6", title: "Blocked",
      })).status, 403);

      const curSettings2 = (await getPlanning()).settings;
      equal((await savePlanning({ ...curSettings2, manageCreatedProjects: false })).status, 200);
      assert(!(await mcpCall("list_projects", {})).parsed.projects.some((p: { id: string }) => p.id === "ws-p1"));
      equal((await mcpCall("create_task", {
        mutationId: "m-p1-off", taskId: "t-p1-off", projectId: "ws-p1", title: "Blocked",
      })).status, 403);

      const [connRow] = await admin`SELECT e.revision FROM next_private.entities e WHERE workspace_id='workspace-a' AND id='connection-a'`;
      const revRes = await router(new Request("https://local.example.invalid/v2/connections/connection-a", {
        method: "DELETE",
        headers: { authorization: "Bearer " + owner, "content-type": "application/json" },
        body: JSON.stringify({
          mutationId: "revoke-conn-ws", workspaceId: "workspace-a", entityId: "connection-a",
          action: "revoke_connection", expectedRevision: Number(connRow.revision),
        }),
      }));
      equal(revRes.status, 200);
      equal((await mcpCall("list_projects", {})).status, 403);
      equal((await mcpCall("create_project", {
        mutationId: "m-cp-1", projectId: "ws-p1", name: "Alpha Launch",
      })).status, 403);
    });
    if ((await Deno.permissions.query({ name: "env", variable: "NEXT_NATIVE_TITLE_REPLAY" })).state === "granted" &&
        Deno.env.get("NEXT_NATIVE_TITLE_REPLAY") === "1") {
      await t.step("native SQLite clients recover across interrupted HTTP title edits", async () => {
        await resetDb();
        await admin`UPDATE next_private.tasks SET project_id=NULL WHERE workspace_id='workspace-a'`;
        await admin`UPDATE next_private.tasks SET title='A' WHERE id='task-inbox'`;
        const bearer = await token();
        await admin`UPDATE next_private.connections SET include_inbox=true WHERE id='connection-a'`;
        const connector = await connectorToken();
        const workspaceId = "workspace-a", entityId = "task-a";
        const prepare = async (path: string, method: string, body: unknown, auth: string) => await router(new Request(
          "https://local.example.invalid" + path, { method, headers: { authorization: "Bearer " + auth,
            "content-type": "application/json" }, body: JSON.stringify(body) }));
        equal((await prepare("/v2/tasks/task-a/protection", "PUT", { workspaceId, entityId, mutationId: "native-protect",
          expectedRevision: 1, action: "set_field_protection", data: { fields: ["title"], enabled: true } }, bearer)).status, 200);
        for (const label of ["first", "second"]) {
          equal((await prepare("/v2/effect-plans", "POST", { workspaceId, planId: "native-plan-" + label,
            mutationId: "prepare-" + label, expectedRevision: 0, effects: [{ workspaceId, entityId, action: "update_task",
              expectedRevision: 2, mutationId: "title-" + label, data: { title: "Reviewed " + label } }] }, connector)).status, 202);
        }
        const deniedReview = await router(new Request("https://local.example.invalid/v2/proposals?workspaceId=workspace-a&view=owner_review",
          { headers: { authorization: "Bearer " + connector } }));
        equal(deniedReview.status, 403);
        const approvalBytes: string[] = [];
        let loseReply = true;
        const replies: string[] = [];
        const requests: string[] = [];
        const server = Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, async (request) => {
          if (new URL(request.url).pathname.endsWith("/decision")) {
            const bytes = await request.clone().text();
            const reply = await router(request);
            if (JSON.parse(bytes).decision === "accept" && reply.status === 200) {
              approvalBytes.push(bytes);
              if (approvalBytes.length === 1) return new Response("reply lost", { status: 503 });
            }
            return reply;
          }
          if (new URL(request.url).pathname !== "/v2/sync/push") return await router(request);
          const bytes = await request.clone().text();
          if (JSON.parse(bytes).mutationId !== "edit-a-to-b") return await router(request);
          requests.push(bytes);
          const response = await router(request);
          if (response.status === 200) {
            replies.push(await response.clone().text());
            if (loseReply) {
              loseReply = false;
              return new Response("reply lost after commit", { status: 503 });
            }
          }
          return response;
        });
        try {
          const result = await new Deno.Command("swift", {
            args: ["test", "--package-path", "../../Next/NextStorage", "--filter", "interruptedTitleWithPostgres"],
            env: { NEXT_NATIVE_REPLAY_URL: "http://127.0.0.1:" + server.addr.port, NEXT_NATIVE_REPLAY_TOKEN: bearer },
            stdout: "piped", stderr: "piped",
          }).output();
          const output = new TextDecoder().decode(result.stdout) + new TextDecoder().decode(result.stderr);
          assert(result.success && output.includes("interruptedTitleWithPostgres() passed"), output);
          equal(approvalBytes.length, 2);
          equal(approvalBytes[0], approvalBytes[1]);
          const reviewed = await admin`SELECT revision, record->>'title' AS title FROM next_private.change_events
            WHERE workspace_id='workspace-a' AND entity_id='task-a' AND revision>=3 ORDER BY revision`;
          equal(reviewed.map((r) => [Number(r.revision), r.title]), [[3, "Reviewed first"]]);
          equal(requests.length, 2);
          equal(requests[0], requests[1]);
          equal(replies.length, 2);
          equal(JSON.parse(replies[0]), JSON.parse(replies[1]));
          const rows = await admin`SELECT revision,record FROM next_private.change_events WHERE entity_id='task-inbox' AND revision=2`;
          equal(rows.length, 1);
          equal(rows[0].record.title, "B");
          const [task] = await admin`SELECT count(*)::int AS count FROM next_private.tasks WHERE id='task-inbox'`;
          equal(task.count, 1);
          const lifecycle = await admin`SELECT revision, record->>'title' AS title, record->>'status' AS status
            FROM next_private.change_events WHERE workspace_id='workspace-a' AND entity_id='from-offline-inbox'
            ORDER BY revision`;
          equal(lifecycle.map((row) => [Number(row.revision), row.title, row.status]), [
            [1, "Offline capture", "open"], [2, "Mac edit", "open"], [3, "Mac edit", "completed"], [4, "Mac edit", "open"],
            [5, "Second Mac edit", "open"], [6, "Phone draft", "open"], [7, "Phone draft", "open"],
          ]);
        } finally {
          await server.shutdown();
        }
      });
    }
  } finally {
    for (const pool of pools) {
      await pool.end();
    }
    await admin.end();
  }
});
