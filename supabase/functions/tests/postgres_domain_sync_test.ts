import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";


import { cursorScope, createSignedCursor } from "../_shared/cursor.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { type Json, type ObjectValue } from "../_shared/mutation_json.ts";
import { PostgresAuthStore } from "../_shared/postgres_auth.ts";

const USER = "11111111-1111-4111-8111-111111111111";
const ownerScope = cursorScope({ subjectUserId: USER, workspaceId: "workspace-a", connectionId: null,
  grantVersion: null, projectScope: { allOwned: true, includeInbox: true, projectIds: [] } });

const OTHER = "22222222-2222-4222-8222-222222222222";
const SESSION = "10000000-0000-4000-8000-000000000001";
const CONNECTOR = "20000000-0000-4000-8000-000000000001";
const CLIENT = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const ISSUER = "https://synthetic.example.invalid/auth/v1";

function assert(v: unknown, message = "Assertion failed"): asserts v {
  if (!v) throw new Error(message);
}

function equal(a: unknown, b: unknown) {
  const normalize = (v: unknown): unknown => Array.isArray(v) ? v.map(normalize) : v && typeof v === "object" ? Object.fromEntries(Object.entries(v).sort(([a],[b])=>a.localeCompare(b)).map(([k,x])=>[k,normalize(x)])) : v;
  assert(JSON.stringify(normalize(a)) === JSON.stringify(normalize(b)), `${JSON.stringify(a)} != ${JSON.stringify(b)}`);
}

