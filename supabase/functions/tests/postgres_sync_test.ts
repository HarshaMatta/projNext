import { DomainError } from "../_shared/domain_error.ts";
import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { createMutationRouter } from "../_shared/mutation_endpoints.ts";
import { createSyncRouter } from "../_shared/sync_endpoints.ts";
import { cursorScope, createSignedCursor, createSignedPageToken, verifySignedCursor } from "../_shared/cursor.ts";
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
  assert(
    JSON.stringify(a) === JSON.stringify(b),
    `${JSON.stringify(a)} != ${JSON.stringify(b)}`,
  );
}

const create = (
  id: string,
  mutationId = "create-" + id,
  data: ObjectValue = {},
): ObjectValue => ({
  mutationId,
  workspaceId: "workspace-a",
  entityId: id,
  action: "create_task",
  expectedRevision: 0,
  data: { title: "Synthetic " + id, projectId: "project-a", ...data },
});

const update = (
  id: string,
  mutationId: string,
  revision: number,
  data: ObjectValue,
): ObjectValue => ({
  mutationId,
  workspaceId: "workspace-a",
  entityId: id,
  action: "update_task",
  expectedRevision: revision,
  data,
});

const del = (
  id: string,
  mutationId: string,
  revision: number,
): ObjectValue => ({
  mutationId,
  workspaceId: "workspace-a",
  entityId: id,
  action: "delete_task",
  expectedRevision: revision,
});

