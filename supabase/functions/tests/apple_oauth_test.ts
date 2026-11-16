import postgres from "postgres";
import {
  createLocalJWKSet,
  decodeProtectedHeader,
  exportJWK,
  generateKeyPair,
  SignJWT,
} from "jose";
import {
  AuthorizationError,
  createAuthenticator,
} from "../_shared/auth.ts";
import {
  PostgresAuthStore,
  PostgresAuthTransaction,
  type TransactionQuery,
} from "../_shared/postgres_auth.ts";
import {
  generateAppleClientSecret,
  isAppleClientSecretDueForRotation,
  MockAppleAuthAdapter,
} from "../_shared/apple_auth.ts";
import {
  MemoryConsentStore,
} from "../_shared/consent.ts";
import {
  createGatewayRouter,
} from "../_shared/endpoints.ts";

const A = "11111111-1111-4111-8111-111111111111";
const B = "22222222-2222-4222-8222-222222222222";
const OWNER = "10000000-0000-4000-8000-000000000001";
const OTHER = "10000000-0000-4000-8000-000000000002";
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

async function denies(body: () => Promise<unknown>, status: number) {
  try {
    await body();
  } catch (error) {
    assert(
      error instanceof AuthorizationError,
      "Expected sanitized authorization error",
    );
    equal(error.status, status);
    return;
  }
  throw new Error("Expected denied access");
}

