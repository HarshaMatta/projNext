import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { MemoryConsentStore } from "../_shared/consent.ts";
import { type Json } from "../_shared/mutation_json.ts";
import { PostgresAuthStore } from "../_shared/postgres_auth.ts";
import {
  calculateDailySlotInstants,
  computeNextScheduledAttempt,
  evaluateConnectionHealth,
  resolveLocalToUtcInstant,
  type RunSchedule,
} from "../_shared/schedule_policy.ts";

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

// ---------------------------------------------------------------------------
// Pure Schedule Policy & DST Unit Tests
// ---------------------------------------------------------------------------

Deno.test("DST Policy: Gap advances to first valid local minute (policy-cases.json)", () => {
  // policy case: dst-gap-first-valid-minute
  const utc = resolveLocalToUtcInstant("2026-03-08T02:30", "America/New_York");
  equal(utc, "2026-03-08T07:00:00Z");
});

Deno.test("DST Policy: Fold resolves to earlier UTC instant (policy-cases.json)", () => {
  // policy case: dst-fold-earlier-instant
  const utc = resolveLocalToUtcInstant("2026-11-01T01:30", "America/New_York");
  equal(utc, "2026-11-01T05:30:00Z");
});

Deno.test("Daily slot calculation: Resolves 3 sorted UTC instants", () => {
  const slots = calculateDailySlotInstants("2026-06-15", "America/New_York", [
    "18:00",
    "09:00",
    "13:00",
  ]);
  equal(slots.length, 3);
  // EDT is UTC-4 in June
  equal(slots[0], { slot: "09:00", instantUtc: "2026-06-15T13:00:00Z" });
  equal(slots[1], { slot: "13:00", instantUtc: "2026-06-15T17:00:00Z" });
  equal(slots[2], { slot: "18:00", instantUtc: "2026-06-15T22:00:00Z" });
});

Deno.test("Next scheduled attempt: Chronological calculation with deterministic occurrence key", () => {
  const schedule: RunSchedule = {
    owner: "next",
    timeZoneId: "America/New_York",
    localWindows: ["09:00", "13:00", "18:00"],
    enabled: true,
    missedRunPolicy: "record_missed_no_catchup_after_next_window",
  };

  // Ref time: 2026-06-15T14:00:00Z (10:00 AM EDT). Next should be 13:00 (17:00:00Z)
  const refDate = new Date("2026-06-15T14:00:00Z");
  const nextAttempt = computeNextScheduledAttempt(schedule, refDate);
  assert(nextAttempt !== null);
  equal(nextAttempt.nextAttemptAt, "2026-06-15T17:00:00Z");
  equal(nextAttempt.occurrenceKey, "occ-2026-06-15-1300");
  equal(nextAttempt.slot, "13:00");
});

Deno.test("Connector Health: Distinguishes host-managed vs next-managed and evaluates status", () => {
  const providerSchedule: RunSchedule = {
    owner: "provider",
    timeZoneId: "America/New_York",
    localWindows: ["09:00", "13:00", "18:00"],
    enabled: true,
    missedRunPolicy: "record_missed_no_catchup_after_next_window",
  };

  const health = evaluateConnectionHealth(
    providerSchedule,
    "2026-06-15T13:00:00Z",
    "2026-06-15T13:00:00Z",
    [{ status: "succeeded" }],
    new Date("2026-06-15T14:00:00Z"),
  );

  equal(health.isHostManaged, true);
  equal(health.owner, "provider");
  equal(health.status, "healthy");
  equal(health.isStale, false);

  // Stale test (> 24 hours without successful run)
  const staleHealth = evaluateConnectionHealth(
    providerSchedule,
    "2026-06-17T13:00:00Z",
    "2026-06-15T13:00:00Z",
    [{ status: "failed" }, { status: "failed" }],
    new Date("2026-06-17T14:00:00Z"),
  );
  equal(staleHealth.isStale, true);
  equal(staleHealth.status, "stale");
  assert(staleHealth.staleAlert !== null);
});

// ---------------------------------------------------------------------------
// Database Integration Tests (Requires NEXT_AUTH_DATABASE_URL)
// ---------------------------------------------------------------------------