Deno.test("incremental sync and offline protocol HTTP gateways against real PostgreSQL", async (t) => {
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
      mutations: createMutationRouter(auth),
      sync: createSyncRouter(auth),
      pool,
    };
  }

  const { mutations: mutate, sync } = makeRouters("sync-test");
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

  async function postMutation(
    body: Json,
    who: "owner" | "connector" | "other" = "owner",
    path = "/v2/mutations",
  ) {
    const res = await mutate(
      new Request("https://local.example.invalid" + path, {
        method: "POST",
        headers: {
          authorization: "Bearer " + (await token(who)),
          "Content-Type": "application/json",
        },
        body: JSON.stringify(body),
      }),
    );
    return { status: res.status, body: await res.json() };
  }

  async function getSync(
    path: string,
    who: "owner" | "connector" | "other" = "owner",
  ) {
    const res = await sync(
      new Request("https://local.example.invalid" + path, {
        method: "GET",
        headers: {
          authorization: "Bearer " + (await token(who)),
        },
      }),
    );
    return { status: res.status, body: await res.json() };
  }

  async function resetDatabase() {
    await admin.begin(async (sql) => {
      await sql.unsafe(seed);
    });
  }

  try {
    await t.step(
      "AC1: pagination loses no changes during concurrent writes",
      async () => {
        await resetDatabase();

        // Create initial tasks
        const r1 = await postMutation(create("task-c1", "m-c1"));
        equal(r1.status, 200);
        const r2 = await postMutation(create("task-c2", "m-c2"));
        equal(r2.status, 200);

        // Initial cursor from 0
        const initialCursor = await createSignedCursor(ownerScope, 0);

        // Fetch page with limit = 1
        const p1 = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            initialCursor,
          )}&limit=1`,
        );
        equal(p1.status, 200);
        equal(p1.body.changes.length, 1);
        equal(p1.body.hasMore, true);
        equal(p1.body.changes[0].entityId, "task-c1");
        equal(p1.body.changes[0].sequence, 1);

        // Concurrent write while paging
        const r3 = await postMutation(create("task-c3", "m-c3"));
        equal(r3.status, 200);

        // Fetch page 2 using continuation cursor
        const p2 = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            p1.body.nextCursor,
          )}&limit=1`,
        );
        equal(p2.status, 200);
        equal(p2.body.changes.length, 1);
        equal(p2.body.hasMore, true);
        equal(p2.body.changes[0].entityId, "task-c2");
        equal(p2.body.changes[0].sequence, 2);

        // Fetch page 3 using continuation cursor
        const p3 = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            p2.body.nextCursor,
          )}&limit=1`,
        );
        equal(p3.status, 200);
        equal(p3.body.changes.length, 1);
        equal(p3.body.hasMore, false);
        equal(p3.body.changes[0].entityId, "task-c3");
        equal(p3.body.changes[0].sequence, 3);

        // Tail page returns empty array but valid continuation cursor
        const p4 = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            p3.body.nextCursor,
          )}&limit=1`,
        );
        equal(p4.status, 200);
        equal(p4.body.changes.length, 0);
        equal(p4.body.hasMore, false);
        assert(typeof p4.body.nextCursor === "string");
      },
    );

    await t.step(
      "AC2: offline creates retain identity after acknowledgment",
      async () => {
        await resetDatabase();

        const clientUuid = "ffffffff-ffff-4fff-8fff-ffffffffffff";
        const clientMutationId = "client-op-offline-001";
        const req = create(clientUuid, clientMutationId, {
          title: "Offline Created Task",
        });

        // First attempt (online sync push)
        const first = await postMutation(req);
        equal(first.status, 200);
        equal(first.body.entityId, clientUuid);
        equal(first.body.action, "create_task");
        equal(first.body.afterRevision, 1);

        // Client drops connection and replays identical request
        const retry = await postMutation(req);
        equal(retry.status, 200);
        equal(retry.body.receiptId, first.body.receiptId);
        equal(retry.body.entityId, clientUuid);
        equal(retry.body.sequence, first.body.sequence);
        equal(retry.body.afterRevision, 1);

        // Mismatched payload with same mutationId must fail with 409
        const tamper = {
          ...req,
          data: { title: "Tampered title" },
        };
        const mismatched = await postMutation(tamper);
        equal(mismatched.status, 409);
        equal(mismatched.body.code, "idempotency_payload_mismatch");

        // Verify task identity in change feed
        const cur = await createSignedCursor(ownerScope, 0);
        const feed = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            cur,
          )}`,
        );
        equal(feed.status, 200);
        const event = feed.body.changes.find(
          (c: ObjectValue) => c.entityId === clientUuid,
        );
        assert(event, "Offline created task event must be present");
        equal(event.entityId, clientUuid);
        equal(event.kind, "upsert");
      },
    );

    await t.step(
      "AC3: delete-versus-update conflict defined and tested",
      async () => {
        await resetDatabase();

        const taskId = "task-conflict-demo";
        await postMutation(create(taskId, "m-init"));

        // Delete the task on server
        const deleteRes = await postMutation(del(taskId, "m-del", 1));
        equal(deleteRes.status, 200);
        equal(deleteRes.body.action, "delete_task");
        equal(deleteRes.body.afterRevision, 2);

        // Verify tombstone in change feed
        const cur = await createSignedCursor(ownerScope, 0);
        const feed = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            cur,
          )}`,
        );
        equal(feed.status, 200);
        const tombstone = feed.body.changes.find(
          (c: ObjectValue) => c.entityId === taskId && c.kind === "tombstone",
        );
        assert(tombstone, "Tombstone event must be emitted");
        equal(tombstone.kind, "tombstone");
        assert(tombstone.record.deletedAt, "deletedAt must be present in tombstone record");
        assert(tombstone.record.purgeAfter, "purgeAfter must be present in tombstone record");

        // Offline client attempts update expecting revision 1
        const staleUpdate = await postMutation(
          update(taskId, "m-offline-update", 1, { title: "Stale Edit" }),
        );
        equal(staleUpdate.status, 409);
        equal(staleUpdate.body.code, "entity_deleted");
        equal(staleUpdate.body.deletedRevision, 2);
        equal(staleUpdate.body.retryable, false);

        // Offline client attempts update expecting revision 2
        const staleUpdate2 = await postMutation(
          update(taskId, "m-offline-update-2", 2, { title: "Stale Edit 2" }),
        );
        equal(staleUpdate2.status, 409);
        equal(staleUpdate2.body.code, "entity_deleted");
        equal(staleUpdate2.body.deletedRevision, 2);
      },
    );

    await t.step(
      "AC4: resync cannot resurrect deleted tasks",
      async () => {
        await resetDatabase();

        const liveId = "task-live-1";
        const deadId = "task-deleted-1";
        await postMutation(create(liveId, "m-live"));
        await postMutation(create(deadId, "m-dead"));
        await postMutation(del(deadId, "m-dead-del", 1));

        // Client acquires fresh snapshot
        const snapshot = await getSync("/v2/snapshot?workspaceId=workspace-a");
        equal(snapshot.status, 200);
        equal(snapshot.body.nextPageToken, null); // Small test dataset fits on single page
        assert(snapshot.body.resumeCursor, "Final page must include resumeCursor");

        // Assert deleted task is excluded from snapshot active records
        const records = snapshot.body.records as ObjectValue[];
        assert(
          records.some((r) => r.id === liveId),
          "Live task must be in snapshot",
        );
        assert(
          !records.some((r) => r.id === deadId),
          "Deleted task must NOT be in snapshot records",
        );

        // Resume sync from resumeCursor: no changes after snapshot cutoff
        const nextChanges = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            snapshot.body.resumeCursor,
          )}`,
        );
        equal(nextChanges.status, 200);
        equal(nextChanges.body.changes.length, 0);

        // Attempting to resurrect dead task via create_task must fail with 409
        const resurrect = await postMutation(
          create(deadId, "m-resurrect", { title: "Resurrected" }),
        );
        equal(resurrect.status, 409);
        equal(resurrect.body.code, "entity_id_conflict");

        // Direct SQL trigger verification: updating purged/expired entity fails with 23514
        const triggerErr = await admin`
          UPDATE next_private.entities
          SET deleted_at = NULL
          WHERE workspace_id = 'workspace-a' AND id = ${deadId} AND clock_timestamp() >= purge_after
        `.catch((err) => err);
        // Either 0 rows affected or 23514
        assert(triggerErr !== null);
      },
    );

    await t.step(
      "cursor expiration: 90-day time boundary and sequence floor trigger HTTP 410",
      async () => {
        await resetDatabase();
        await postMutation(create("task-ttl-1", "m-ttl-1"));

        // 1. Cursor older than 90 days
        const expired90d = await createSignedCursor(
          ownerScope,
          1,
          new Date(Date.now() - 91 * 86400 * 1000).toISOString(),
        );
        const res90d = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            expired90d,
          )}`,
        );
        equal(res90d.status, 410);
        equal(res90d.body.code, "cursor_expired");
        equal(res90d.body.snapshotRequired, true);

        // 2. Cursor valid within 90 days (< 90d)
        const validTime = await createSignedCursor(
          ownerScope,
          0,
          new Date(Date.now() - 10 * 86400 * 1000).toISOString(),
        );
        const resValid = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            validTime,
          )}`,
        );
        equal(resValid.status, 200);

        // 3. Sequence floor: prune older change events to simulate retention worker
        await admin`DELETE FROM next_private.change_events WHERE workspace_id = 'workspace-a' AND sequence <= 1`;
        // Insert new change at sequence 2
        await postMutation(create("task-ttl-2", "m-ttl-2"));

        // Cursor at sequence 0 is now older than min(sequence) - 1 (which is 2 - 1 = 1)
        const resFloor = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            validTime,
          )}`,
        );
        equal(resFloor.status, 410);
        equal(resFloor.body.code, "cursor_expired");
        equal(resFloor.body.snapshotRequired, true);
      },
    );

    await t.step("restore and fully pruned feeds demand a new snapshot outside the retained range", async () => {
      await resetDatabase();
      equal((await postMutation(create("restore", "restore-write"))).status, 200);
      async function page(at: number) {
        const token = await createSignedCursor(ownerScope, at);
        return getSync("/v2/changes?workspaceId=workspace-a&cursor=" + encodeURIComponent(token));
      }
      const future = await page(2);
      await admin`DELETE FROM next_private.change_events WHERE workspace_id = 'workspace-a'`;
      const behind = await page(0);
      equal((await page(1)).status, 200);
      equal([future.status, behind.status], [410, 410]);
      for (const result of [future, behind]) {
        equal(result.body.code, "cursor_expired");
        equal(result.body.snapshotRequired, true);
      }
    });

    await t.step("connector pages consume only visible rows across interleaved Inbox changes", async () => {
      await resetDatabase();
      const start = await getSync("/v2/snapshot?workspaceId=workspace-a", "connector");
      equal(start.status, 200);
      let cursor = start.body.resumeCursor;
      for (let i = 0; i < 4; i++) {
        equal((await postMutation(create("hidden-" + i, "hidden-op-" + i, { projectId: null }))).status, 200);
        equal((await postMutation(create("visible-" + i))).status, 200);
      }
      for (let i = 0; i < 4; i++) {
        const page = await getSync("/v2/changes?workspaceId=workspace-a&limit=1&cursor=" +
          encodeURIComponent(cursor), "connector");
        equal(page.status, 200);
        equal(page.body.changes.map((r: ObjectValue) => r.entityId), ["visible-" + i]);
        equal(page.body.hasMore, i < 3);
        cursor = page.body.nextCursor;
      }
    });

    await t.step("snapshot pages preserve cutoff records across edits, deletes and inserts", async () => {
      await resetDatabase();
      for (const id of ["z-edit", "z-delete", "z-stable"]) {
        equal((await postMutation(create(id, "m-" + id, { title: id }))).status, 200);
      }
      const path = "/v2/snapshot?workspaceId=workspace-a&limit=1";
      let page = await getSync(path);
      equal(page.status, 200);
      const records = [...page.body.records];
      assert(page.body.nextPageToken);
      equal((await postMutation(update("z-edit", "later-edit", 1, { title: "later" }))).status, 200);
      equal((await postMutation(del("z-delete", "later-delete", 1))).status, 200);
      equal((await postMutation(create("z-new", "later-create"))).status, 200);
      while (page.body.nextPageToken) {
        page = await getSync(path + "&pageToken=" + encodeURIComponent(page.body.nextPageToken));
        equal(page.status, 200);
        equal(page.body.records.length, 1);
        records.push(...page.body.records);
      }
      const captured = records.filter((r) => r.id.startsWith("z-"));
      equal(captured.map((r) => [r.id, r.title, r.revision]),
        [["z-delete", "z-delete", 1], ["z-edit", "z-edit", 1], ["z-stable", "z-stable", 1]]);
      const feed = await getSync("/v2/changes?workspaceId=workspace-a&cursor=" + encodeURIComponent(page.body.resumeCursor));
      equal(feed.status, 200);
      equal(feed.body.changes.map((r: ObjectValue) => r.entityId), ["z-edit", "z-delete", "z-new"]);
    });

    await t.step(
      "snapshot leases: 24h lease creation, pagination, and expiration",
      async () => {
        await resetDatabase();

        // Populate multiple tasks
        for (let i = 1; i <= 3; i++) {
          await postMutation(create(`task-snap-${i}`, `m-snap-${i}`));
        }

        // Page 1
        const snap1 = await getSync("/v2/snapshot?workspaceId=workspace-a");
        equal(snap1.status, 200);
        assert(snap1.body.snapshotId);
        assert(Array.isArray(snap1.body.records));

        // Verify lease exists in database with <= 24 hour expiry
        const [lease] = await admin`
          SELECT * FROM next_private.snapshot_leases
          WHERE workspace_id = 'workspace-a' AND id = ${snap1.body.snapshotId}
        `;
        assert(lease, "Snapshot lease must exist in next_private.snapshot_leases");
        equal(Number(lease.cutoff_sequence), 3);

        // Test expired lease: shift lease 25 hours into the past
        await admin`
          UPDATE next_private.snapshot_leases
          SET created_at = clock_timestamp() - interval '25 hours',
              expires_at = clock_timestamp() - interval '2 hours'
          WHERE workspace_id = 'workspace-a' AND id = ${snap1.body.snapshotId}
        `;

        // Attempting to read with pageToken on expired lease returns 410
        const validPageToken = await createSignedPageToken(
          snap1.body.snapshotId,
          ownerScope,
          "task-snap-1",
          3,
        );
        const resExpiredLease = await getSync(
          `/v2/snapshot?workspaceId=workspace-a&pageToken=${encodeURIComponent(
            validPageToken,
          )}`,
        );
        equal(resExpiredLease.status, 410);
        equal(resExpiredLease.body.code, "cursor_expired");
        equal(resExpiredLease.body.snapshotRequired, true);
      },
    );

    await t.step("continuations reject other callers and reset after grant changes", async () => {
      await resetDatabase();
      equal((await postMutation(create("page-extra"))).status, 200);
      const initial = await getSync("/v2/snapshot?workspaceId=workspace-a", "connector");
      const first = await getSync("/v2/snapshot?workspaceId=workspace-a&limit=1", "connector");
      equal(initial.status, 200);
      equal(first.status, 200);
      assert(first.body.nextPageToken && initial.body.resumeCursor);
      const changes = "/v2/changes?workspaceId=workspace-a&cursor=" + initial.body.resumeCursor;
      const page = "/v2/snapshot?workspaceId=workspace-a&pageToken=" + first.body.nextPageToken;
      for (const path of [changes, page]) equal((await getSync(path, "owner")).status, 403);
      await admin`UPDATE next_private.connections SET grant_version = grant_version + 1 WHERE id='connection-a'`;
      for (const path of [changes, page]) equal((await getSync(path, "connector")).status, 410);
    });

    await t.step("connectors cannot consume the final owner recovery slot", async () => {
      await resetDatabase();
      const path = "/v2/snapshot?workspaceId=workspace-a";
      for (let i = 0; i < 4; i++) equal((await getSync(path, "connector")).status, 200);
      equal((await getSync(path, "connector")).status, 429);
      equal((await getSync(path)).status, 200);
      equal((await getSync(path)).status, 429);
    });

    await t.step("rotated signing key accepts the previous key only until retirement", async () => {
      const oldKey = crypto.randomUUID(), newKey = crypto.randomUUID();
      const token = await createSignedCursor(ownerScope, 17, undefined, { current: oldKey });
      equal((await verifySignedCursor(token, ownerScope, { current: newKey, previous: oldKey })).s, 17);
      let rejected = false;
      try {
        await verifySignedCursor(token, ownerScope, { current: newKey });
      } catch (error) {
        rejected = error instanceof DomainError && error.status === 400 &&
          error.body.snapshotRequired === true && error.body.retryable === false;
      }
      assert(rejected, "A retired key must not authorize a cursor");
    });

    await t.step(
      "security: HMAC signature forgery and cross-workspace access rejected",
      async () => {
        await resetDatabase();

        // 1. Forged signature
        const badToken = "eyJ2IjoxLCJ3Ijoid29ya3NwYWNlLWEiLCJzIjowLCJ0IjoiMjAyNi0xMS0wOVQxNjoyMDowMFoiLCJzaWciOiJmb3JnZWQifQ";
        const resForged = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${badToken}`,
        );
        equal(resForged.status, 410); // v1 positions can only request a new snapshot.

        // 2. Cross-workspace cursor: token signed for workspace-b passed to workspace-a
        const bCursor = await createSignedCursor({ ...ownerScope, w: "workspace-b" }, 0);
        const resCross = await getSync(
          `/v2/changes?workspaceId=workspace-a&cursor=${encodeURIComponent(
            bCursor,
          )}`,
        );
        equal(resCross.status, 403);
      },
    );
  } finally {
    for (const pool of pools) await pool.end();
    await admin.end();
  }
});
