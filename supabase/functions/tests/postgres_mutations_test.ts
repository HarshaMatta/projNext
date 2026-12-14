import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { createMutationRouter } from "../_shared/mutation_endpoints.ts";
import {
  type Json,
  type ObjectValue,
  payloadHash,
} from "../_shared/mutation_json.ts";
import {
  PostgresAuthStore,
  type TransactionQuery,
} from "../_shared/postgres_auth.ts";

const USER = "11111111-1111-4111-8111-111111111111";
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
function barrier() {
  let release!: () => void;
  const promise = new Promise<void>((resolve) => release = resolve);
  return { promise, release };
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

Deno.test("transactional mutation HTTP gateway against real PostgreSQL", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/check_next_v2_auth.py --mutations with the disposable database",
  );
  const admin = postgres(url, {
    max: 5,
    onnotice: () => {},
    connection: { application_name: "mutation-admin" },
  });
  const pools: ReturnType<typeof postgres>[] = [];
  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({
    keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }],
  });
  function gateway(name: string) {
    const pool = postgres(url!, {
      username: "next_auth_test_login",
      max: 1,
      onnotice: () => {},
      connection: { application_name: name },
    });
    pools.push(pool);
    return createMutationRouter(
      createAuthenticator({
        issuer: ISSUER,
        audiences: ["authenticated"],
        keyResolver: resolver,
      }, new PostgresAuthStore(pool)),
    );
  }
  const app = gateway("mutation-main"), race = gateway("mutation-race");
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
      .setProtectedHeader({ alg: "ES256", kid: "local" }).sign(pair.privateKey);
  }
  async function send(
    body: Json | string,
    path = "/v2/mutations",
    who: "owner" | "connector" | "other" = "owner",
    handler = app,
    planId?: string,
    claims: Record<string, unknown> = {},
  ) {
    const response = await handler(
      new Request("https://local.example.invalid" + path, {
        method: path.endsWith("/protection") ? "PUT" : "POST",
        headers: {
          authorization: "Bearer " + await token(who, claims),
          "Content-Type": "application/json",
          ...(planId ? { "X-Effect-Plan-Id": planId } : {}),
        },
        body: typeof body === "string" ? body : JSON.stringify(body),
      }),
    );
    equal(response.headers.get("Cache-Control"), "no-store");
    return { status: response.status, body: await response.json() };
  }
  async function task(id: string) {
    const rows =
      await admin`SELECT t.*,e.revision,e.scope_inbox FROM next_private.tasks t
      JOIN next_private.entities e USING(workspace_id,id) WHERE t.workspace_id='workspace-a' AND t.id=${id}`;
    return rows[0];
  }
  async function counts() {
    const [row] = await admin`SELECT
      (SELECT count(*)::integer FROM next_private.entities) entities,
      (SELECT count(*)::integer FROM next_private.mutation_receipts) receipts,
      (SELECT count(*)::integer FROM next_private.change_events) changes,
      (SELECT count(*)::integer FROM next_private.task_history) history,
      (SELECT last_sequence::text FROM next_private.workspaces WHERE id='workspace-a') sequence`;
    return row;
  }
  async function prepare(
    id: string,
    effects: ObjectValue[],
    who: "owner" | "connector" = "owner",
  ) {
    return await send(
      {
        mutationId: "prepare-" + id,
        planId: id,
        workspaceId: "workspace-a",
        expectedRevision: 0,
        effects,
      },
      "/v2/effect-plans",
      who,
    );
  }
  async function decide(
    prepared: Awaited<ReturnType<typeof prepare>>,
    id: string,
    effects: ObjectValue[],
    decision = "accept",
    mutationId = "decide-" + id,
  ) {
    return await send({
      mutationId,
      planId: id,
      expectedRevision: prepared.body.creationReceipt.afterRevision,
      payloadSha256: await payloadHash(effects),
      decision,
    }, `/v2/proposals/${prepared.body.proposalId}/decision`);
  }
  async function step(name: string, body: () => Promise<void>) {
    const passed = await t.step(name, async () => {
      await admin.begin(async (sql) => {
        await sql.unsafe(seed);
      });
      await body();
      for (const pool of pools) {
        const [state] =
          await pool`SELECT current_user,current_setting('role') role,
          current_setting('next.workspace',true) workspace,current_setting('next.subject',true) subject`;
        equal(state.current_user, "next_auth_test_login");
        equal(state.role, "none");
        assert(
          !state.workspace && !state.subject,
          "Pooled identity context leaked",
        );
      }
    });
    assert(passed, "Failed mutation scenario: " + name);
  }
  async function purgeReviewMetadata(ids: string[]) {
    await admin.begin(async (raw) => {
      const sql = raw as TransactionQuery;
      await sql`UPDATE next_private.entities SET revision=revision+1,updated_at=now(),
        deleted_at=now()-interval '31 days',purge_after=now()-interval '1 day',purged_at=now()
        WHERE workspace_id='workspace-a' AND id=ANY(${sql.array(ids)}::text[])`;
      await sql`DELETE FROM next_private.proposals WHERE workspace_id='workspace-a' AND id=ANY(${
        sql.array(ids)
      }::text[])`;
      await sql`DELETE FROM next_private.effect_plans WHERE workspace_id='workspace-a' AND id=ANY(${
        sql.array(ids)
      }::text[])`;
    });
  }
  async function blocked(name: string) {
    const end = Date.now() + 4000;
    while (Date.now() < end) {
      const rows =
        await admin`SELECT pid FROM pg_stat_activity WHERE application_name=${name} AND cardinality(pg_blocking_pids(pid))>0`;
      if (rows.length) return;
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    throw new Error("Expected deterministic lock barrier for " + name);
  }
  async function raceUnderLock(
    first: () => ReturnType<typeof send>,
    second: () => ReturnType<typeof send>,
  ) {
    const locked = barrier(), release = barrier();
    const holder = admin.begin(async (raw) => {
      const sql = raw as TransactionQuery;
      await sql`SELECT id FROM next_private.workspaces WHERE id='workspace-a' FOR UPDATE`;
      locked.release();
      await release.promise;
    });
    await locked.promise;
    const a = first(), b = second();
    try {
      await Promise.all([blocked("mutation-main"), blocked("mutation-race")]);
    } finally {
      release.release();
    }
    await holder;
    return await Promise.all([a, b]);
  }
  try {
    await step(
      "same request replays original receipt and task ID without additional writes",
      async () => {
        const command = create("one", "retry-one", { title: "Café 😀" });
        const first = await send(command);
        equal(first.status, 200);
        const before = await counts();
        // Simulates response loss: caller discards the response and resubmits exact logical input.
        const repeated = await send(command);
        equal(repeated, first);
        equal(await counts(), before);
        // Reverse root ordering without dropping nested data keys.
        const reordered = JSON.stringify(
          Object.fromEntries(Object.entries(command).reverse()),
        );
        equal(await send(reordered), first);
        const stored = await task("one");
        equal(stored.title, "Café 😀");
        equal(stored.revision, "1");
        assert(
          first.body.receiptId && first.body.changeId &&
            first.body.payloadSha256,
        );
      },
    );
    await step(
      "same key with changed payload or operation conflicts and omitted differs from null",
      async () => {
        const command = create("one", "key");
        equal((await send(command)).status, 200);
        const before = await counts();
        const changed = await send(create("two", "key"));
        equal(changed.status, 409);
        equal(changed.body.code, "idempotency_payload_mismatch");
        const omitted = await send(create("one", "key", { due: null }));
        equal(omitted.status, 409);
        equal(await counts(), before);
        assert(!await task("two"));
      },
    );
    await step(
      "patch omission preserves values, explicit null clears, and completion is authoritative",
      async () => {
        await send(
          create("one", "create-one", {
            due: { kind: "date", date: "2026-11-06" },
            priority: "P2",
          }),
        );
        equal(
          (await send(update("one", "rename", 1, { title: "Renamed" }))).status,
          200,
        );
        let state = await task("one");
        equal(state.due_kind, "date");
        equal(state.priority, "P2");
        equal(
          (await send(
            update("one", "clear", 2, { due: null, priority: null, tags: [] }),
          )).status,
          200,
        );
        state = await task("one");
        equal(state.due_kind, null);
        equal(state.priority, null);
        const complete: ObjectValue = {
          mutationId: "complete",
          workspaceId: "workspace-a",
          entityId: "one",
          action: "complete_task",
          expectedRevision: 3,
        };
        const receipt = await send(complete);
        equal(receipt.status, 200);
        state = await task("one");
        equal(state.status, "completed");
        assert(state.completed_at);
        const completedAt = state.completed_at;
        equal(await send(complete), receipt);
        equal((await task("one")).completed_at, completedAt);
        equal(
          (await send({
            ...complete,
            mutationId: "complete-again",
            expectedRevision: 4,
          })).status,
          200,
        );
        equal((await task("one")).completed_at, completedAt);
        equal(
          (await send({
            ...complete,
            mutationId: "reopen",
            expectedRevision: 5,
            action: "reopen_task",
          })).status,
          200,
        );
        state = await task("one");
        equal(state.status, "open");
        equal(state.completed_at, null);
      },
    );
    await step(
      "two concurrent expected-version writers produce one success and one structured conflict",
      async () => {
        const results = await raceUnderLock(
          () => send(update("task-a", "race-a", 1, { title: "A" })),
          () =>
            send(
              update("task-a", "race-b", 1, { title: "B" }),
              "/v2/mutations",
              "owner",
              race,
            ),
        );
        equal(results.map((r) => r.status).sort(), [200, 409]);
        const failure = results.find((r) => r.status === 409)!;
        equal(failure.body.code, "revision_conflict");
        equal(failure.body.currentRevision, 2);
        equal((await counts()).receipts, 1);
        equal((await counts()).changes, 1);
      },
    );
    await step(
      "concurrent identical creates yield one receipt, event and stable ID",
      async () => {
        const command = create("concurrent");
        const results = await raceUnderLock(
          () => send(command),
          () => send(command, "/v2/mutations", "owner", race),
        );
        equal(results[0], results[1]);
        equal(results[0].status, 200);
        const c = await counts();
        equal(c.receipts, 1);
        equal(c.changes, 1);
        equal(c.history, 1);
      },
    );
    await step(
      "receipt failure after task and event writes rolls back all effects and sequence",
      async () => {
        const before = await counts();
        await admin.unsafe(
          `CREATE FUNCTION next_private.test_fail_receipt() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN IF NEW.mutation_id='fail-receipt' THEN RAISE EXCEPTION 'synthetic receipt failure'; END IF; RETURN NEW; END $$;
        CREATE TRIGGER test_fail_receipt BEFORE INSERT ON next_private.mutation_receipts FOR EACH ROW EXECUTE FUNCTION next_private.test_fail_receipt();`,
        );
        try {
          const result = await send(create("failed", "fail-receipt"));
          equal(result.status, 503);
          equal(result.body.code, "temporarily_unavailable");
          equal(await counts(), before);
          assert(!await task("failed"));
          assert(!JSON.stringify(result).includes("synthetic receipt failure"));
        } finally {
          await admin.unsafe(
            "DROP TRIGGER test_fail_receipt ON next_private.mutation_receipts; DROP FUNCTION next_private.test_fail_receipt();",
          );
        }
      },
    );
    await step(
      "history failure after receipt insertion also leaves no partial mutation",
      async () => {
        const before = await counts();
        await admin.unsafe(
          `CREATE FUNCTION next_private.test_fail_history() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN RAISE EXCEPTION 'synthetic history failure'; END $$;
        CREATE TRIGGER test_fail_history BEFORE INSERT ON next_private.task_history FOR EACH ROW EXECUTE FUNCTION next_private.test_fail_history();`,
        );
        try {
          equal((await send(create("failed-history"))).status, 503);
          equal(await counts(), before);
        } finally {
          await admin.unsafe(
            "DROP TRIGGER test_fail_history ON next_private.task_history; DROP FUNCTION next_private.test_fail_history();",
          );
        }
      },
    );
    await step(
      "batch preparation creates no task IDs; owner acceptance atomically applies staged revisions",
      async () => {
        const effects = [
          create("batch-one"),
          update("batch-one", "batch-rename", 1, { title: "Staged rename" }),
          create("batch-two"),
        ];
        const prepared = await prepare("batch", effects);
        equal(prepared.status, 202);
        equal(prepared.body.reasons, ["multi_task"]);
        assert(!await task("batch-one"));
        assert(!await task("batch-two"));
        const [reserved] =
          await admin`SELECT count(*)::integer n FROM next_private.entities WHERE id IN ('batch-one','batch-two')`;
        equal(reserved.n, 0);
        const before = await counts();
        equal(await prepare("batch", effects), prepared);
        equal(await counts(), before);
        const accepted = await decide(prepared, "batch", effects);
        equal(accepted.status, 200);
        equal(accepted.body.record.status, "accepted");
        equal((await task("batch-one")).title, "Staged rename");
        equal((await task("batch-one")).revision, "2");
        equal((await task("batch-two")).revision, "1");
        const after = await counts();
        equal(await decide(prepared, "batch", effects), accepted);
        equal(await counts(), after);
        const links =
          await admin`SELECT ordinal,mutation_id FROM next_private.plan_effect_receipts WHERE plan_id='batch' ORDER BY ordinal`;
        equal(
          links.map((x) => x.mutation_id),
          effects.map((e) => e.mutationId),
        );
      },
    );
    await step(
      "later batch failure rolls back earlier task, receipts and approval state",
      async () => {
        const effects = [
          create("batch-good"),
          create("batch-bad", "batch-injected-failure"),
        ];
        const prepared = await prepare("failure-batch", effects);
        equal(prepared.status, 202);
        const before = await counts();
        await admin.unsafe(
          `CREATE FUNCTION next_private.test_batch_failure() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN IF NEW.mutation_id='batch-injected-failure' THEN RAISE EXCEPTION 'synthetic batch failure'; END IF; RETURN NEW; END $$;
        CREATE TRIGGER test_batch_failure BEFORE INSERT ON next_private.mutation_receipts FOR EACH ROW EXECUTE FUNCTION next_private.test_batch_failure();`,
        );
        try {
          equal((await decide(prepared, "failure-batch", effects)).status, 503);
          equal(await counts(), before);
          assert(!await task("batch-good"));
          assert(!await task("batch-bad"));
          const [proposal] =
            await admin`SELECT status FROM next_private.proposals WHERE id=${prepared.body.proposalId}`;
          equal(proposal.status, "pending");
        } finally {
          await admin.unsafe(
            "DROP TRIGGER test_batch_failure ON next_private.mutation_receipts; DROP FUNCTION next_private.test_batch_failure();",
          );
        }
      },
    );
    await step(
      "stale batch approval and payload changes never partially apply",
      async () => {
        const effects = [
          update("task-a", "batch-update", 1, { title: "Old proposal" }),
          create("new-from-plan"),
        ];
        const prepared = await prepare("stale", effects);
        equal(prepared.status, 202);
        equal(
          (await send(
            update("task-a", "owner-correction", 1, {
              title: "Current correction",
            }),
          )).status,
          200,
        );
        const before = await counts();
        const result = await decide(prepared, "stale", effects);
        equal(result.status, 409);
        equal(result.body.code, "revision_conflict");
        equal(await counts(), before);
        equal((await task("task-a")).title, "Current correction");
        assert(!await task("new-from-plan"));
        const forged = await send({
          mutationId: "forged-approval",
          planId: "stale",
          expectedRevision: 1,
          payloadSha256: "a".repeat(64),
          decision: "accept",
        }, `/v2/proposals/${prepared.body.proposalId}/decision`);
        equal(forged.status, 400);
        equal(await counts(), before);
      },
    );
    const submit = (id: string) => ({
      planId: "propose-plan", mutationId: "submit-" + id, proposalId: id,
      expectedRevision: 0, expectedPlanRevision: 1, sourceReferenceIds: [],
    });
    await step("only the preparing principal can submit a proposal", async () => {
      equal((await prepare("propose-plan", [create("owned-task")], "connector")).status, 200);
      const before = await counts();
      equal((await send(submit("wrong-origin"), "/v2/proposals", "owner")).status, 403);
      equal(await counts(), before);
    });
    await step("source-free proposals replay with effect scopes and reject a second submission", async () => {
      await admin`UPDATE next_private.connections SET capabilities=ARRAY['read','routine_write','submit_proposals'],grant_version=grant_version+1 WHERE id='connection-a'`;
      equal((await prepare("propose-plan", [create("proposed-task")], "connector")).status, 200);
      const request = submit("first-proposal");
      const first = await send(request, "/v2/proposals", "connector");
      equal(first.status, 200);
      const after = await counts();
      const replayed = await send(request, "/v2/proposals", "connector");
      const duplicate = await send({ ...submit("second-proposal"), expectedPlanRevision: 2 }, "/v2/proposals", "connector");
      equal([replayed.status, duplicate.status], [200, 409]);
      equal(replayed.body.receipt, first.body.receipt);
      equal(await counts(), after);
    });
    await step(
      "eligible plan applies through BatchReceipt and survives plaintext effects purge on replay",
      async () => {
        const effects = [create("connector-task")];
        const prepared = await prepare("eligible", effects, "connector");
        equal(prepared.status, 200);
        const input = {
          mutationId: "apply-eligible",
          expectedRevision: 1,
          payloadSha256: await payloadHash(effects),
        };
        const applied = await send(
          input,
          "/v2/effect-plans/eligible/apply",
          "connector",
        );
        equal(applied.status, 200);
        equal(applied.body.receipts.length, 1);
        equal(applied.body.receipts[0].entityId, "connector-task");
        const before = await counts();
        equal(
          await send(input, "/v2/effect-plans/eligible/apply", "connector"),
          applied,
        );
        equal(await counts(), before);
        await admin`UPDATE next_private.effect_plans SET effects='[]'::jsonb,status='purged' WHERE id='eligible'`;
        equal(
          await send(input, "/v2/effect-plans/eligible/apply", "connector"),
          applied,
        );
        equal(await counts(), before);
        const changed = await send(
          { ...input, payloadSha256: "b".repeat(64) },
          "/v2/effect-plans/eligible/apply",
          "connector",
        );
        equal(changed.status, 409);
      },
    );
    await step(
      "review-required apply remains 202 until owner decision; rejection leaves tasks untouched",
      async () => {
        const effects = [create("a"), create("b")];
        const prepared = await prepare("review", effects);
        const request = {
          mutationId: "apply-review",
          expectedRevision: 1,
          payloadSha256: await payloadHash(effects),
        };
        const result = await send(request, "/v2/effect-plans/review/apply");
        equal(result.status, 202);
        const before = await counts();
        equal(await send(request, "/v2/effect-plans/review/apply"), result);
        equal(await counts(), before);
        const rejected = await decide(result, "review", effects, "reject");
        equal(rejected.status, 200);
        equal(rejected.body.record.status, "rejected");
        assert(!await task("a"));
        assert(!await task("b"));
        equal(prepared.body.proposalId, result.body.proposalId);
      },
    );
    await step(
      "connector direct aliases require exact principal-bound single-effect seals",
      async () => {
        const command = update("task-a", "connector-update", 1, {
          title: "Assistant",
        });
        equal((await send(command, "/v2/mutations", "connector")).status, 400);
        const prepared = await prepare("single", [command], "connector");
        equal(prepared.status, 200);
        equal(
          (await send(
            { ...command, data: { title: "Forged" } },
            "/v2/mutations",
            "connector",
            app,
            "single",
          )).status,
          400,
        );
        const applied = await send(
          command,
          "/v2/mutations",
          "connector",
          app,
          "single",
        );
        equal(applied.status, 200);
        equal(
          await send(command, "/v2/mutations", "connector", app, "single"),
          applied,
        );
        const [plan] =
          await admin`SELECT status FROM next_private.effect_plans WHERE id='single'`;
        equal(plan.status, "applied");
      },
    );
    await step(
      "owner correction protects fields, replay preserves correction, approval retains assistant origin",
      async () => {
        const command = update("task-a", "assistant-initial", 1, {
          title: "Assistant",
        });
        await prepare("first", [command], "connector");
        const first = await send(
          command,
          "/v2/mutations",
          "connector",
          app,
          "first",
        );
        equal(first.status, 200);
        await send(
          update("task-a", "correction", 2, { title: "Owner correction" }),
        );
        let [field] =
          await admin`SELECT * FROM next_private.field_states WHERE task_id='task-a' AND field='title'`;
        equal(field.protected, true);
        equal(field.last_writer_kind, "owner");
        const before = await counts();
        equal(
          await send(command, "/v2/mutations", "connector", app, "first"),
          first,
        );
        equal((await task("task-a")).title, "Owner correction");
        equal(await counts(), before);
        const protectedEdit = update("task-a", "protected-edit", 3, {
          title: "Approved assistant",
        });
        const prepared = await prepare(
          "protected",
          [protectedEdit],
          "connector",
        );
        equal(prepared.status, 202);
        const accepted = await decide(prepared, "protected", [protectedEdit]);
        equal(accepted.status, 200);
        [field] =
          await admin`SELECT * FROM next_private.field_states WHERE task_id='task-a' AND field='title'`;
        equal(field.protected, true);
        equal(field.last_writer_kind, "assistant");
        const protection: ObjectValue = {
          mutationId: "reenable",
          workspaceId: "workspace-a",
          entityId: "task-a",
          action: "set_field_protection",
          expectedRevision: 4,
          data: { fields: ["title"], enabled: false },
        };
        equal(
          (await send(protection, "/v2/tasks/task-a/protection", "connector"))
            .status,
          403,
        );
        equal(
          (await send(protection, "/v2/tasks/wrong/protection")).status,
          400,
        );
        equal(
          (await send(protection, "/v2/tasks/task-a/protection")).status,
          200,
        );
        [field] =
          await admin`SELECT * FROM next_private.field_states WHERE task_id='task-a' AND field='title'`;
        equal(field.protected, false);
      },
    );
    await step(
      "tenant, destination, parent and current receipt scopes are enforced",
      async () => {
        equal(
          (await send(create("bad", "cross", { projectId: "project-b" })))
            .status,
          400,
        );
        equal(
          (await send(update("task-b", "cross-user", 1, { title: "No" })))
            .status,
          404,
        );
        equal(
          (await send({ ...create("bad"), workspaceId: "workspace-b" })).status,
          403,
        );
        equal(
          (await prepare("denied-destination", [
            create("bad", "bad-parent", { parentId: "task-inbox" }),
          ], "connector")).status,
          403,
        );
        equal(
          (await prepare("denied-project", [
            create("bad", "bad-project", { projectId: "project-other" }),
          ], "connector")).status,
          403,
        );
        const command = update("task-a", "scoped-update", 1, {
          title: "Scoped",
        });
        await prepare("scope", [command], "connector");
        equal(
          (await send(command, "/v2/mutations", "connector", app, "scope"))
            .status,
          200,
        );
        await send(
          update("task-a", "owner-move", 2, { projectId: "project-other" }),
        );
        equal(
          (await send(command, "/v2/mutations", "connector", app, "scope"))
            .status,
          403,
        );
      },
    );
    await step(
      "revocation, grant changes and read-only credentials constrain mutations and replay",
      async () => {
        const effects = [
          update("task-a", "delegated", 1, { title: "Assistant" }),
        ];
        await prepare("grant", effects, "connector");
        await admin`UPDATE next_private.connections SET grant_version=grant_version+1 WHERE id='connection-a'`;
        equal(
          (await send(effects[0], "/v2/mutations", "connector", app, "grant"))
            .status,
          409,
        );
        // Re-preparing a known operation needs a new logical ID, preserving its original group binding.
        effects[0] = { ...effects[0], mutationId: "delegated-fresh" };
        const prepared = await prepare("fresh-grant", effects, "connector");
        equal(prepared.status, 200);
        const applied = await send(
          effects[0],
          "/v2/mutations",
          "connector",
          app,
          "fresh-grant",
        );
        equal(applied.status, 200);
        await admin`UPDATE next_private.connections SET capabilities=ARRAY['read'],grant_version=grant_version+1 WHERE id='connection-a'`;
        equal(
          await send(
            effects[0],
            "/v2/mutations",
            "connector",
            app,
            "fresh-grant",
          ),
          applied,
        );
        equal(
          (await prepare("read-only", [create("bad")], "connector")).status,
          403,
        );
        await admin`UPDATE next_private.connections SET status='revoked',revoked_at=now(),grant_version=grant_version+1 WHERE id='connection-a'`;
        equal(
          (await send(
            effects[0],
            "/v2/mutations",
            "connector",
            app,
            "fresh-grant",
          )).status,
          403,
        );
      },
    );
    await step(
      "hierarchy cycles and recurrence forgery fail without writes; ordinary edits preserve legacy membership",
      async () => {
        equal(
          (await send(
            update("task-a", "self-parent", 1, { parentId: "task-a" }),
          )).status,
          400,
        );
        const cycle = [
          update("task-a", "parent-a", 1, { parentId: "task-inbox" }),
          update("task-inbox", "parent-b", 1, { parentId: "task-a" }),
        ];
        const before = await counts();
        equal((await prepare("cycle", cycle)).status, 400);
        equal(await counts(), before);
        await admin`UPDATE next_private.tasks SET recurrence_kind='legacy_unlinked',legacy_frequency='daily',legacy_anchor='completion' WHERE id='task-a'`;
        equal(
          (await send(
            update("task-a", "rename-occurrence", 1, {
              title: "One occurrence",
            }),
          )).status,
          200,
        );
        const state = await task("task-a");
        equal(state.recurrence_kind, "legacy_unlinked");
        equal(state.legacy_frequency, "daily");
        const stable = await counts();
        const complete = await send({
          mutationId: "recur-complete",
          workspaceId: "workspace-a",
          entityId: "task-a",
          action: "complete_task",
          expectedRevision: 2,
        });
        equal(complete.status, 400);
        equal(complete.body.code, "invalid_recurrence");
        equal(await counts(), stable);
        equal(
          (await send(
            update("task-a", "forge-recurrence", 2, {
              recurrence: {
                kind: "linked",
                ruleId: "fake",
                occurrenceKey: "fake",
                occurrenceIndex: 0,
              },
            }),
          )).status,
          400,
        );
      },
    );
    await step(
      "deleted task rejects new edits, while original receipts survive task content purge",
      async () => {
        const command = create("inbox-replay", "inbox-create", {
          projectId: null,
        });
        const first = await send(command);
        equal(first.status, 200);
        equal((await task("inbox-replay")).scope_inbox, true);
        await admin.begin(async (raw) => {
          const sql = raw as TransactionQuery;
          await sql`UPDATE next_private.entities SET revision=revision+1,updated_at=now(),deleted_at=now()-interval '31 days',
          purge_after=now()-interval '1 day',purged_at=now() WHERE workspace_id='workspace-a' AND id='inbox-replay'`;
          await sql`DELETE FROM next_private.field_states WHERE task_id='inbox-replay'`;
          await sql`DELETE FROM next_private.tasks WHERE id='inbox-replay'`;
        });
        equal(await send(command), first);
        const fresh = await send(
          update("inbox-replay", "new-after-purge", 2, { title: "Resurrect" }),
        );
        equal(fresh.status, 409);
        equal(fresh.body.code, "entity_deleted");
      },
    );
    await step(
      "malformed UTF-8, duplicate JSON keys and forged metadata fail before effects",
      async () => {
        const before = await counts();
        const duplicate = JSON.stringify(create("bad")).replace(
          '"expectedRevision":0',
          '"expectedRevision":0,"expectedRevision":0',
        );
        equal((await send(duplicate)).status, 400);
        const invalidUtf8 = new Request(
          "https://local.example.invalid/v2/mutations",
          {
            method: "POST",
            headers: { authorization: "Bearer " + await token() },
            body: new Uint8Array([0xff]),
          },
        );
        equal((await app(invalidUtf8)).status, 400);
        equal(
          (await send({
            ...create("bad"),
            actorKind: "owner",
            fieldStates: [],
          })).status,
          400,
        );
        equal(await counts(), before);
      },
    );
    await step(
      "plan seals and lifetime receipt mappings cannot be rewritten by the gateway role",
      async () => {
        const effects = [create("sealed")];
        await prepare("sealed-plan", effects);
        try {
          await admin`UPDATE next_private.effect_plans SET principal_id='connector:forged' WHERE id='sealed-plan'`;
          throw new Error("Seal rewrite unexpectedly succeeded");
        } catch (e) {
          assert(e instanceof postgres.PostgresError && e.code === "23514");
        }
        try {
          await admin.begin(async (raw) => {
            const sql = raw as TransactionQuery;
            await sql`SET LOCAL ROLE next_gateway`;
            await sql`SELECT set_config('next.subject',${USER},true),set_config('next.workspace','workspace-a',true)`;
            await sql`DELETE FROM next_private.mutation_receipt_scopes`;
          });
          throw new Error("Lifetime scope deletion unexpectedly succeeded");
        } catch (e) {
          assert(e instanceof postgres.PostgresError && e.code === "42501");
        }
      },
    );
    await step(
      "proposal-only alias can be approved after its durable submission receipt",
      async () => {
        await admin`UPDATE next_private.connections SET capabilities=ARRAY['read','submit_proposals'],grant_version=grant_version+1 WHERE id='connection-a'`;
        const command = update("task-a", "proposed-alias", 1, {
          title: "Approved proposal-only edit",
        });
        const prepared = await prepare("proposal-only", [command], "connector");
        equal(prepared.status, 202);
        const submitted = await send(
          command,
          "/v2/mutations",
          "connector",
          app,
          "proposal-only",
        );
        equal(submitted.status, 202);
        equal(submitted.body.proposalId, prepared.body.proposalId);
        const approved = await decide(submitted, "proposal-only", [command]);
        equal(approved.status, 200);
        equal((await task("task-a")).title, "Approved proposal-only edit");
        const before = await counts();
        equal(
          await send(
            command,
            "/v2/mutations",
            "connector",
            app,
            "proposal-only",
          ),
          submitted,
        );
        equal(await counts(), before);
      },
    );
    await step(
      "known multi-task effects cannot be repackaged into an automatically applied singleton",
      async () => {
        const effects = [create("known-one"), create("known-two")];
        const prepared = await prepare("known-group", effects, "connector");
        equal(prepared.status, 202);
        const before = await counts();
        const split = await prepare("split-single", [effects[0]], "connector");
        equal(split.status, 400);
        equal(split.body.code, "invalid_effect_plan");
        equal(await counts(), before);
        assert(!await task("known-one"));
        assert(!await task("known-two"));
      },
    );
    await step(
      "prepare, policy and decision receipts survive actual plan and proposal entity purge",
      async () => {
        const prepared = await prepare("purge-prepared", [
          create("draft-only"),
        ]);
        equal(prepared.status, 200);
        await purgeReviewMetadata(["purge-prepared"]);
        const replayed = await prepare("purge-prepared", [
          create("draft-only"),
        ]);
        equal(replayed.status, 200);
        equal(replayed.body.receipt, prepared.body.receipt);
        equal(replayed.body.record.status, "purged");
        equal(replayed.body.record.effects, []);

        const effects = [create("purged-one"), create("purged-two")];
        const review = await prepare("purge-reviewed", effects);
        equal(review.status, 202);
        const approved = await decide(review, "purge-reviewed", effects);
        equal(approved.status, 200);
        await purgeReviewMetadata(["purge-reviewed", review.body.proposalId]);
        equal(await prepare("purge-reviewed", effects), review);
        const decisionReplay = await decide(review, "purge-reviewed", effects);
        equal(decisionReplay.status, 200);
        equal(decisionReplay.body.receipt, approved.body.receipt);
        equal(decisionReplay.body.record.status, "purged");

        const batchEffects = [create("purge-batch-task")];
        await prepare("purge-batch", batchEffects);
        const apply = {
          mutationId: "apply-purge-batch",
          expectedRevision: 1,
          payloadSha256: await payloadHash(batchEffects),
        };
        const batch = await send(apply, "/v2/effect-plans/purge-batch/apply");
        equal(batch.status, 200);
        await purgeReviewMetadata(["purge-batch"]);
        await admin`DELETE FROM next_private.change_events`;
        await admin`DELETE FROM next_private.task_history`;
        const before = await counts();
        equal(await send(apply, "/v2/effect-plans/purge-batch/apply"), batch);
        equal(await prepare("purge-reviewed", effects), review);
        equal(
          (await decide(review, "purge-reviewed", effects)).body.receipt,
          approved.body.receipt,
        );
        equal(await counts(), before);
      },
    );
    await step(
      "effect IDs are principal-scoped across two connectors and the owner",
      async () => {
        const id = "shared-principal-key";
        equal(
          (await send(
            update("task-inbox", id, 1, { title: "Owner namespace" }),
          )).status,
          200,
        );
        await admin`UPDATE next_private.connections SET capabilities=ARRAY['read','submit_proposals'],grant_version=grant_version+1 WHERE id='connection-a'`;
        const firstCommand = update("task-a", id, 1, { title: "Connector A" });
        await prepare("namespace-first", [firstCommand], "connector");
        const firstSubmit = await send(
          firstCommand,
          "/v2/mutations",
          "connector",
          app,
          "namespace-first",
        );
        equal(firstSubmit.status, 202);
        equal(
          (await decide(firstSubmit, "namespace-first", [firstCommand])).status,
          200,
        );
        const secondClient = "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
          secondSession = "30000000-0000-4000-8000-000000000001";
        await admin.begin(async (raw) => {
          const sql = raw as TransactionQuery;
          await sql`INSERT INTO auth.sessions(id,user_id,not_after,oauth_client_id) VALUES (${secondSession}::uuid,${USER}::uuid,now()+interval '1 hour',${secondClient}::uuid)`;
          await sql`INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES ('workspace-a','connection-second','connection')`;
          await sql`INSERT INTO next_private.connections(workspace_id,id,provider,client_id,capabilities,include_inbox)
          VALUES ('workspace-a','connection-second','synthetic',${secondClient},ARRAY['read','submit_proposals'],false)`;
          await sql`INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id) VALUES ('workspace-a','connection-second','project-a')`;
        });
        const claims = { session_id: secondSession, client_id: secondClient };
        const secondCommand = update("task-a", id, 2, { title: "Connector B" });
        const secondPrepare = await send(
          {
            mutationId: "prepare-namespace-second",
            planId: "namespace-second",
            workspaceId: "workspace-a",
            expectedRevision: 0,
            effects: [secondCommand],
          },
          "/v2/effect-plans",
          "connector",
          app,
          undefined,
          claims,
        );
        equal(secondPrepare.status, 202);
        const secondSubmit = await send(
          secondCommand,
          "/v2/mutations",
          "connector",
          app,
          "namespace-second",
          claims,
        );
        equal(secondSubmit.status, 202);
        equal(
          (await decide(secondSubmit, "namespace-second", [secondCommand]))
            .status,
          200,
        );
        const rows =
          await admin`SELECT principal_id,action FROM next_private.mutation_receipts WHERE mutation_id=${id} ORDER BY principal_id`;
        equal(rows.length, 3);
        const child =
          await admin`SELECT r.* FROM next_private.plan_effect_receipts l
        JOIN next_private.mutation_receipts r USING(workspace_id,principal_id,mutation_id)
        WHERE l.plan_id IN ('namespace-first','namespace-second')`;
        equal(child.length, 2);
        assert(
          child.every((r) =>
            r.mutation_id !== id && r.principal_id === r.actor_id
          ),
        );
        equal(new Set(child.map((r) => r.mutation_id)).size, 2);
        const [field] =
          await admin`SELECT last_writer_kind,last_mutation_id FROM next_private.field_states WHERE task_id='task-a' AND field='title'`;
        equal(field.last_writer_kind, "assistant");
        equal(field.last_mutation_id, id);
        const before = await counts();
        equal(
          await send(
            firstCommand,
            "/v2/mutations",
            "connector",
            app,
            "namespace-first",
          ),
          firstSubmit,
        );
        equal(
          await send(
            secondCommand,
            "/v2/mutations",
            "connector",
            app,
            "namespace-second",
            claims,
          ),
          secondSubmit,
        );
        equal(await counts(), before);
      },
    );
    await step(
      "apply and decision envelope IDs cannot collide with reserved effects",
      async () => {
        const effects = [create("envelope-task", "reserved-effect")];
        await prepare("envelope-plan", effects);
        const before = await counts();
        const applied = await send({
          mutationId: "reserved-effect",
          expectedRevision: 1,
          payloadSha256: await payloadHash(effects),
        }, "/v2/effect-plans/envelope-plan/apply");
        equal(applied.status, 409);
        equal(applied.body.code, "idempotency_payload_mismatch");
        equal(await counts(), before);
        const reviewedEffects = [
          create("envelope-one", "reserved-decision"),
          create("envelope-two"),
        ];
        const prepared = await prepare("envelope-reviewed", reviewedEffects);
        equal(prepared.status, 202);
        const after = await counts();
        const decision = await decide(
          prepared,
          "envelope-reviewed",
          reviewedEffects,
          "accept",
          "reserved-decision",
        );
        equal(decision.status, 409);
        equal(await counts(), after);
        assert(!await task("envelope-task"));
        assert(!await task("envelope-one"));
      },
    );
  } finally {
    await Promise.all(pools.map((pool) => pool.end({ timeout: 2 })));
    await admin.end({ timeout: 2 });
  }
});
