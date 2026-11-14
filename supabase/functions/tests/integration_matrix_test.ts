import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { MemoryConsentStore } from "../_shared/consent.ts";
import { PostgresAuthStore } from "../_shared/postgres_auth.ts";
import { cursorScope, createSignedCursor } from "../_shared/cursor.ts";

const USER_A = "11111111-1111-4111-8111-111111111111";
const ownerScope = cursorScope({ subjectUserId: USER_A, workspaceId: "workspace-a", connectionId: null,
  grantVersion: null, projectScope: { allOwned: true, includeInbox: true, projectIds: [] } });

const USER_B = "22222222-2222-4222-8222-222222222222";
const SESSION_A = "10000000-0000-4000-8000-000000000001";
const SESSION_B = "10000000-0000-4000-8000-000000000002";
const CONNECTOR_A = "20000000-0000-4000-8000-000000000001";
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

Deno.test("NX-050: Data Integrity and Security Integration Matrix", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/tests/test_data_integrity_matrix.py with disposable database",
  );

  const admin = postgres(url, {
    max: 5,
    onnotice: () => {},
    connection: { application_name: "matrix-admin" },
  });

  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({
    keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }],
  });

  const pool = postgres(url, {
    username: "next_auth_test_login",
    max: 10,
    onnotice: () => {},
    connection: { application_name: "matrix-gateway" },
  });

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
    who: "userA" | "userB" | "connectorA" = "userA",
    extra: Record<string, unknown> = {},
  ) {
    const now = Math.floor(Date.now() / 1000);
    const sub = who === "userB" ? USER_B : USER_A;
    const sessionId = who === "connectorA"
      ? CONNECTOR_A
      : who === "userB"
      ? SESSION_B
      : SESSION_A;

    return await new SignJWT({
      role: "authenticated",
      session_id: sessionId,
      ...(who === "connectorA" ? { client_id: CLIENT } : {}),
      iss: ISSUER,
      aud: "authenticated",
      sub,
      iat: now - 1,
      exp: now + 600,
      ...extra,
    })
      .setProtectedHeader({ alg: "ES256", kid: "local" })
      .sign(pair.privateKey);
  }

  await t.step("1. Zero cross-account read or write leakage", async () => {
    await resetDatabase();
    const tokenA = await token("userA");
    const tokenB = await token("userB");

    // User A creates a task in workspace-a
    const createRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenA}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-cross-001",
          workspaceId: "workspace-a",
          entityId: "task-secret-a",
          action: "create_task",
          expectedRevision: 0,
          data: { title: "User A Confidential Task", projectId: "project-a" },
        }),
      }),
    );
    equal(createRes.status, 200);

    // User B attempts to read User A's changes feed -> 403 Forbidden
    const cursorA = await createSignedCursor(ownerScope, 0);
    const feedRes = await app(
      new Request(
        `https://synthetic.example.invalid/v2/changes?workspaceId=workspace-a&cursor=${cursorA}&limit=50`,
        {
          headers: { Authorization: `Bearer ${tokenB}` },
        },
      ),
    );
    equal(feedRes.status, 403);

    // User B attempts to read User A's snapshot -> 403 Forbidden
    const snapRes = await app(
      new Request(
        "https://synthetic.example.invalid/v2/snapshot?workspaceId=workspace-a",
        {
          headers: { Authorization: `Bearer ${tokenB}` },
        },
      ),
    );
    equal(snapRes.status, 403);

    // User B attempts to write a mutation into User A's workspace -> 403 Forbidden
    const writeRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenB}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-cross-002",
          workspaceId: "workspace-a",
          entityId: "task-tamper-b",
          action: "create_task",
          expectedRevision: 0,
          data: { title: "Malicious injection", projectId: "project-a" },
        }),
      }),
    );
    equal(writeRes.status, 403);

    // Verify task-tamper-b does NOT exist in workspace-a
    const checkRows = await admin`
      SELECT id FROM next_private.entities
      WHERE workspace_id = 'workspace-a' AND id = 'task-tamper-b'
    `;
    equal(checkRows.length, 0);
  });

  await t.step("2. Zero duplicates across repeated and concurrent operation IDs (Idempotency stress)", async () => {
    await resetDatabase();
    const tokenA = await token("userA");
    const mutationId = "mut-idemp-race-" + Date.now();
    const payload = {
      mutationId,
      workspaceId: "workspace-a",
      entityId: "task-idemp-001",
      action: "create_task",
      expectedRevision: 0,
      data: { title: "Deterministic Idempotent Task", projectId: "project-a" },
    };

    // Fire 10 parallel requests with identical mutationId and payload
    const promises = Array.from({ length: 10 }).map(() =>
      app(
        new Request("https://synthetic.example.invalid/v2/mutations", {
          method: "POST",
          headers: {
            Authorization: `Bearer ${tokenA}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(payload),
        })
      )
    );

    const responses = await Promise.all(promises);
    for (const res of responses) {
      equal(res.status, 200);
      const body = await res.json();
      equal(body.outcome, "applied");
      equal(body.entityId, "task-idemp-001");
      equal(body.mutationId, mutationId);
      equal(body.afterRevision, 1);
    }

    // Direct database assertions: exactly 1 entity, 1 receipt, 1 change event
    const entityRows = await admin`
      SELECT id, revision FROM next_private.entities
      WHERE workspace_id = 'workspace-a' AND id = 'task-idemp-001'
    `;
    equal(entityRows.length, 1);
    equal(Number(entityRows[0].revision), 1);

    const receiptRows = await admin`
      SELECT mutation_id, count(*)::int as count FROM next_private.mutation_receipts
      WHERE workspace_id = 'workspace-a' AND mutation_id = ${mutationId}
      GROUP BY mutation_id
    `;
    equal(receiptRows.length, 1);
    equal(Number(receiptRows[0].count), 1);

    const changeRows = await admin`
      SELECT entity_id, count(*)::int as count FROM next_private.change_events
      WHERE workspace_id = 'workspace-a' AND entity_id = 'task-idemp-001'
      GROUP BY entity_id
    `;
    equal(changeRows.length, 1);
    equal(Number(changeRows[0].count), 1);

    // Mismatched payload replay with SAME mutationId rejects with 409 conflict
    const mismatchRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenA}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          ...payload,
          data: { title: "Altered payload should fail", projectId: "project-a" },
        }),
      }),
    );
    equal(mismatchRes.status, 409);
    const mismatchErr = await mismatchRes.json();
    equal(mismatchErr.code, "idempotency_payload_mismatch");
  });

  await t.step("3. Two-client and two-assistant concurrent edit race & revision preservation", async () => {
    await resetDatabase();
    const tokenUser = await token("userA");
    const tokenConnector = await token("connectorA");

    // 1. Initial task creation
    const initRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenUser}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-race-init",
          workspaceId: "workspace-a",
          entityId: "task-concurrent",
          action: "create_task",
          expectedRevision: 0,
          data: { title: "Base Title", priority: "P3", projectId: "project-a" },
        }),
      }),
    );
    equal(initRes.status, 200);

    // 2. Client 1 updates title (expectedRevision: 1)
    const client1Res = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenUser}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-race-client1",
          workspaceId: "workspace-a",
          entityId: "task-concurrent",
          action: "update_task",
          expectedRevision: 1,
          data: { title: "Client 1 Updated Title" },
        }),
      }),
    );
    equal(client1Res.status, 200);
    const c1Body = await client1Res.json();
    equal(c1Body.afterRevision, 2);

    // 3. Client 2 with stale expectedRevision: 1 attempts to update priority -> 409 conflict
    const staleClient2Res = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenUser}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-race-client2-stale",
          workspaceId: "workspace-a",
          entityId: "task-concurrent",
          action: "update_task",
          expectedRevision: 1,
          data: { priority: "P1" },
        }),
      }),
    );
    equal(staleClient2Res.status, 409);
    const staleErr = await staleClient2Res.json();
    equal(staleErr.code, "revision_conflict");

    // 4. Client 2 rebases to current revision (2) and reapplies edit
    const rebasedClient2Res = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenUser}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-race-client2-rebase",
          workspaceId: "workspace-a",
          entityId: "task-concurrent",
          action: "update_task",
          expectedRevision: 2,
          data: { priority: "P1" },
        }),
      }),
    );
    equal(rebasedClient2Res.status, 200);
    const c2Body = await rebasedClient2Res.json();
    equal(c2Body.afterRevision, 3);

    // Verify task preserved Client 1's title and Client 2's priority
    const finalTaskRows = await admin`
      SELECT title, priority FROM next_private.tasks
      WHERE workspace_id = 'workspace-a' AND id = 'task-concurrent'
    `;
    equal(finalTaskRows.length, 1);
    equal(finalTaskRows[0].title, "Client 1 Updated Title");
    equal(finalTaskRows[0].priority, "P1");

    // 5. Assistant attempts write without approved effect plan -> 400 invalid_effect_plan
    const unauthAssistRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenConnector}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-assist-unauth",
          workspaceId: "workspace-a",
          entityId: "task-forbidden-proj",
          action: "create_task",
          expectedRevision: 0,
          data: { title: "Unapproved project write", projectId: "project-b" },
        }),
      }),
    );
    equal(unauthAssistRes.status, 400);
    const unauthErr = await unauthAssistRes.json();
    equal(unauthErr.code, "invalid_effect_plan");
  });

  await t.step("4. Fault injection: Write failure rollback, stale cursor 410, revoked token 403, and malformed args 400", async () => {
    await resetDatabase();
    const tokenA = await token("userA");
    const tokenConn = await token("connectorA");

    // A. Malformed request arguments -> 400 Bad Request (schema rejection)
    const malformedRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenA}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "invalid@id with spaces!",
          workspaceId: "workspace-a",
          entityId: "task-bad",
          action: "create_task",
          expectedRevision: 0,
          data: { title: "Bad ID" },
        }),
      }),
    );
    equal(malformedRes.status, 400);

    // B. Write failure rollback: invalid entity target on update non-existent entity -> 404
    const notFoundRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenA}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-fail-rollback",
          workspaceId: "workspace-a",
          entityId: "task-non-existent",
          action: "update_task",
          expectedRevision: 1,
          data: { title: "Ghost" },
        }),
      }),
    );
    equal(notFoundRes.status, 404);

    // Verify zero receipt or change event created for failed mutation
    const failedReceipts = await admin`
      SELECT * FROM next_private.mutation_receipts
      WHERE workspace_id = 'workspace-a' AND mutation_id = 'mut-fail-rollback'
    `;
    equal(failedReceipts.length, 0);

    // C. Stale cursor (> 90 days expired) -> 410 Gone
    const staleCursor = await createSignedCursor(
      ownerScope,
      0,
      new Date(Date.now() - 95 * 86400 * 1000).toISOString(),
    );
    const staleCursorRes = await app(
      new Request(
        `https://synthetic.example.invalid/v2/changes?workspaceId=workspace-a&cursor=${staleCursor}`,
        {
          headers: { Authorization: `Bearer ${tokenA}` },
        },
      ),
    );
    equal(staleCursorRes.status, 410);
    const staleErr = await staleCursorRes.json();
    equal(staleErr.code, "cursor_expired");

    // D. Revoked connection -> 403 Forbidden immediately
    await admin`
      UPDATE next_private.connections
      SET status = 'revoked', revoked_at = now()
      WHERE id = 'connection-a'
    `;

    const revokedRes = await app(
      new Request("https://synthetic.example.invalid/v2/mutations", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${tokenConn}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          mutationId: "mut-revoked-attempt",
          workspaceId: "workspace-a",
          entityId: "task-revoked",
          action: "create_task",
          expectedRevision: 0,
          data: { title: "Should be blocked by revocation", projectId: "project-a" },
        }),
      }),
    );
    equal(revokedRes.status, 403);
    const revokedErr = await revokedRes.json();
    equal(revokedErr.code, "grant_revoked");
  });

  await pool.end();
  await admin.end();
});