Deno.test("project/session canonical sync and tenant isolation over real PostgreSQL", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/check_next_v2_auth.py --mutations with the disposable database",
  );
  const admin = postgres(url, {
    max: 5,
    onnotice: () => {},
    connection: { application_name: "sync-admin" },
  });
  await admin.unsafe(`
    DO $$
    BEGIN
      IF EXISTS (SELECT FROM pg_roles WHERE rolname='next_auth_reader') AND NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'auth' AND tablename = 'sessions' AND policyname = 'next_auth_session_reader'
      ) THEN
        CREATE POLICY next_auth_session_reader ON auth.sessions
          FOR SELECT TO next_auth_reader
          USING (true);
      END IF;

      IF EXISTS (SELECT FROM pg_roles WHERE rolname='next_auth_reader') AND NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'auth' AND tablename = 'sessions' AND policyname = 'next_auth_session_locker'
      ) THEN
        CREATE POLICY next_auth_session_locker ON auth.sessions
          FOR UPDATE TO next_auth_reader
          USING (true)
          WITH CHECK (false);
      END IF;
    END $$;
  `);
  const pools: ReturnType<typeof postgres>[] = [];
  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({
    keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }],
  });

  function makeRouters(name: string) {
    const pool = postgres(url!, {
      username: "next_auth_test_login",
      max: 2,
      onnotice: () => {},
      connection: { application_name: name },
    });
    pools.push(pool);
    const auth = createAuthenticator(
      {
        issuer: ISSUER,
        audiences: ["authenticated"],
        keyResolver: resolver,
      },
      new PostgresAuthStore(pool),
    );
    return {
      gateway: createGatewayRouter(auth),

      pool,
    };
  }

  const { gateway } = makeRouters("domain-sync-test");
  const seed = await Deno.readTextFile(
    new URL("./fixtures/postgres_auth_seed.sql", import.meta.url),
  );

  async function token(
    who: "owner" | "connector" | "other" = "owner",
    extra: Record<string, unknown> = {},
  ) {
    const now = Math.floor(Date.now() / 1000);
    return await new SignJWT({
      role: "authenticated",
      session_id: who === "connector"
        ? CONNECTOR
        : who === "other"
        ? "10000000-0000-4000-8000-000000000002"
        : SESSION,
      ...(who === "connector" ? { client_id: CLIENT } : {}),
      iss: ISSUER,
      aud: "authenticated",
      sub: who === "other" ? OTHER : USER,
      iat: now - 1,
      exp: now + 600,
      ...extra,
    })
      .setProtectedHeader({ alg: "ES256", kid: "local" })
      .sign(pair.privateKey);
  }

  async function resetDatabase() {
    await admin.begin(async (sql) => {
      await sql.unsafe(seed);
    });
  }

  async function request(path: string, body?: Json, who: "owner" | "connector" | "other" = "owner", method = body ? "POST" : "GET", version?: string) {
    const res = await gateway(new Request("https://local.example.invalid" + path, {
      method, headers: { authorization: "Bearer " + await token(who), "Content-Type": "application/json", "X-Next-Sync-Version": "2",
        ...(version ? { "X-Next-Content-Version": version } : {}) },
      ...(body ? { body: JSON.stringify(body) } : {})
    }));
    return { status: res.status, body: await res.json(), version: res.headers.get("X-Next-Content-Version") };
  }
  const command = (action: string, id: string, revision: number, data?: ObjectValue, mutation = action + "-" + id) =>
    ({ mutationId: mutation, workspaceId: "workspace-a", entityId: id, action, expectedRevision: revision, ...(data ? { data } : {}) });
  const timing = (hour: number) => ({ kind: "resolved", startAt: `2027-01-15T${hour}:00:00Z`, endAt: `2027-01-15T${hour}:30:00Z`, timeZoneId: "America/New_York" });
  try {
    await resetDatabase();
    await t.step("project canonical receipt and original replay", async () => {
      const c = command("create_project", "domain-project", 0, { title: "Unicode 東京", palette: "matcha" });
      const first = await request("/v2/sync/push", c); equal(first.status, 200);
      equal(first.body.entityType, "project"); equal(first.body.canonicalChanges.length, 1);
      equal(first.body.canonicalChanges[0].record.notesMarkdown, "");
      const replay = await request("/v2/sync/push", c); equal(replay.body, first.body);
      equal((await request("/v2/projects/domain-project?workspaceId=workspace-a")).body.title, "Unicode 東京");
      equal((await request("/v2/projects/domain-project?workspaceId=workspace-a", undefined, "other")).status, 403);
    });
    await t.step("session and parent task commit and replay together without deadline changes", async () => {
      equal((await request("/v2/sync/push", command("create_task", "domain-task", 0, { title: "Task", projectId: "project-a", due: { kind: "date", date: "2027-02-01" } }))).status, 200);
      for (const [id,hour] of [["session-one",10],["session-two",11]] as const) {
        const c = command("create_session", id, 0, { taskId: "domain-task", timing: timing(hour) });
        const res = await request("/v2/sync/push", c); equal(res.status, 200);
        equal(res.body.canonicalChanges.length, 2);
        equal(res.body.canonicalChanges[1].record.due, { kind: "date", date: "2027-02-01" });
        equal((await request("/v2/sync/push", c)).body, res.body);
      }
      equal((await request("/v2/tasks/domain-task/sessions?workspaceId=workspace-a")).body.items.length, 2);
      const edited = await request("/v2/sync/push", command("update_session", "session-one", 1, { timing: timing(12) }));
      equal(edited.status, 200); equal(edited.body.canonicalChanges[1].record.revision, 4);
      equal(edited.body.canonicalChanges[1].record.due, { kind: "date", date: "2027-02-01" });
      equal((await request("/v2/sessions/session-one?workspaceId=workspace-a", undefined, "other")).status, 403);
      equal((await request("/v2/sync/push", command("update_session", "session-one", 1, { timing: timing(13) }))).status, 409);
    });
    await t.step("mixed stable snapshot pagination and coverage-bound cursor", async () => {
      const types = "task,project,work_session";
      let path = "/v2/snapshot?workspaceId=workspace-a&entityTypes=" + types + "&limit=1";
      const records: ObjectValue[] = []; let resume: string | null = null; let snapshot: string | undefined; let pages = 0;
      for (;;) {
        const page = await request(path); equal(page.status,200); equal(page.body.coverage.entityTypes,["project","task","work_session"]);
        snapshot ??= page.body.snapshotId; equal(page.body.snapshotId,snapshot); records.push(...page.body.records);
        if (++pages === 1) equal((await request("/v2/sync/push", command("create_task", "later-task", 0, { title: "After cutoff", projectId: "project-a" }))).status,200);
        if (!page.body.nextPageToken) { resume=page.body.resumeCursor; break; }
        path="/v2/snapshot?workspaceId=workspace-a&entityTypes="+types+"&limit=1&pageToken="+encodeURIComponent(page.body.nextPageToken);
      }
      assert(records.some(r=>r.id==="domain-project"));assert(records.some(r=>r.id==="domain-task"));assert(records.some(r=>r.id==="session-one"));assert(!records.some(r=>r.id==="later-task"));
      const feed=await request("/v2/changes?workspaceId=workspace-a&entityTypes="+types+"&cursor="+encodeURIComponent(resume!));
      equal(feed.status,200);equal(feed.body.changes.map((c: ObjectValue)=>c.entityId),["later-task"]);
      const taskCursor=await createSignedCursor(ownerScope,0);
      equal((await request("/v2/changes?workspaceId=workspace-a&entityTypes="+types+"&cursor="+encodeURIComponent(taskCursor))).status,410);
    });
    await t.step("versioned project planning preserves old readers, historical events and credit", async () => {
      const path = "/v2/sync/push";
      const snapshot = "/v2/snapshot?workspaceId=workspace-a&entityTypes=task,project,work_session";
      const feed = "/v2/changes?workspaceId=workspace-a&entityTypes=task,project,work_session&cursor=";
      const read = (url: string, version = "1") => request(url, undefined, "owner", "GET", version);
      const push = (body: ObjectValue) => request(path, body, "owner", "POST", "1");
      const record = (reply: Awaited<ReturnType<typeof push>>) => {
        equal(reply.status, 200);
        return reply.body.canonicalChanges[0].record;
      };
      const id = "planning-ticket", project = "planning-project";
      equal((await request(path, command("create_project", project, 0, { title: "Research", notesMarkdown: "Original notes" }))).status, 200);
      const initial = command("create_task", id, 0, { title: "Map", projectId: project, estimateSeconds: 5400 });
      const first = await request(path, initial); assert(!Object.hasOwn(record(first), "planning"));
      const legacySnapshot = await request(snapshot);
      equal(legacySnapshot.status, 200);
      const v1 = await read(snapshot);
      equal(v1.version, "1");
      equal(v1.body.records.find((row: ObjectValue) => row.id === id).planning,
        { version: 1, state: "todo", remainingSeconds: 5400, creditSeconds: null, creditBasis: "none" });
      equal((await read(feed + encodeURIComponent(legacySnapshot.body.resumeCursor))).status, 410);
      equal((await request(feed + encodeURIComponent(v1.body.resumeCursor))).status, 410);
      equal((await read(snapshot, "2")).status, 400);
      equal((await request(snapshot, undefined, "connector", "GET", "1")).status, 403);
      const page = await read(snapshot + "&limit=1");
      assert(page.body.nextPageToken);
      equal((await request(snapshot + "&pageToken=" + encodeURIComponent(page.body.nextPageToken))).status, 410);

      const dates = { version: 1, startDate: "2026-12-14", targetDate: "2026-12-16" };
      const setDates = command("update_project", project, 1, { planning: dates });
      equal((await request(path, setDates)).status, 400);
      equal((await push(command("update_project", project, 1,
        { planning: { ...dates, targetDate: "2026-02-30" } }, "invalid-date"))).status, 400);
      const updated = record(await push(setDates));
      equal(updated.planning, dates);
      equal(updated.notesMarkdown, "Original notes");
      equal(record(await push(setDates)), updated);
      const planned = { version: 1, state: "in_progress", remainingSeconds: 3600, creditSeconds: null, creditBasis: "none" };
      equal(record(await push(command("update_task", id, 1, { planning: planned }))).planning, planned);
      const complete = command("complete_task", id, 2);
      assert(!Object.hasOwn(record(await request(path, complete)), "planning"));
      const captured = { ...planned, state: "completed", creditBasis: "estimate", creditSeconds: 5400 };
      equal(record(await push(complete)).planning, captured);
      const corrected = { ...captured, creditSeconds: 4500, creditBasis: "manual" };
      equal(record(await push(command("update_task", id, 3,
        { planning: corrected }, "correct-planning-credit"))).planning, corrected);
      equal((await push(command("update_task", id, 3, { planning: corrected }, "stale-planning-credit"))).status, 409);
      equal(record(await push(command("reopen_task", id, 4))).planning, { ...corrected, state: "todo" });
      equal(record(await push(command("complete_task", id, 5, undefined, "finish-again"))).planning, corrected);
      equal(record(await push(complete)).planning, captured);
      const legacyTitle = command("update_task", id, 6, { title: "Map revised" }, "rename-from-legacy");
      assert(!Object.hasOwn(record(await request(path, legacyTitle)), "planning"));
      equal(record(await push(legacyTitle)).planning, corrected);
      const stream = await read(feed + encodeURIComponent(v1.body.resumeCursor));
      equal(stream.status, 200);
      const events = stream.body.changes.filter((event: ObjectValue) => event.entityId === id);
      equal(events.map((event: { record: ObjectValue }) => event.record.planning),
        [planned, captured, corrected, { ...corrected, state: "todo" }, corrected, corrected]);
    });
    await t.step("tombstone, restore and lifetime identity are canonical",async()=>{
      const deleted=await request("/v2/sync/push",command("delete_session","session-one",2));equal(deleted.status,200);
      equal(deleted.body.canonicalChanges[0].kind,"tombstone");
      const restored=await request("/v2/sync/push",command("restore_session","session-one",3));equal(restored.status,200);
      equal(restored.body.canonicalChanges[0].record.deletedAt,null);
      equal((await request("/v2/sync/push",command("create_session","session-one",0,{taskId:"domain-task",timing:timing(10)},"reuse-identity"))).status,409);
      const preview=await request("/v2/projects/domain-project/deletion-preview?workspaceId=workspace-a");equal(preview.status,200);
      const del=await request("/v2/sync/push",command("delete_project","domain-project",1,{impactHash:preview.body.impactHash,taskDisposition:"move_to_inbox"}));equal(del.status,200);
      equal((await request("/v2/sync/push",command("restore_project","domain-project",2))).status,200);
    });
    await t.step("expanded feeds are owner-only and malformed domain writes are rejected", async () => {
      equal((await request("/v2/snapshot?workspaceId=workspace-a&entityTypes=task,project,work_session", undefined, "connector")).status, 403);
      for (const body of [null, [], 1, "invalid"]) {
        const response = await gateway(new Request("https://local.example.invalid/v2/projects", {
          method: "POST", headers: { authorization: "Bearer " + await token(), "Content-Type": "application/json" }, body: JSON.stringify(body),
        }));
        equal(response.status, 400);
      }
      equal((await request("/v2/sync/push", command("delete_task", "domain-task", 6))).status, 400);
    });
    if ((await Deno.permissions.query({ name: "env", variable: "NEXT_NATIVE_TITLE_REPLAY" })).state === "granted" && Deno.env.get("NEXT_NATIVE_TITLE_REPLAY") === "1") {
      await t.step("two Swift SQLite clients converge through project and session lifecycle", async () => {
        await resetDatabase();
        const bearer = await token();
        const types = ["project", "task", "work_session"];
        const expired = await createSignedCursor(cursorScope({ subjectUserId: USER, workspaceId: "workspace-a", connectionId: null,
          grantVersion: null, projectScope: { allOwned: true, includeInbox: true, projectIds: [] } }, types), 0, "2020-01-01T00:00:00.000Z");
        const requests: string[] = [], replies: string[] = [];
        const offline: string[] = [];
        let rejectedProject: string | undefined;
        const server = Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, async (request) => {
          if (new URL(request.url).pathname !== "/v2/sync/push") return await gateway(request);
          const bytes = await request.clone().text();
          const { action, entityId, mutationId } = JSON.parse(bytes);
          if (entityId.startsWith("offline-") && action.startsWith("create_")) offline.push(entityId);
          if (entityId === "offline-project" && action === "create_project") {
            if (!rejectedProject) {
              rejectedProject = bytes;
              return Response.json({ code: "permission_denied" }, { status: 403 });
            }
            equal(bytes, rejectedProject);
          }
          if (mutationId !== "live-create_session-live-one-0") return await gateway(request);
          requests.push(bytes);
          const response = await gateway(request);
          if (response.status === 200) {
            replies.push(await response.clone().text());
            if (replies.length === 1) return new Response("synthetic lost committed reply", { status: 503 });
          }
          return response;
        });
        try {
          const result = await new Deno.Command("swift", {
            args: ["test", "--package-path", "../../Next/NextStorage", "--scratch-path", "/private/tmp/nx066-storage-build", "--filter", "projectsAndSessionsConvergeWithPostgres"],
            env: { NEXT_DOMAIN_SYNC_URL: "http://127.0.0.1:" + server.addr.port, NEXT_DOMAIN_SYNC_TOKEN: bearer, NEXT_DOMAIN_SYNC_EXPIRED_CURSOR: expired },
            stdout: "piped", stderr: "piped",
          }).output();
          const output = new TextDecoder().decode(result.stdout) + new TextDecoder().decode(result.stderr);
          assert(result.success && output.includes("projectsAndSessionsConvergeWithPostgres() passed"), output);
          equal(offline, ["offline-project", "offline-errand", "offline-project", "offline-map", "offline-block"]);
          equal(requests.length, 2); equal(requests[0], requests[1]); equal(JSON.parse(replies[0]), JSON.parse(replies[1]));
        } finally { await server.shutdown(); }
      });
      await resetDatabase();
      await request("/v2/sync/push", command("create_task", "domain-task", 0, { title: "Task" }));
    }
    await t.step("a previously unresolved imported session can be resolved in place", async () => {
      await resetDatabase();
      await admin`UPDATE next_private.work_sessions SET timing_kind='legacy_local_unresolved',start_at=NULL,end_at=NULL,
        time_zone_id=NULL,local_date='2027-01-15',start_minute=600,end_minute=630
        WHERE workspace_id='workspace-a' AND id='session-a'`;
      const fixed = await request("/v2/sync/push", command("update_session", "session-a", 1, { timing: timing(10) }));
      equal(fixed.status, 200);
      equal(fixed.body.canonicalChanges.length, 2);
      equal(fixed.body.canonicalChanges.find((event: ObjectValue) => event.entityId === "session-a").record.timing.kind, "resolved");
      const [row] = await admin`SELECT task_id,local_date,start_minute,end_minute FROM next_private.work_sessions
        WHERE workspace_id='workspace-a' AND id='session-a'`;
      equal(row, {task_id: "task-a", local_date: null, start_minute: null, end_minute: null});
    });
    await t.step("five snapshot starts per workspace across formats, pagination remains available", async () => {
      await resetDatabase();
      const taskPath = "/v2/snapshot?workspaceId=workspace-a&limit=1";
      const mixedPath = taskPath + "&entityTypes=task,project,work_session";
      const first = await request(mixedPath);
      equal(first.status, 200);
      assert(first.body.nextPageToken);
      for (const path of [taskPath, mixedPath, taskPath]) equal((await request(path)).status, 200);
      const race = await Promise.all([request(taskPath), request(mixedPath)]);
      equal(race.map((reply) => reply.status).sort(), [200, 429]);
      equal((await request(mixedPath + "&pageToken=" + encodeURIComponent(first.body.nextPageToken))).status, 200);
      equal((await request(taskPath)).status, 429);
      equal(Number((await admin`SELECT count(*) AS n FROM next_private.snapshot_leases WHERE workspace_id='workspace-a'`)[0].n), 5);
      await admin`UPDATE next_private.snapshot_leases SET created_at=created_at-interval '25 hours',
        expires_at=expires_at-interval '25 hours' WHERE workspace_id='workspace-a'`;
      equal((await request(taskPath)).status, 200);
    });
    await t.step("invalid intervals and revoked grant fail before any effects",async()=>{
      const bad=command("create_session","bad-session",0,{taskId:"domain-task",timing:{...timing(10),endAt:"2027-01-15T09:00:00Z"}});
      equal((await request("/v2/sync/push",bad)).status,400);
      equal(Number((await admin`SELECT count(*)::int count FROM next_private.entities WHERE id='bad-session'`)[0].count),0);
      await admin`DELETE FROM auth.sessions WHERE id=${SESSION}`;
      equal((await request("/v2/projects?workspaceId=workspace-a")).status,401);
    });
  } finally { for(const pool of pools) await pool.end(); await admin.end(); }
});