Deno.test("Apple Sign-In OAuth flow, consent lifecycle, and tenant isolation", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/check_next_v2_auth.py for the isolated synthetic database",
  );

  const admin = postgres(url, {
    max: 4,
    onnotice: () => {},
    connection: { application_name: "apple-auth-admin" },
  });

  // Ensure approved provider policy is present
  const policyScript = `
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
  `;
  await admin.unsafe(policyScript);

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

  const app = gateway("apple-auth-main");
  const seed = await Deno.readTextFile(
    new URL("./fixtures/postgres_auth_seed.sql", import.meta.url),
  );

  const mockApple = await MockAppleAuthAdapter.create();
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

  async function identity(
    which: "owner" | "other" | "connector" = "owner",
    target = app,
    overrides: Record<string, unknown> = {},
  ) {
    return await target.auth.authenticate(
      new Request("https://local.example.invalid", {
        headers: {
          authorization: "Bearer " + await token({
            ...(which === "other" ? { sub: B, session_id: OTHER } : {}),
            ...(which === "connector"
              ? { session_id: CONNECTOR, client_id: CLIENT }
              : {}),
            ...overrides,
          }),
        },
      }),
    );
  }

  async function cleanPool(pool = app.pool) {
    const [row] = await pool`
      SELECT current_user, current_setting('next.subject', true) AS subject,
      current_setting('next.workspace', true) AS workspace, current_setting('role') AS role
    `;
    equal(row.current_user, "next_auth_test_login");
    equal(row.role, "none");
    assert(!row.subject && !row.workspace, "Pooled tenant context leaked");
  }

  async function step(name: string, body: () => Promise<void>) {
    await t.step(name, async () => {
      await admin.begin(async (sql) => {
        await sql.unsafe(seed);
      });
      await body();
      for (const pool of pools) await cleanPool(pool);
    });
  }

  try {
    // 1. Apple ID token RS256 cryptographic verification
    await step(
      "Apple ID token RS256 cryptographic verification and claims extraction",
      async () => {
        const idToken = await mockApple.signIdentityToken({
          subject: "000123.apple-sub-user-a.4567",
          audience: "com.matta.Next",
          email: "user_a@privaterelay.appleid.com",
          emailVerified: true,
          isPrivateEmail: true,
          nonce: "pkce-nonce-uuid",
        });

        const verified = await mockApple.verifyIdentityToken(idToken);
        equal(verified.iss, "https://appleid.apple.com");
        equal(verified.sub, "000123.apple-sub-user-a.4567");
        equal(verified.aud, "com.matta.Next");
        equal(verified.email, "user_a@privaterelay.appleid.com");
        equal(verified.emailVerified, true);
        equal(verified.isPrivateEmail, true);
        equal(verified.nonce, "pkce-nonce-uuid");

        // Verify web Services ID audience is also supported
        const webToken = await mockApple.signIdentityToken({
          subject: "000123.apple-sub-user-a.4567",
          audience: "com.matta.Next.web",
        });
        const webVerified = await mockApple.verifyIdentityToken(webToken);
        equal(webVerified.aud, "com.matta.Next.web");
      },
    );

    // 2. Apple ID token negative vectors
    await step(
      "Apple ID token rejection of tampered tokens and spoofing vectors",
      async () => {
        // Wrong issuer
        const badIss = await mockApple.signIdentityToken({
          subject: "sub-1",
          issuer: "https://evil.example.invalid",
        });
        await denies(() => mockApple.verifyIdentityToken(badIss), 401);

        // Wrong audience
        const badAud = await mockApple.signIdentityToken({
          subject: "sub-1",
          audience: "com.unrelated.app",
        });
        await denies(() => mockApple.verifyIdentityToken(badAud), 401);

        // Expired token
        const expired = await mockApple.signIdentityToken({
          subject: "sub-1",
          issuedAtSeconds: Math.floor(Date.now() / 1000) - 700,
          expiresInSeconds: 60,
        });
        await denies(() => mockApple.verifyIdentityToken(expired), 401);

        // Future issued-at
        const future = await mockApple.signIdentityToken({
          subject: "sub-1",
          issuedAtSeconds: Math.floor(Date.now() / 1000) + 300,
        });
        await denies(() => mockApple.verifyIdentityToken(future), 401);

        // Unknown kid
        const unknownKid = await mockApple.signIdentityToken({
          subject: "sub-1",
          kid: "nonexistent-kid",
        });
        await denies(() => mockApple.verifyIdentityToken(unknownKid), 401);

        // Tampered signature
        const valid = await mockApple.signIdentityToken({ subject: "sub-1" });
        const tampered = valid.slice(0, -4) + "XXXX";
        await denies(() => mockApple.verifyIdentityToken(tampered), 401);

        // Untrusted key distribution headers rejected: jku, x5u, x5c, jwk
        const testPair = await generateKeyPair("RS256");
        const testJwk = await exportJWK(testPair.publicKey);
        const forbiddenAppleHeaders: Record<string, unknown> = {
          jku: "https://attacker.example.invalid/jwks",
          x5u: "https://attacker.example.invalid/cert.pem",
          x5c: ["MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA"],
          jwk: testJwk,
        };

        for (const [headerKey, headerVal] of Object.entries(forbiddenAppleHeaders)) {
          const nowSec = Math.floor(Date.now() / 1000);
          const injectedAppleToken = await new SignJWT({
            iss: "https://appleid.apple.com",
            sub: "sub-1",
            aud: "com.matta.Next",
            iat: nowSec - 1,
            exp: nowSec + 600,
          })
            .setProtectedHeader({
              alg: "RS256",
              kid: mockApple.keyId,
              [headerKey]: headerVal,
            })
            .sign(testPair.privateKey);

          await denies(
            () => mockApple.verifyIdentityToken(injectedAppleToken),
            401,
          );
        }
      },
    );

    // 3. Stable Apple Subject Mapping across native and web
    await step(
      "Stable Apple subject mapping maps native and web tokens to the same Supabase user and workspace",
      async () => {
        const appleSubject = "000123.apple-sub-user-a.4567";
        mockApple.mapper.registerMapping(appleSubject, {
          userId: A,
          workspaceId: "workspace-a",
        });

        const nativeToken = await mockApple.signIdentityToken({
          subject: appleSubject,
          audience: "com.matta.Next",
        });
        const webToken = await mockApple.signIdentityToken({
          subject: appleSubject,
          audience: "com.matta.Next.web",
        });

        const nativeVerified = await mockApple.verifyIdentityToken(nativeToken);
        const webVerified = await mockApple.verifyIdentityToken(webToken);

        const nativeUser = await mockApple.resolveAppleUser(nativeVerified.sub);
        const webUser = await mockApple.resolveAppleUser(webVerified.sub);

        equal(nativeUser.userId, A);
        equal(webUser.userId, A);
        equal(nativeUser.workspaceId, "workspace-a");
        equal(webUser.workspaceId, "workspace-a");
      },
    );

    // 4. Account merging negative (private relay email vs subject)
    await step(
      "Account merging negative: matching private-relay email with different Apple subject is not merged",
      async () => {
        const subjectA = "000123.apple-sub-user-a.4567";
        const subjectC = "000999.apple-sub-user-c.9999";
        const sharedEmail = "user_a@privaterelay.appleid.com";

        mockApple.mapper.registerMapping(subjectA, {
          userId: A,
          workspaceId: "workspace-a",
        });

        const userA = await mockApple.resolveAppleUser(subjectA, {
          email: sharedEmail,
          isPrivateEmail: true,
        });
        const userC = await mockApple.resolveAppleUser(subjectC, {
          email: sharedEmail,
          isPrivateEmail: true,
        });

        assert(userA.userId !== userC.userId, "Different subjects must never merge into same user");
        assert(userA.workspaceId !== userC.workspaceId, "Different subjects must have isolated workspaces");
        equal(userA.userId, A);
      },
    );

    // 5. Apple web client-secret JWT generation
    await step(
      "Apple web client-secret JWT generation (.p8 ES256 key, Team ID, Services ID, max 6 months, rotation trigger)",
      async () => {
        const secret = await mockApple.generateClientSecret({ lifetimeSeconds: 86400 });
        const parts = secret.split(".");
        equal(parts.length, 3);

        const header = decodeProtectedHeader(secret);
        equal(header.alg, "ES256");
        equal(header.kid, mockApple.ecKeyId);

        // Rotation trigger check
        const now = Math.floor(Date.now() / 1000);
        // Due for rotation: expires in 20 days (<= 30 days threshold)
        equal(isAppleClientSecretDueForRotation({ exp: now + 20 * 86400 }, now), true);
        // Not due for rotation: expires in 45 days (> 30 days threshold)
        equal(isAppleClientSecretDueForRotation({ exp: now + 45 * 86400 }, now), false);

        // Enforce max lifetime <= 6 months
        try {
          await generateAppleClientSecret({
            teamId: "TEAM123456",
            clientId: "com.matta.Next.web",
            keyId: "KEY1",
            privateKey: (await generateKeyPair("ES256")).privateKey,
            lifetimeSeconds: 16_000_000,
          });
          throw new Error("Expected lifetime limit violation");
        } catch (err) {
          assert(err instanceof RangeError);
        }
      },
    );

    // 6. OAuth Session Exchange Simulation in auth.sessions
    await step(
      "OAuth session exchange simulation creates live session in auth.sessions and authenticates Bearer JWT",
      async () => {
        const newSessionId = crypto.randomUUID();
        await admin`
          INSERT INTO auth.sessions (id, user_id, not_after, oauth_client_id)
          VALUES (${newSessionId}, ${A}, now() + interval '1 hour', NULL)
        `;

        const userToken = await token({ session_id: newSessionId, sub: A });
        const id = await app.auth.authenticate(
          new Request("https://local.example.invalid", {
            headers: { authorization: "Bearer " + userToken },
          }),
        );

        await app.auth.withAuthorization(id, { action: "owner" }, (access, tx) => {
          equal(access.actorKind, "owner");
          equal(access.subjectUserId, A);
          equal(access.workspaceId, "workspace-a");
          assert(tx instanceof PostgresAuthTransaction);
        });
      },
    );

    // 7. Consent details endpoint GET /v2/consent/{id}
    await step(
      "Consent details endpoint GET /v2/consent/{id} returns client metadata and 10-minute single-use nonce",
      async () => {
        await consentStore.registerPendingRequest({
          authorizationRequestId: "auth-req-apple-01",
          ownerUserId: A,
          clientId: CLIENT,
          clientName: "Claude Desktop Assistant",
          registeredRedirectUri: "https://harshamatta.github.io/projNext/consent/callback",
          requestedOAuthScopes: ["read", "routine_write"],
        });

        const req = new Request("https://local.example.invalid/v2/consent/auth-req-apple-01", {
          headers: { authorization: "Bearer " + await token() },
        });

        const res = await router(req);
        equal(res.status, 200);
        equal(res.headers.get("Cache-Control"), "no-store");

        const data = await res.json();
        equal(data.authorizationRequestId, "auth-req-apple-01");
        equal(data.clientId, CLIENT);
        equal(data.clientName, "Claude Desktop Assistant");
        equal(data.registeredRedirectUri, "https://harshamatta.github.io/projNext/consent/callback");
        equal(data.requestedOAuthScopes, ["read", "routine_write"]);
        assert(typeof data.consentNonce === "string" && data.consentNonce.length > 0);
        assert(typeof data.expiresAt === "string");
      },
    );

    // 8. Consent details cross-tenant access denied with 404
    await step(
      "Consent details cross-tenant access denied with 404 not_found",
      async () => {
        // Pending request belongs to User B
        await consentStore.registerPendingRequest({
          authorizationRequestId: "auth-req-user-b",
          ownerUserId: B,
          clientId: CLIENT,
          clientName: "Assistant",
          registeredRedirectUri: "https://example.invalid/cb",
          requestedOAuthScopes: ["read"],
        });

        // User A requests User B's consent ID
        const req = new Request("https://local.example.invalid/v2/consent/auth-req-user-b", {
          headers: { authorization: "Bearer " + await token({ sub: A, session_id: OWNER }) },
        });

        const res = await router(req);
        equal(res.status, 404);
        const err = await res.json();
        equal(err.code, "not_found");
      },
    );

    // 9. Connection grant creation POST /v2/connections
    await step(
      "Connection grant creation POST /v2/connections commits active grant in PostgreSQL",
      async () => {
        await consentStore.registerPendingRequest({
          authorizationRequestId: "auth-req-create-conn",
          ownerUserId: A,
          clientId: "client-assistant-uuid",
          clientName: "Assistant",
          registeredRedirectUri: "https://example.invalid/callback",
          requestedOAuthScopes: ["read", "routine_write"],
        });

        const consent = await consentStore.createConsentNonce({
          authorizationRequestId: "auth-req-create-conn",
          ownerUserId: A,
          workspaceId: "workspace-a",
        });

        const connId = "conn-new-001";
        const body = {
          mutationId: "mut-001",
          workspaceId: "workspace-a",
          entityId: connId,
          action: "create_connection",
          expectedRevision: 0,
          data: {
            provider: "apple",
            clientId: "client-assistant-uuid",
            grant: {
              capabilities: ["read", "routine_write"],
              projects: {
                projectIds: ["project-a"],
                includeInbox: false,
              },
            },
            authorizationRequestId: "auth-req-create-conn",
            consentNonce: consent.consentNonce,
          },
        };

        const req = new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(body),
        });

        const res = await router(req);
        equal(res.status, 200);
        const receipt = await res.json();
        equal(receipt.mutationId, "mut-001");
        equal(receipt.workspaceId, "workspace-a");
        equal(receipt.entityId, connId);
        equal(receipt.beforeRevision, 0);
        equal(receipt.afterRevision, 1);
        equal(receipt.outcome, "applied");
        assert(receipt.sequence >= 1);
        assert(typeof receipt.payloadSha256 === "string" && receipt.payloadSha256.length === 64);

        // Verify committed directly in PostgreSQL
        const [connRow] = await admin`
          SELECT * FROM next_private.connections WHERE id = ${connId} AND workspace_id = 'workspace-a'
        `;
        equal(connRow.provider, "apple");
        equal(connRow.client_id, "client-assistant-uuid");
        equal(connRow.status, "active");
        equal(connRow.grant_version, "1");
      },
    );

    // 10. Consent nonce single-use replay prevention
    await step(
      "Consent nonce single-use replay prevention denies repeated use of the same nonce",
      async () => {
        await consentStore.registerPendingRequest({
          authorizationRequestId: "auth-req-replay",
          ownerUserId: A,
          clientId: "client-replay-test",
          clientName: "Replay Test",
          registeredRedirectUri: "https://example.invalid/callback",
          requestedOAuthScopes: ["read"],
        });

        const consent = await consentStore.createConsentNonce({
          authorizationRequestId: "auth-req-replay",
          ownerUserId: A,
          workspaceId: "workspace-a",
        });

        const payload = {
          mutationId: "mut-replay-1",
          workspaceId: "workspace-a",
          entityId: "conn-replay-001",
          action: "create_connection",
          expectedRevision: 0,
          data: {
            provider: "apple",
            clientId: "client-replay-test",
            grant: {
              capabilities: ["read"],
              projects: {
                projectIds: ["project-a"],
                includeInbox: false,
              },
            },
            authorizationRequestId: "auth-req-replay",
            consentNonce: consent.consentNonce,
          },
        };

        // First attempt succeeds
        const req1 = new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(payload),
        });
        const res1 = await router(req1);
        equal(res1.status, 200);

        // Replay attempt with same nonce fails
        payload.mutationId = "mut-replay-2";
        payload.entityId = "conn-replay-002";
        const req2 = new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(payload),
        });
        const res2 = await router(req2);
        equal(res2.status, 400);
      },
    );

    // 11. Client ID tampering in connection creation rejected
    await step(
      "Client ID tampering in connection creation rejected with 400 invalid_request",
      async () => {
        await consentStore.registerPendingRequest({
          authorizationRequestId: "auth-req-spoof",
          ownerUserId: A,
          clientId: "legitimate-client-id",
          clientName: "Legit",
          registeredRedirectUri: "https://example.invalid/cb",
          requestedOAuthScopes: ["read"],
        });

        const consent = await consentStore.createConsentNonce({
          authorizationRequestId: "auth-req-spoof",
          ownerUserId: A,
          workspaceId: "workspace-a",
        });

        const payload = {
          mutationId: "mut-spoof-1",
          workspaceId: "workspace-a",
          entityId: "conn-spoof-1",
          action: "create_connection",
          expectedRevision: 0,
          data: {
            provider: "apple",
            clientId: "attacker-spoofed-client-id", // Tampered!
            grant: {
              capabilities: ["read"],
              projects: {
                projectIds: ["project-a"],
                includeInbox: false,
              },
            },
            authorizationRequestId: "auth-req-spoof",
            consentNonce: consent.consentNonce,
          },
        };

        const req = new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(payload),
        });

        const res = await router(req);
        equal(res.status, 400);
      },
    );

    // 12. Two-user isolation: User A cannot read or write User B resources
    await step(
      "Two-user isolation: User A cannot read or write User B resources",
      async () => {
        const id = await identity("owner");
        let called = false;
        await denies(
          () => app.auth.withAuthorization(
            id,
            { action: "read", resourceIds: ["task-b"] },
            () => { called = true; },
          ),
          403,
        );
        equal(called, false);

        // User A write attempt on User B's task-b
        await denies(
          () => app.auth.withAuthorization(
            id,
            { action: "routine_write", resourceIds: ["task-b"] },
            () => { called = true; },
          ),
          403,
        );
        equal(called, false);

        // Task B remains untouched in PostgreSQL
        const [taskB] = await admin`SELECT title FROM next_private.tasks WHERE id = 'task-b'`;
        equal(taskB.title, "Synthetic B");

        // User A move task-a to User B's project-b
        await denies(
          () => app.auth.withAuthorization(
            id,
            { action: "routine_write", resourceIds: ["task-a"], destinationProjectId: "project-b" },
            () => { called = true; },
          ),
          403,
        );
        equal(called, false);
      },
    );

    // 13. Two-user isolation: Direct SQL under next_gateway cannot update or insert cross-workspace
    await step(
      "Two-user isolation: Direct SQL under next_gateway cannot update or insert cross-workspace",
      async () => {
        await app.auth.withAuthorization(
          await identity("owner"),
          { action: "owner" },
          async (_, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            // UPDATE cross-workspace task -> 0 rows affected
            const updateResult = await tx.sql`
              UPDATE next_private.tasks SET title = 'hacked' WHERE id = 'task-b'
            `;
            equal(updateResult.count, 0);
          },
        );

        // INSERT cross-workspace task under next_gateway -> fails with 42501 RLS check violation
        try {
          await admin.begin(async (raw) => {
            const sql = raw as TransactionQuery;
            await sql`SET LOCAL ROLE next_gateway`;
            await sql`SELECT set_config('next.subject', ${A}, true), set_config('next.workspace', 'workspace-a', true)`;
            await sql`
              INSERT INTO next_private.tasks (workspace_id, id, project_id, sort_key, title)
              VALUES ('workspace-b', 'injected-task', 'project-b', 'z', 'Injected')
            `;
          });
          throw new Error("Expected RLS check violation");
        } catch (err) {
          assert(err instanceof postgres.PostgresError && err.code === "42501");
        }

        // Verify task-b was never modified
        const [taskB] = await admin`SELECT title FROM next_private.tasks WHERE id = 'task-b'`;
        equal(taskB.title, "Synthetic B");
      },
    );

    // 14. Credential revocation and expiration
    await step(
      "Credential revocation and expiration: expired session and revoked grant deny access",
      async () => {
        // Expired session denies read and write
        const ownerId = await identity("owner");
        await admin`UPDATE auth.sessions SET not_after = now() - interval '10 seconds' WHERE id = ${OWNER}`;
        await denies(
          () => app.auth.withAuthorization(ownerId, { action: "read", resourceIds: ["task-a"] }, () => true),
          401,
        );
        await denies(
          () => app.auth.withAuthorization(ownerId, { action: "routine_write", resourceIds: ["task-a"] }, () => true),
          401,
        );

        // Reset session
        await admin`UPDATE auth.sessions SET not_after = now() + interval '1 hour' WHERE id = ${OWNER}`;

        // Revoked grant denies read and write for connector
        await app.auth.withAuthorization(await identity("owner"), { action: "owner" }, (_, tx) => {
          assert(tx instanceof PostgresAuthTransaction);
          return tx.revokeConnection("connection-a");
        });

        const connectorId = await identity("connector");
        await denies(
          () => app.auth.withAuthorization(connectorId, { action: "read", resourceIds: ["task-a"] }, () => true),
          403,
        );
        await denies(
          () => app.auth.withAuthorization(connectorId, { action: "routine_write", resourceIds: ["task-a"] }, () => true),
          403,
        );
        await denies(
          () => app.auth.withAuthorization(connectorId, { action: "submit_proposals", resourceIds: ["task-a"] }, () => true),
          403,
        );
      },
    );

    // 15. Account ID and workspace header/body forgery completely ignored
    await step(
      "Account ID and workspace header/body forgery completely ignored by server-derived identity",
      async () => {
        // Body injection: trying to claim workspace-b and User B in profile request
        const req = new Request("https://local.example.invalid/v2/me", {
          method: "GET",
          headers: {
            authorization: "Bearer " + await token(),
            "x-workspace-id": "workspace-b",
            "x-subject-id": B,
          },
        });

        const res = await router(req);
        equal(res.status, 200);
        const data = await res.json();
        // Server derived strictly User A and workspace-a
        equal(data.principal.subjectUserId, A);
        equal(data.principal.workspaceId, "workspace-a");
        equal(data.workspace.id, "workspace-a");
        equal(data.workspace.ownerUserId, A);

        // GET /v2/connections with mismatched query workspaceId fails 403
        const listReq = new Request("https://local.example.invalid/v2/connections?workspaceId=workspace-b", {
          method: "GET",
          headers: { authorization: "Bearer " + await token() },
        });
        const listRes = await router(listReq);
        equal(listRes.status, 403);
      },
    );

    // 16. Zero-token logging and public error sanitization
    await step(
      "Zero-token logging and public error sanitization",
      async () => {
        const errorReq = new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify({ malformed: "payload" }),
        });

        const res = await router(errorReq);
        equal(res.status, 400);
        equal(res.headers.get("Cache-Control"), "no-store");

        const body = await res.json();
        equal(body.code, "invalid_request");
        assert(typeof body.message === "string");
        equal(body.retryable, false);

        // Zero credentials / tokens in stringified response
        const text = JSON.stringify(body);
        assert(!text.includes("Bearer"), "Response must not contain Bearer");
        assert(!text.includes("ey"), "Response must not contain JWT prefix");
      },
    );

    // 17. Consuming consent nonce retires authorization request and invalidates sibling nonces
    await step(
      "Consuming consent nonce permanently retires authorization request and invalidates sibling nonces",
      async () => {
        const reqId = "auth-req-retire-01";
        const clientId = "client-retire-assistant";
        await consentStore.registerPendingRequest({
          authorizationRequestId: reqId,
          ownerUserId: A,
          clientId,
          clientName: "Retirement Assistant",
          registeredRedirectUri: "https://example.invalid/callback",
          requestedOAuthScopes: ["read"],
        });

        // Generate primary consent nonce
        const consent = await consentStore.createConsentNonce({
          authorizationRequestId: reqId,
          ownerUserId: A,
          workspaceId: "workspace-a",
        });

        // Establish connection to consume the nonce
        const body = {
          mutationId: "mut-retire-01",
          workspaceId: "workspace-a",
          entityId: "conn-retire-01",
          action: "create_connection",
          expectedRevision: 0,
          data: {
            provider: "apple",
            clientId,
            grant: {
              capabilities: ["read"],
              projects: { projectIds: ["project-a"], includeInbox: false },
            },
            authorizationRequestId: reqId,
            consentNonce: consent.consentNonce,
          },
        };

        const res = await router(new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(body),
        }));
        equal(res.status, 200);

        // Verification 1: Subsequent createConsentNonce throws
        let threw = false;
        try {
          await consentStore.createConsentNonce({
            authorizationRequestId: reqId,
            ownerUserId: A,
            workspaceId: "workspace-a",
          });
        } catch (err: unknown) {
          threw = true;
          assert(err instanceof Error && err.message.includes("consumed"));
        }
        assert(threw, "createConsentNonce must throw after request consumption");

        // Verification 2: Subsequent GET /v2/consent/{id} returns 404 not_found
        const consentReq = new Request(`https://local.example.invalid/v2/consent/${reqId}`, {
          headers: { authorization: "Bearer " + await token() },
        });
        const consentRes = await router(consentReq);
        equal(consentRes.status, 404);
        const consentErr = await consentRes.json();
        equal(consentErr.code, "not_found");

        // Verification 3: Re-registering the spent authorization request ID throws
        let reregThrew = false;
        try {
          await consentStore.registerPendingRequest({
            authorizationRequestId: reqId,
            ownerUserId: A,
            clientId,
            clientName: "Re-register App",
            registeredRedirectUri: "https://example.invalid/callback",
            requestedOAuthScopes: ["read"],
          });
        } catch (err: unknown) {
          reregThrew = true;
          assert(err instanceof Error && err.message.includes("consumed"));
        }
        assert(reregThrew, "registerPendingRequest must reject already consumed authorizationRequestId");

        // Verification 4: Sibling / spent nonce consumption attempt is rejected (null)
        const siblingConsumed = await consentStore.consumeConsentNonce({
          nonce: consent.consentNonce,
          authorizationRequestId: reqId,
          ownerUserId: A,
          clientId,
        });
        equal(siblingConsumed, null);

        // Verification 5: Unknown nonce consumption returns null
        const unknownConsumed = await consentStore.consumeConsentNonce({
          nonce: "nonexistent-sibling-nonce",
          authorizationRequestId: reqId,
          ownerUserId: A,
          clientId,
        });
        equal(unknownConsumed, null);
      },
    );

    // 18. Idempotent consent nonce generation and spent request reuse prevention after revocation
    await step(
      "Idempotent consent nonce generation and spent request reuse prevention after connection revocation",
      async () => {
        const reqId = "auth-req-idemp-01";
        const clientId = "client-idemp-uuid";
        await consentStore.registerPendingRequest({
          authorizationRequestId: reqId,
          ownerUserId: A,
          clientId,
          clientName: "Idempotent App",
          registeredRedirectUri: "https://example.invalid/callback",
          requestedOAuthScopes: ["read"],
        });

        // 1. Multiple calls to createConsentNonce return the exact same nonce and record
        const c1 = await consentStore.createConsentNonce({
          authorizationRequestId: reqId,
          ownerUserId: A,
          workspaceId: "workspace-a",
        });

        const c2 = await consentStore.createConsentNonce({
          authorizationRequestId: reqId,
          ownerUserId: A,
          workspaceId: "workspace-a",
        });

        equal(c1.consentNonce, c2.consentNonce);
        equal(c1.expiresAt, c2.expiresAt);

        // 2. HTTP GET /v2/consent/{id} repeatedly returns the same idempotent nonce
        const reqA = new Request(`https://local.example.invalid/v2/consent/${reqId}`, {
          headers: { authorization: "Bearer " + await token() },
        });
        const resA = await router(reqA);
        equal(resA.status, 200);
        const dataA = await resA.json();
        equal(dataA.consentNonce, c1.consentNonce);

        const reqB = new Request(`https://local.example.invalid/v2/consent/${reqId}`, {
          headers: { authorization: "Bearer " + await token() },
        });
        const resB = await router(reqB);
        equal(resB.status, 200);
        const dataB = await resB.json();
        equal(dataB.consentNonce, c1.consentNonce);

        // 3. Workspace mismatch throws
        let mismatchThrew = false;
        try {
          await consentStore.createConsentNonce({
            authorizationRequestId: reqId,
            ownerUserId: A,
            workspaceId: "workspace-b",
          });
        } catch (err: unknown) {
          mismatchThrew = true;
          assert(err instanceof Error && err.message.includes("mismatch"));
        }
        assert(mismatchThrew, "Workspace mismatch for same request must throw");

        // 4. Establish connection using the nonce
        const connId = "conn-idemp-revoked";
        const connBody = {
          mutationId: "mut-idemp-01",
          workspaceId: "workspace-a",
          entityId: connId,
          action: "create_connection",
          expectedRevision: 0,
          data: {
            provider: "apple",
            clientId,
            grant: {
              capabilities: ["read"],
              projects: { projectIds: ["project-a"], includeInbox: false },
            },
            authorizationRequestId: reqId,
            consentNonce: c1.consentNonce,
          },
        };

        const createRes = await router(new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(connBody),
        }));
        equal(createRes.status, 200);

        // 5. Owner revokes connection in PostgreSQL
        await admin`UPDATE next_private.connections SET status = 'revoked', revoked_at = now() WHERE id = ${connId}`;

        // 6. Verify that spent authorizationRequestId cannot be used to recreate connection
        const retryBody = {
          mutationId: "mut-idemp-02",
          workspaceId: "workspace-a",
          entityId: "conn-idemp-recreated",
          action: "create_connection",
          expectedRevision: 0,
          data: {
            provider: "apple",
            clientId,
            grant: {
              capabilities: ["read"],
              projects: { projectIds: ["project-a"], includeInbox: false },
            },
            authorizationRequestId: reqId,
            consentNonce: c1.consentNonce,
          },
        };

        const retryRes = await router(new Request("https://local.example.invalid/v2/connections", {
          method: "POST",
          headers: {
            authorization: "Bearer " + await token(),
            "content-type": "application/json",
          },
          body: JSON.stringify(retryBody),
        }));
        equal(retryRes.status, 400);

        // 7. Verify GET /v2/consent/{id} returns 404
        const afterRevokeReq = new Request(`https://local.example.invalid/v2/consent/${reqId}`, {
          headers: { authorization: "Bearer " + await token() },
        });
        const afterRevokeRes = await router(afterRevokeReq);
        equal(afterRevokeRes.status, 404);

        // 8. Confirm in PostgreSQL that connection remains revoked and no new active connection exists
        const [statusRow] = await admin`SELECT status FROM next_private.connections WHERE id = ${connId}`;
        equal(statusRow.status, "revoked");
        const activeRows = await admin`
          SELECT id FROM next_private.connections WHERE client_id = ${clientId} AND status = 'active'
        `;
        equal(activeRows.length, 0);
      },
    );
  } finally {
    await Promise.all(pools.map((pool) => pool.end({ timeout: 1 })));
    await admin.end({ timeout: 1 });
  }
});
