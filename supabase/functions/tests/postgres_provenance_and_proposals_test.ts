import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { MemoryConsentStore } from "../_shared/consent.ts";
import { type Json } from "../_shared/mutation_json.ts";
import { PostgresAuthStore } from "../_shared/postgres_auth.ts";

const USER = "11111111-1111-4111-8111-111111111111";
const OTHER = "22222222-2222-4222-8222-222222222222";
const SESSION = "10000000-0000-4000-8000-000000000001";
const CONNECTOR = "20000000-0000-4000-8000-000000000001";
const CLIENT = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const ISSUER = "https://synthetic.example.invalid/auth/v1";

function assert(v: unknown, message = "Assertion failed"): asserts v {
  if (!v) throw new Error(message);
}

function equal(a: unknown, b: unknown, ctx?: unknown) {
  assert(
    JSON.stringify(a) === JSON.stringify(b),
    `${JSON.stringify(a)} != ${JSON.stringify(b)}${ctx ? " | context: " + JSON.stringify(ctx) : ""}`,
  );
}

Deno.test("Milestone 2 NX-014: Provenance, Proposals and Sync-Run Receipts", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/tests/test_provenance_and_proposals.py or tools/check_next_v2_auth.py with disposable database",
  );

  const admin = postgres(url, {
    max: 5,
    onnotice: () => {},
    connection: { application_name: "provenance-admin" },
  });

  const pools: ReturnType<typeof postgres>[] = [];
  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({
    keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }],
  });

  const pool = postgres(url, {
    username: "next_auth_test_login",
    max: 2,
    onnotice: () => {},
    connection: { application_name: "provenance-gateway" },
  });
  pools.push(pool);

  const authStore = new PostgresAuthStore(pool);
  const authenticator = createAuthenticator({
    issuer: ISSUER,
    audiences: ["authenticated"],
    keyResolver: resolver,
  }, authStore);

  const consentStore = new MemoryConsentStore();
  const app = createGatewayRouter(authenticator, consentStore);

  const seed = await Deno.readTextFile(
    new URL("./fixtures/postgres_auth_seed.sql", import.meta.url),
  );

  async function resetDatabase() {
    await admin.begin(async (sql) => {
      await sql.unsafe(seed);
      await sql.unsafe(`
        UPDATE next_private.connections
        SET capabilities = ARRAY['read', 'routine_write', 'submit_proposals']
        WHERE id = 'connection-a';
      `);
    });
  }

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

  async function request(
    method: "GET" | "POST" | "PATCH" | "PUT",
    path: string,
    body?: Json | string,
    who: "owner" | "connector" | "other" = "owner",
    headers: Record<string, string> = {},
  ) {
    const res = await app(
      new Request("https://local.example.invalid" + path, {
        method,
        headers: {
          authorization: "Bearer " + await token(who),
          ...(body !== undefined ? { "Content-Type": "application/json" } : {}),
          ...headers,
        },
        body: body !== undefined
          ? (typeof body === "string" ? body : JSON.stringify(body))
          : undefined,
      }),
    );
    equal(res.headers.get("Cache-Control"), "no-store");
    const bodyText = await res.text();
    const jsonBody = bodyText ? JSON.parse(bodyText) : null;
    return { status: res.status, body: jsonBody };
  }

  // --- AC1: Sources never grant authority outside connection scope ---
  await t.step("AC1: Sources never grant authority outside connection scope", async () => {
    await resetDatabase();

    // 1. Connection A reads sources on authorized task-a (in project-a)
    const listA = await request(
      "GET",
      "/v2/tasks/task-a/sources?workspaceId=workspace-a",
      undefined,
      "connector",
    );
    equal(listA.status, 200, listA.body);
    equal(listA.body.items, []);

    // 2. Connection A prepares and attaches source to task-a
    const srcCommand = {
      mutationId: "mut-src-1",
      workspaceId: "workspace-a",
      entityId: "src-task-a-1",
      action: "add_source_reference",
      expectedRevision: 0,
      data: {
        entityType: "task",
        entityId: "task-a",
        provider: "github",
        sourceAccountId: "acc-1",
        sourceContainerId: "repo-1",
        sourceItemId: "issue-42",
        url: "https://github.com/example/repo/issues/42",
        observedAt: "2026-11-09T12:00:00.000Z",
      },
    };

    const planRes = await request(
      "POST",
      "/v2/effect-plans",
      {
        mutationId: "plan-mut-src-1",
        planId: "plan-src-1",
        workspaceId: "workspace-a",
        expectedRevision: 0,
        effects: [srcCommand],
      },
      "connector",
    );
    equal(planRes.status, 200, planRes.body);

    const addSrcA = await request(
      "POST",
      "/v2/tasks/task-a/sources",
      srcCommand,
      "connector",
      { "X-Effect-Plan-Id": "plan-src-1" },
    );
    equal(addSrcA.status, 200, addSrcA.body);
    equal(addSrcA.body.outcome, "applied");

    // 3. Follow-up GET returns the added source
    const listAAfter = await request(
      "GET",
      "/v2/tasks/task-a/sources?workspaceId=workspace-a",
      undefined,
      "connector",
    );
    equal(listAAfter.status, 200, listAAfter.body);
    equal(listAAfter.body.items.length, 1);
    equal(listAAfter.body.items[0].id, "src-task-a-1");
    equal(listAAfter.body.items[0].sourceItemId, "issue-42");

    // 4. Connection A attempts GET sources on task-inbox (outside granted project-a) -> 403 forbidden
    const listInbox = await request(
      "GET",
      "/v2/tasks/task-inbox/sources?workspaceId=workspace-a",
      undefined,
      "connector",
    );
    equal(listInbox.status, 403, listInbox.body);
    equal(listInbox.body.code, "forbidden");

    // 5. Connection A attempts to prepare/post sources on task-inbox -> 403 forbidden
    const inboxCommand = {
      mutationId: "mut-src-inbox",
      workspaceId: "workspace-a",
      entityId: "src-task-inbox-1",
      action: "add_source_reference",
      expectedRevision: 0,
      data: {
        entityType: "task",
        entityId: "task-inbox",
        provider: "github",
        sourceAccountId: "acc-1",
        sourceContainerId: "repo-1",
        sourceItemId: "issue-inbox",
        url: "https://github.com/example/repo/issues/inbox",
        observedAt: "2026-11-09T12:00:00.000Z",
      },
    };
    const addInboxPlan = await request(
      "POST",
      "/v2/effect-plans",
      {
        mutationId: "plan-mut-src-inbox",
        planId: "plan-src-inbox",
        workspaceId: "workspace-a",
        expectedRevision: 0,
        effects: [inboxCommand],
      },
      "connector",
    );
    equal(addInboxPlan.status, 403, addInboxPlan.body);
    equal(addInboxPlan.body.code, "forbidden");

    // Direct POST on task-inbox without valid plan also rejected
    const addInbox = await request(
      "POST",
      "/v2/tasks/task-inbox/sources",
      inboxCommand,
      "connector",
    );
    equal(addInbox.status, 403, addInbox.body);
    equal(addInbox.body.code, "forbidden");

    // 6. Connection A attempts GET sources on cross-workspace task-b -> 403 forbidden
    const listTaskB = await request(
      "GET",
      "/v2/tasks/task-b/sources?workspaceId=workspace-a",
      undefined,
      "connector",
    );
    equal(listTaskB.status, 403, listTaskB.body);
    equal(listTaskB.body.code, "forbidden");

    // 7. Connection A attempts POST sources on cross-workspace task-b -> 403 forbidden
    const addTaskB = await request(
      "POST",
      "/v2/tasks/task-b/sources",
      {
        mutationId: "mut-src-task-b",
        workspaceId: "workspace-a",
        entityId: "src-task-b-1",
        action: "add_source_reference",
        expectedRevision: 0,
        data: {
          entityType: "task",
          entityId: "task-b",
          provider: "github",
          sourceAccountId: "acc-1",
          sourceContainerId: "repo-1",
          sourceItemId: "issue-b",
          url: "https://github.com/example/repo/issues/b",
          observedAt: "2026-11-09T12:00:00.000Z",
        },
      },
      "connector",
    );
    equal(addTaskB.status, 403, addTaskB.body);
    equal(addTaskB.body.code, "forbidden");

    // 8. Connection A attempts to list proposals for connection-other -> 403 forbidden
    const listOtherProps = await request(
      "GET",
      "/v2/proposals?workspaceId=workspace-a&connectionId=connection-other",
      undefined,
      "connector",
    );
    equal(listOtherProps.status, 403, listOtherProps.body);
    equal(listOtherProps.body.code, "forbidden");

    // 9. Connection A attempts to list runs for connection-other -> 403 forbidden
    const listOtherRuns = await request(
      "GET",
      "/v2/runs?workspaceId=workspace-a&connectionId=connection-other",
      undefined,
      "connector",
    );
    equal(listOtherRuns.status, 403, listOtherRuns.body);
    equal(listOtherRuns.body.code, "forbidden");
  });

  // --- AC2: Absence from summary never means delete ---
  await t.step("AC2: Absence from summary never means delete", async () => {
    await resetDatabase();

    // 1. Create two additional tasks in project-a: task-a-keep1, task-a-keep2
    for (const id of ["task-a-keep1", "task-a-keep2"]) {
      const cr = await request(
        "POST",
        "/v2/mutations",
        {
          mutationId: "create-" + id,
          workspaceId: "workspace-a",
          entityId: id,
          action: "create_task",
          expectedRevision: 0,
          data: { title: "Preserve " + id, projectId: "project-a" },
        },
        "owner",
      );
      equal(cr.status, 200, cr.body);
    }

    // 2. Connector prepares a sync plan that updates ONLY task-a
    //    task-a-keep1 and task-a-keep2 are omitted from the summary
    const updateCommand = {
      mutationId: "mut-update-task-a",
      workspaceId: "workspace-a",
      entityId: "task-a",
      action: "update_task",
      expectedRevision: 1,
      data: { title: "Updated from Summary" },
    };
    const planRes = await request(
      "POST",
      "/v2/effect-plans",
      {
        mutationId: "plan-mut-summary-sync",
        planId: "plan-summary-sync",
        workspaceId: "workspace-a",
        expectedRevision: 0,
        effects: [updateCommand],
      },
      "connector",
    );
    equal(planRes.status, 200, planRes.body);
    equal(planRes.body.record.requiresReview, false);

    // Apply the plan
    const applyRes = await request(
      "POST",
      "/v2/effect-plans/plan-summary-sync/apply",
      {
        mutationId: "apply-plan-summary",
        expectedRevision: 1,
        payloadSha256: String(planRes.body.record.payloadSha256),
      },
      "connector",
    );
    equal(applyRes.status, 200, applyRes.body);

    // 3. Verify that task-a-keep1 and task-a-keep2:
    //    - Have NOT been deleted
    //    - Are still status 'open'
    //    - Have ZERO change events generated by this sync
    const [t1] = await admin`SELECT t.*, e.deleted_at, e.revision FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id, id) WHERE t.workspace_id='workspace-a' AND t.id='task-a-keep1'`;
    const [t2] = await admin`SELECT t.*, e.deleted_at, e.revision FROM next_private.tasks t JOIN next_private.entities e USING(workspace_id, id) WHERE t.workspace_id='workspace-a' AND t.id='task-a-keep2'`;

    assert(t1 !== undefined, "task-a-keep1 must exist");
    assert(t2 !== undefined, "task-a-keep2 must exist");
    equal(t1.deleted_at, null);
    equal(t2.deleted_at, null);
    equal(t1.status, "open");
    equal(t2.status, "open");
    equal(Number(t1.revision), 1);
    equal(Number(t2.revision), 1);

    // Verify change_events: only the original create_task events exist (revision 1)
    const changes = await admin`
      SELECT entity_id, revision, kind FROM next_private.change_events
      WHERE workspace_id='workspace-a' AND entity_id IN ('task-a-keep1', 'task-a-keep2')
    `;
    equal(changes.length, 2);
    for (const c of changes) {
      equal(Number(c.revision), 1);
      equal(c.kind, "upsert");
    }
  });

  // --- AC3: Undo uses version checks and preserves later edits ---
  await t.step("AC3: Undo uses version checks and preserves later edits", async () => {
    await resetDatabase();

    // 1. Assistant updates task-a priority to P2
    const asstCommand = {
      mutationId: "mut-asst-edit-priority",
      workspaceId: "workspace-a",
      entityId: "task-a",
      action: "update_task",
      expectedRevision: 1,
      data: { priority: "P2" },
    };
    const prepAsst = await request(
      "POST",
      "/v2/effect-plans",
      {
        mutationId: "plan-mut-asst-1",
        planId: "plan-asst-1",
        workspaceId: "workspace-a",
        expectedRevision: 0,
        effects: [asstCommand],
      },
      "connector",
    );
    equal(prepAsst.status, 200, prepAsst.body);

    const applyAsst = await request(
      "POST",
      "/v2/mutations",
      asstCommand,
      "connector",
      { "X-Effect-Plan-Id": "plan-asst-1" },
    );
    equal(applyAsst.status, 200, applyAsst.body);

    // 2. Owner corrects task-a: updates priority to 'P1' at revision 2
    //    Because old was assistant-written, this owner edit marks field protected = true
    const ownerUpdate = await request(
      "POST",
      "/v2/mutations",
      {
        mutationId: "mut-owner-edit-priority",
        workspaceId: "workspace-a",
        entityId: "task-a",
        action: "update_task",
        expectedRevision: 2,
        data: { priority: "P1" },
      },
      "owner",
    );
    equal(ownerUpdate.status, 200, ownerUpdate.body);
    equal(ownerUpdate.body.afterRevision, 3);

    // Verify priority is recorded with protected = true and last_writer_kind = owner
    const [fState] = await admin`
      SELECT * FROM next_private.field_states
      WHERE workspace_id='workspace-a' AND task_id='task-a' AND field='priority'
    `;
    assert(fState !== undefined, "Field state for priority must exist");
    equal(fState.protected, true);
    equal(fState.last_writer_kind, "owner");

    // 3. Rollback/undo attempt with stale expectedRevision (expectedRevision: 2, current is 3)
    const staleUndo = await request(
      "POST",
      "/v2/mutations",
      {
        mutationId: "mut-stale-undo",
        workspaceId: "workspace-a",
        entityId: "task-a",
        action: "update_task",
        expectedRevision: 2,
        data: { priority: "P2" },
      },
      "owner",
    );
    equal(staleUndo.status, 409, staleUndo.body);
    equal(staleUndo.body.code, "revision_conflict");
    equal(staleUndo.body.currentRevision, 3);

    // 4. Edit title at current revision 3
    const titleUpdate = await request(
      "POST",
      "/v2/mutations",
      {
        mutationId: "mut-title-update",
        workspaceId: "workspace-a",
        entityId: "task-a",
        action: "update_task",
        expectedRevision: 3,
        data: { title: "Updated Title While Preserving Priority" },
      },
      "owner",
    );
    equal(titleUpdate.status, 200, titleUpdate.body);
    equal(titleUpdate.body.afterRevision, 4);

    // Verify that priority is STILL 'P1' and field_states.protected is STILL true
    const [taskAfter] = await admin`SELECT * FROM next_private.tasks WHERE workspace_id='workspace-a' AND id='task-a'`;
    equal(taskAfter.priority, "P1");
    equal(taskAfter.title, "Updated Title While Preserving Priority");

    const [fStateAfter] = await admin`
      SELECT * FROM next_private.field_states
      WHERE workspace_id='workspace-a' AND task_id='task-a' AND field='priority'
    `;
    equal(fStateAfter.protected, true);

    // 5. Assistant attempts to submit a proposal modifying protected field 'priority'
    const propPlanRes = await request(
      "POST",
      "/v2/effect-plans",
      {
        mutationId: "plan-mut-prop-priority",
        planId: "plan-prop-priority",
        workspaceId: "workspace-a",
        expectedRevision: 0,
        effects: [
          {
            mutationId: "mut-prop-priority",
            workspaceId: "workspace-a",
            entityId: "task-a",
            action: "update_task",
            expectedRevision: 4,
            data: { priority: "P3" },
          },
        ],
      },
      "connector",
    );
    equal(propPlanRes.status, 202, propPlanRes.body);
    equal(propPlanRes.body.code, "proposal_required");
    assert(propPlanRes.body.reasons.includes("protected_field"));
    const proposalId = String(propPlanRes.body.proposalId);

    // Verify proposal record in pending state via GET /v2/proposals/{proposalId}
    const propRecord = await request(
      "GET",
      `/v2/proposals/${proposalId}?workspaceId=workspace-a`,
      undefined,
      "connector",
    );
    equal(propRecord.status, 200, propRecord.body);
    equal(propRecord.body.status, "pending");

    // Verify unreviewed proposal has NEVER mutated active task
    const [taskUnreviewed] = await admin`SELECT * FROM next_private.tasks WHERE workspace_id='workspace-a' AND id='task-a'`;
    equal(taskUnreviewed.priority, "P1");

    // Owner reviews and rejects proposal
    const rejectRes = await request(
      "POST",
      `/v2/proposals/${proposalId}/decision`,
      {
        mutationId: "mut-decision-reject",
        expectedRevision: propRecord.body.revision,
        planId: propRecord.body.planId,
        payloadSha256: propRecord.body.payloadSha256,
        decision: "reject",
      },
      "owner",
    );
    equal(rejectRes.status, 200, rejectRes.body);
    equal(rejectRes.body.record.status, "rejected");

    // Task remains untouched
    const [taskRejected] = await admin`SELECT * FROM next_private.tasks WHERE workspace_id='workspace-a' AND id='task-a'`;
    equal(taskRejected.priority, "P1");
  });

  // --- AC4: Last successful run distinguished from last attempt ---
  await t.step("AC4: Last successful run distinguished from last attempt", async () => {
    await resetDatabase();

    // Initial connection schedule state
    const [conn0] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    equal(conn0.schedule?.lastAttemptedAt ?? null, null);
    equal(conn0.schedule?.lastSuccessfulAt ?? null, null);

    // 1. Attempt 1: Start Run 1 (will fail)
    const run1Start = await request(
      "POST",
      "/v2/runs",
      {
        mutationId: "mut-run-1-start",
        runId: "run-1",
        connectionId: "connection-a",
        occurrenceKey: "occ-run-1",
        scheduledFor: null,
        expectedRevision: 0,
      },
      "connector",
    );
    equal(run1Start.status, 200, run1Start.body);
    equal(run1Start.body.record.status, "running");

    const [connAfterRun1Start] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    const t1Attempt = connAfterRun1Start.schedule?.lastAttemptedAt;
    assert(typeof t1Attempt === "string" && t1Attempt.length > 0, "lastAttemptedAt must be set");
    equal(connAfterRun1Start.schedule?.lastSuccessfulAt ?? null, null);

    // Report outcome 1: failed
    const run1Outcome = await request(
      "PATCH",
      "/v2/runs/run-1",
      {
        mutationId: "mut-run-1-outcome",
        expectedRevision: 1,
        status: "failed",
        effectPlanId: null,
        errorCode: "upstream_rate_limited",
        sourceHealth: "degraded",
        receiptIds: [],
      },
      "connector",
    );
    equal(run1Outcome.status, 200, run1Outcome.body);
    equal(run1Outcome.body.record.status, "failed");

    const [connAfterRun1Fail] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    equal(connAfterRun1Fail.schedule?.lastAttemptedAt, t1Attempt);
    // lastSuccessfulAt remains null!
    equal(connAfterRun1Fail.schedule?.lastSuccessfulAt ?? null, null);

    // Small sleep to ensure timestamp increases
    await new Promise((r) => setTimeout(r, 20));

    // 2. Attempt 2: Start Run 2 (will succeed)
    const run2Start = await request(
      "POST",
      "/v2/runs",
      {
        mutationId: "mut-run-2-start",
        runId: "run-2",
        connectionId: "connection-a",
        occurrenceKey: "occ-run-2",
        scheduledFor: null,
        expectedRevision: 0,
      },
      "connector",
    );
    equal(run2Start.status, 200, run2Start.body);

    const [connAfterRun2Start] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    const t2Attempt = connAfterRun2Start.schedule?.lastAttemptedAt;
    assert(typeof t2Attempt === "string" && t2Attempt > t1Attempt, "lastAttemptedAt must advance to T2");
    equal(connAfterRun2Start.schedule?.lastSuccessfulAt ?? null, null);

    // Report outcome 2: succeeded
    const run2Outcome = await request(
      "PATCH",
      "/v2/runs/run-2",
      {
        mutationId: "mut-run-2-outcome",
        expectedRevision: 1,
        status: "succeeded",
        effectPlanId: null,
        errorCode: null,
        sourceHealth: "healthy",
        receiptIds: [],
      },
      "connector",
    );
    equal(run2Outcome.status, 200, run2Outcome.body);
    equal(run2Outcome.body.record.status, "succeeded");

    const [connAfterRun2Success] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    const t2Success = connAfterRun2Success.schedule?.lastSuccessfulAt;
    assert(typeof t2Success === "string" && t2Success.length > 0, "lastSuccessfulAt must be set on success");

    // Small sleep
    await new Promise((r) => setTimeout(r, 20));

    // 3. Attempt 3: Start Run 3 (will fail)
    const run3Start = await request(
      "POST",
      "/v2/runs",
      {
        mutationId: "mut-run-3-start",
        runId: "run-3",
        connectionId: "connection-a",
        occurrenceKey: "occ-run-3",
        scheduledFor: null,
        expectedRevision: 0,
      },
      "connector",
    );
    equal(run3Start.status, 200, run3Start.body);

    const [connAfterRun3Start] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    const t3Attempt = connAfterRun3Start.schedule?.lastAttemptedAt;
    assert(typeof t3Attempt === "string" && t3Attempt > t2Success, "lastAttemptedAt must advance to T3");
    // lastSuccessfulAt remains strictly pinned at T2!
    equal(connAfterRun3Start.schedule?.lastSuccessfulAt, t2Success);

    // Report outcome 3: failed
    const run3Outcome = await request(
      "PATCH",
      "/v2/runs/run-3",
      {
        mutationId: "mut-run-3-outcome",
        expectedRevision: 1,
        status: "failed",
        effectPlanId: null,
        errorCode: "network_error",
        sourceHealth: "healthy",
        receiptIds: [],
      },
      "connector",
    );
    equal(run3Outcome.status, 200, run3Outcome.body);
    equal(run3Outcome.body.record.status, "failed");

    const [connFinal] = await admin`SELECT schedule FROM next_private.connections WHERE id='connection-a'`;
    // Final check: lastAttemptedAt advanced to T3, but lastSuccessfulAt stayed pinned at T2!
    equal(connFinal.schedule?.lastAttemptedAt, t3Attempt);
    equal(connFinal.schedule?.lastSuccessfulAt, t2Success);
    assert(
      connFinal.schedule?.lastAttemptedAt !== connFinal.schedule?.lastSuccessfulAt,
      "last_successful_run_at must be strictly distinguished from last_attempted_run_at",
    );
  });

  // Cleanup pools
  for (const p of pools) await p.end({ timeout: 2 });
  await admin.end({ timeout: 2 });
});