Deno.test("Milestone 4 NX-040: Run Scheduling and Connector Health UX", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  if (!url) {
    throw new Error("NEXT_AUTH_DATABASE_URL is required for scheduling integration tests");
  }

  const admin = postgres(url, {
    max: 5,
    onnotice: () => {},
    connection: { application_name: "schedule-admin" },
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
    connection: { application_name: "schedule-gateway" },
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
    const contentType = res.headers.get("content-type") ?? "";
    const resBody = contentType.includes("application/json")
      ? await res.json()
      : await res.text();
    return { status: res.status, headers: res.headers, body: resBody };
  }

  try {
    await resetDatabase();

    // 1. Configure schedule with valid 3-window schedule
    await t.step("Configure schedule advances revision and stores schedule", async () => {
      const res = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 1,
          schedule: {
            owner: "next",
            timeZoneId: "America/New_York",
            localWindows: ["09:00", "13:00", "18:00"],
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-001",
        },
        "owner",
      );

      equal(res.status, 200, res.body);
      equal(res.body.record.revision, 2);
      equal(res.body.record.schedule.owner, "next");
      equal(res.body.record.schedule.localWindows, ["09:00", "13:00", "18:00"]);
      equal(res.body.receipt.action, "configure_run_schedule");
      equal(res.body.receipt.beforeRevision, 1);
      equal(res.body.receipt.afterRevision, 2);

      // Verify idempotent replay
      const replayRes = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 1,
          schedule: {
            owner: "next",
            timeZoneId: "America/New_York",
            localWindows: ["09:00", "13:00", "18:00"],
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-001",
        },
        "owner",
      );
      equal(replayRes.status, 200);
      equal(replayRes.body.receipt.receiptId, res.body.receipt.receiptId);
    });

    // 2. Revision conflict (expectedRevision 1 when current is 2)
    await t.step("Revision mismatch returns 409 conflict", async () => {
      const res = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 1, // Current is 2
          schedule: {
            owner: "next",
            timeZoneId: "America/New_York",
            localWindows: ["09:00", "13:00", "18:00"],
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-002",
        },
        "owner",
      );
      equal(res.status, 409);
      equal(res.body.code, "revision_conflict");
    });

    // 3. Authorization: non-owner returns 403
    await t.step("Connector cannot configure schedule (403 owner_required)", async () => {
      const res = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 2,
          schedule: {
            owner: "next",
            timeZoneId: "America/New_York",
            localWindows: ["09:00", "13:00", "18:00"],
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-003",
        },
        "connector",
      );
      equal(res.status, 403);
    });

    // 4. Schema validation: duplicate windows or invalid timezone returns 400
    await t.step("Invalid schedule schemas rejected (400)", async () => {
      // Duplicate windows
      const dupRes = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 2,
          schedule: {
            owner: "next",
            timeZoneId: "America/New_York",
            localWindows: ["09:00", "09:00", "18:00"], // duplicate!
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-dup",
        },
        "owner",
      );
      equal(dupRes.status, 400);

      // Invalid timezone
      const tzRes = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 2,
          schedule: {
            owner: "next",
            timeZoneId: "Invalid/Not_A_Timezone_12345",
            localWindows: ["09:00", "13:00", "18:00"],
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-tz",
        },
        "owner",
      );
      equal(tzRes.status, 400);
    });

    // 5. Host-managed schedule (owner: "provider")
    await t.step("Host-managed schedule configured and reported", async () => {
      const res = await request(
        "PUT",
        "/v2/connections/connection-a/schedule",
        {
          expectedConnectionRevision: 2,
          schedule: {
            owner: "provider",
            timeZoneId: "UTC",
            localWindows: ["08:00", "12:00", "16:00"],
            enabled: true,
            missedRunPolicy: "record_missed_no_catchup_after_next_window",
          },
          mutationId: "mut-sched-provider",
        },
        "owner",
      );
      equal(res.status, 200);
      equal(res.body.record.schedule.owner, "provider");

      // Verify health endpoint reports host-managed
      const healthRes = await request(
        "GET",
        "/v2/connections/connection-a/health?workspaceId=workspace-a",
        undefined,
        "owner",
      );
      equal(healthRes.status, 200);
      equal(healthRes.body.isHostManaged, true);
      equal(healthRes.body.owner, "provider");
    });

    // 6. Dual Timestamps and Run Correlation: failed run is not "no changes"
    await t.step("Dual timestamps: failed run preserves lastSuccessfulAt", async () => {
      // Start run 1
      const startRes = await request(
        "POST",
        "/v2/runs",
        {
          mutationId: "mut-run-dual-1",
          runId: "run-dual-1",
          connectionId: "connection-a",
          occurrenceKey: "occ-20261110-01",
          scheduledFor: null,
          expectedRevision: 0,
        },
        "connector",
      );
      equal(startRes.status, 200);

      // Report failure
      const failRes = await request(
        "PATCH",
        "/v2/runs/run-dual-1",
        {
          mutationId: "mut-run-fail-1",
          expectedRevision: 1,
          status: "failed",
          effectPlanId: null,
          errorCode: "remote_api_unavailable",
          sourceHealth: "degraded",
          receiptIds: [],
        },
        "connector",
      );
      equal(failRes.status, 200, failRes.body);

      // Check health: lastAttemptedAt is set, lastSuccessfulAt is null
      const health1 = await request(
        "GET",
        "/v2/connections/connection-a/health?workspaceId=workspace-a",
        undefined,
        "owner",
      );
      equal(health1.status, 200);
      assert(health1.body.lastAttemptedAt !== null, "lastAttemptedAt must be set");
      equal(health1.body.lastSuccessfulAt, null);
      equal(health1.body.status, "degraded");

      // Start run 2 and succeed
      const start2 = await request(
        "POST",
        "/v2/runs",
        {
          mutationId: "mut-run-dual-2",
          runId: "run-dual-2",
          connectionId: "connection-a",
          occurrenceKey: "occ-20261110-02",
          scheduledFor: null,
          expectedRevision: 0,
        },
        "connector",
      );
      equal(start2.status, 200);

      const succRes = await request(
        "PATCH",
        "/v2/runs/run-dual-2",
        {
          mutationId: "mut-run-succ-2",
          expectedRevision: 1,
          status: "succeeded",
          effectPlanId: null,
          errorCode: null,
          sourceHealth: "healthy",
          receiptIds: [],
        },
        "connector",
      );
      equal(succRes.status, 200, succRes.body);

      const changedOutcome = await request("PATCH", "/v2/runs/run-dual-2", {
        mutationId: "mut-run-succ-2", expectedRevision: 1, status: "failed",
        effectPlanId: null, errorCode: "other", sourceHealth: "unavailable", receiptIds: [],
      }, "connector");
      equal(changedOutcome.status, 409);
      equal(changedOutcome.body.code, "idempotency_payload_mismatch");

      // Check health: both timestamps now set, status healthy
      const health2 = await request(
        "GET",
        "/v2/connections/connection-a/health?workspaceId=workspace-a",
        undefined,
        "owner",
      );
      equal(health2.status, 200);
      assert(health2.body.lastAttemptedAt !== null);
      assert(health2.body.lastSuccessfulAt !== null);
      equal(health2.body.status, "healthy");
    });

    // 7. Single Connection read (GET /v2/connections/:id)
    await t.step("GET /v2/connections/:id returns configured schedule", async () => {
      const res = await request(
        "GET",
        "/v2/connections/connection-a?workspaceId=workspace-a",
        undefined,
        "owner",
      );
      equal(res.status, 200);
      equal(res.body.id, "connection-a");
      equal(res.body.schedule.owner, "provider");
      equal(res.body.schedule.localWindows, ["08:00", "12:00", "16:00"]);
    });

    // 8. Connector can read own connection, blocked from other
    await t.step("Connector access boundaries on GET /v2/connections/:id", async () => {
      // Connector reading its own connection
      const ownRes = await request(
        "GET",
        "/v2/connections/connection-a?workspaceId=workspace-a",
        undefined,
        "connector",
      );
      equal(ownRes.status, 200);

      // Connector attempting to read nonexistent or different connection
      const otherRes = await request(
        "GET",
        "/v2/connections/connection-b?workspaceId=workspace-a",
        undefined,
        "connector",
      );
      equal(otherRes.status, 403);
    });
  } finally {
    for (const p of pools) {
      await p.end();
    }
    await admin.end();
  }
});
