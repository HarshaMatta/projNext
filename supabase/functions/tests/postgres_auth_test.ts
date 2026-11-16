import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import {
  type AccessRequest,
  AuthorizationError,
  createAuthenticator,
} from "../_shared/auth.ts";
import {
  PostgresAuthStore,
  PostgresAuthTransaction,
  type TransactionQuery,
} from "../_shared/postgres_auth.ts";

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
function barrier() {
  let release!: () => void;
  const promise = new Promise<void>((resolve) => release = resolve);
  return { promise, release };
}

Deno.test("real PostgreSQL adapter with signed JWTs", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(
    url,
    "Use tools/check_next_v2_auth.py for the isolated synthetic database",
  );
  const admin = postgres(url, {
    max: 4,
    onnotice: () => {},
    connection: { application_name: "auth-admin" },
  });
  const pools: ReturnType<typeof postgres>[] = [];
  function gateway(name: string, timeout = 5000, issuer = ISSUER) {
    const pool = postgres(url!, {
      username: "next_auth_test_login",
      max: 1,
      onnotice: () => {},
      connection: { application_name: name },
    });
    pools.push(pool);
    const store = new PostgresAuthStore(pool, timeout);
    return {
      pool,
      store,
      auth: createAuthenticator({
        issuer,
        audiences: ["authenticated"],
        keyResolver: resolver,
      }, store),
    };
  }
  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({
    keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }],
  });
  const app = gateway("auth-main");
  const seed = await Deno.readTextFile(
    new URL("./fixtures/postgres_auth_seed.sql", import.meta.url),
  );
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
      .setProtectedHeader({ alg: "ES256", kid: "local" }).sign(pair.privateKey);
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
  async function allowed(
    which: "owner" | "other" | "connector",
    input: AccessRequest,
  ) {
    return await app.auth.withAuthorization(
      await identity(which),
      input,
      (access) => access,
    );
  }
  async function cleanPool(pool = app.pool) {
    const [row] =
      await pool`SELECT current_user, current_setting('next.subject',true) subject,
      current_setting('next.workspace',true) workspace, current_setting('role') role`;
    equal(row.current_user, "next_auth_test_login");
    equal(row.role, "none");
    assert(!row.subject && !row.workspace, "Pooled tenant context leaked");
  }
  async function blocked(name: string) {
    const deadline = Date.now() + 3000;
    while (Date.now() < deadline) {
      const rows =
        await admin`SELECT pid FROM pg_stat_activity WHERE application_name = ${name}
        AND cardinality(pg_blocking_pids(pid)) > 0`;
      if (rows.length) return;
      await new Promise((resolve) => setTimeout(resolve, 5));
    }
    throw new Error("Expected real database lock barrier for " + name);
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
    await step(
      "live-session helper enforces its provider privilege boundary",
      async () => {
        const [helper] =
          await admin`SELECT pg_get_userbyid(p.proowner) owner, p.prosecdef,
          p.proconfig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
          WHERE n.nspname='next_private' AND p.proname='lock_auth_session'`;
        if (helper.owner === "postgres") {
          equal(helper.prosecdef, true);
          equal(helper.proconfig, ["search_path=pg_catalog"]);
          const [boundary] = await admin`SELECT
            has_schema_privilege('postgres','auth','USAGE WITH GRANT OPTION') usage_grant,
            has_column_privilege('postgres','auth.sessions','id','UPDATE WITH GRANT OPTION') update_grant,
            pg_has_role('next_gateway','postgres','MEMBER') assumes_owner,
            EXISTS(SELECT FROM pg_roles WHERE rolname='next_auth_reader') reader_exists,
            (SELECT count(*)::int FROM pg_policies WHERE schemaname='auth' AND tablename='sessions') policies`;
          equal(boundary, {
            usage_grant: false,
            update_grant: false,
            assumes_owner: false,
            reader_exists: false,
            policies: 0,
          });
          equal(
            (await allowed("owner", { action: "owner" })).workspaceId,
            "workspace-a",
          );
          try {
            await app.pool.begin(async (raw) => {
              const sql = raw as TransactionQuery;
              await sql`SET LOCAL ROLE next_gateway`;
              await sql`SELECT id FROM auth.sessions`;
            });
            throw new Error("Gateway read managed Auth directly");
          } catch (error) {
            assert(
              error instanceof postgres.PostgresError && error.code === "42501",
            );
          }
          return;
        }
        let called = false;
        await denies(
          async () =>
            app.auth.withAuthorization(
              await identity(),
              { action: "owner" },
              () => {
                called = true;
              },
            ),
          401,
        );
        equal(called, false);
        // Approved provider policy setup for auth.sessions and next_auth_reader
        await admin.unsafe(
          `CREATE POLICY next_auth_session_reader ON auth.sessions FOR SELECT TO next_auth_reader USING(true);
        CREATE POLICY next_auth_session_locker ON auth.sessions FOR UPDATE TO next_auth_reader USING(true) WITH CHECK(false);`,
        );
        try {
          await admin.begin(async (raw) => {
            const sql = raw as TransactionQuery;
            await sql`SET LOCAL ROLE next_auth_reader`;
            await sql`UPDATE auth.sessions SET id=id WHERE id=${OWNER}`;
          });
          throw new Error("Reader session UPDATE unexpectedly succeeded");
        } catch (error) {
          assert(
            error instanceof postgres.PostgresError && error.code === "42501",
          );
        }
        equal(
          (await admin`SELECT count(*)::int count FROM auth.sessions`)[0].count,
          3,
        );
      },
    );
    await step(
      "first-party bootstrap survives replay and rejects issuer collisions",
      async () => {
        await admin`TRUNCATE next_private.accounts CASCADE`;
        const concurrent = gateway("auth-bootstrap-concurrent");
        const owners = await Promise.all(
          [app, concurrent].map(async (target) =>
            target.auth.withAuthorization(await identity("owner", target), {
              action: "owner",
            }, (access) => access.workspaceId)
          ),
        );
        equal(owners, ["workspace-" + A, "workspace-" + A]);
        const alternateIssuer = "https://other.example.invalid/auth/v1";
        const alternate = gateway(
          "auth-bootstrap-other-issuer",
          5000,
          alternateIssuer,
        );
        const otherIdentity = await identity("owner", alternate, {
          iss: alternateIssuer,
        });
        await denies(
          () =>
            alternate.auth.withAuthorization(
              otherIdentity,
              { action: "owner" },
              () => true,
            ),
          403,
        );
        equal(
          await admin`SELECT issuer, user_id::text FROM next_private.account_identities`,
          [{ issuer: ISSUER, user_id: A }],
        );
      },
    );
    await step(
      "two users derive isolated workspace and transaction-local least-privilege role",
      async () => {
        for (
          const [who, subject, workspace] of [["owner", A, "workspace-a"], [
            "other",
            B,
            "workspace-b",
          ]] as const
        ) {
          await app.auth.withAuthorization(await identity(who), {
            action: "owner",
          }, async (access, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            equal(access.subjectUserId, subject);
            equal(access.workspaceId, workspace);
            const [row] = await tx
              .sql`SELECT current_user, current_setting('next.subject') subject, current_setting('next.workspace') workspace`;
            equal(row.current_user, "next_gateway");
            equal(row.subject, subject);
            equal(row.workspace, workspace);
            const resources = await tx
              .sql`SELECT DISTINCT workspace_id FROM next_private.tasks`;
            equal(resources.map((r) => r.workspace_id), [workspace]);
          });
          await cleanPool();
        }
      },
    );
    await step(
      "verified subject/client must exactly match authoritative live session",
      async () => {
        for (
          const overrides of [
            { sub: B },
            { session_id: "99999999-9999-4999-8999-999999999999" },
            { session_id: CONNECTOR },
            { client_id: CLIENT },
            {
              session_id: CONNECTOR,
              client_id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            },
            { session_id: CONNECTOR, client_id: CLIENT.toUpperCase() },
            {
              session_id: CONNECTOR,
              client_id: "https://client.example.invalid/metadata.json",
            },
          ]
        ) {
          const id = await identity("owner", app, overrides);
          await denies(
            () =>
              app.auth.withAuthorization(id, { action: "list" }, () => {
                throw new Error("Must not run");
              }),
            401,
          );
        }
        await cleanPool();
      },
    );
    await step(
      "HTTP denies a revoked session and another user's task before the handler",
      async () => {
        let calls = 0;
        const own = app.auth.protect(
          () => ({ action: "read", resourceIds: ["task-a"] }),
          () => {
            calls++;
            return Response.json({ permitted: true });
          },
        );
        const foreign = app.auth.protect(
          () => ({ action: "read", resourceIds: ["task-b"] }),
          () => {
            calls++;
            return Response.json({ permitted: true });
          },
        );
        const bearer = await token();
        const request = () =>
          new Request("https://local.example.invalid/v2/tasks/task-a", {
            headers: { authorization: "Bearer " + bearer },
          });
        equal((await own(request())).status, 200);
        equal(calls, 1);
        equal((await foreign(request())).status, 403);
        equal(calls, 1);
        await admin`DELETE FROM auth.sessions WHERE id=${OWNER}`;
        equal((await own(request())).status, 401);
        equal(calls, 1);
      },
    );
    await step(
      "deleted and expired provider sessions reject still-signed tokens",
      async () => {
        const id = await identity();
        await admin`UPDATE auth.sessions SET not_after = now() - interval '1 second' WHERE id = ${OWNER}`;
        await denies(
          () => app.auth.withAuthorization(id, { action: "owner" }, () => true),
          401,
        );
        await admin`DELETE FROM auth.sessions WHERE id = ${OWNER}`;
        await denies(
          () => app.auth.withAuthorization(id, { action: "owner" }, () => true),
          401,
        );
        await denies(
          () =>
            identity("owner", app, {
              exp: Math.floor(Date.now() / 1000) - 1,
              iat: Math.floor(Date.now() / 1000) - 60,
            }),
          401,
        );
      },
    );
    await step(
      "cross-user resources and workspace injection denied",
      async () => {
        await denies(
          () => allowed("owner", { action: "read", resourceIds: ["task-b"] }),
          403,
        );
        await denies(
          () => allowed("other", { action: "read", resourceIds: ["task-a"] }),
          403,
        );
        await denies(() =>
          allowed("owner", {
            action: "list",
            selectedWorkspaceId: "workspace-b",
          }), 403);
      },
    );
    await step(
      "current grants enforce project, Inbox, source/destination and session parent",
      async () => {
        await allowed("connector", {
          action: "read",
          resourceIds: ["task-a", "session-a"],
        });
        await denies(
          () =>
            allowed("connector", {
              action: "read",
              resourceIds: ["task-inbox"],
            }),
          403,
        );
        await denies(
          () =>
            allowed("connector", {
              action: "routine_write",
              resourceIds: ["task-a"],
              destinationProjectId: "project-other",
            }),
          403,
        );
        await denies(
          () =>
            allowed("connector", {
              action: "routine_write",
              resourceIds: ["task-inbox"],
              destinationProjectId: "project-a",
            }),
          403,
        );
        await allowed("connector", {
          action: "routine_write",
          resourceIds: ["task-a"],
          destinationProjectId: "project-a",
        });
        await admin`UPDATE next_private.tasks SET project_id = 'project-other' WHERE id = 'task-a'`;
        await denies(
          () =>
            allowed("connector", {
              action: "read",
              resourceIds: ["session-a"],
            }),
          403,
        );
      },
    );
    await step(
      "owner replaces grants atomically and old verified identity sees narrowing",
      async () => {
        const old = await identity("connector");
        const result = await app.auth.withAuthorization(await identity(), {
          action: "owner",
        }, (txAccess, tx) => {
          equal(txAccess.actorKind, "owner");
          assert(tx instanceof PostgresAuthTransaction);
          return tx.replaceConnectionGrant("connection-a", {
            capabilities: ["read"],
            projectIds: ["project-other"],
            includeInbox: true,
          });
        });
        equal(result, { grantVersion: 2, revision: 2 });
        await denies(
          () =>
            app.auth.withAuthorization(old, {
              action: "read",
              resourceIds: ["task-a"],
            }, () => true),
          403,
        );
        await app.auth.withAuthorization(old, {
          action: "read",
          resourceIds: ["task-inbox"],
        }, () => true);
        await denies(
          () =>
            app.auth.withAuthorization(old, {
              action: "routine_write",
              newTaskProjectId: null,
            }, () => true),
          403,
        );
      },
    );
    await step(
      "failed grant replacement rolls back parent, associations and versions",
      async () => {
        await denies(
          async () =>
            app.auth.withAuthorization(
              await identity(),
              { action: "owner" },
              async (_, tx) => {
                assert(tx instanceof PostgresAuthTransaction);
                await tx.replaceConnectionGrant("connection-a", {
                  capabilities: ["read"],
                  projectIds: ["project-b"],
                  includeInbox: false,
                });
              },
            ),
          503,
        );
        const [row] =
          await admin`SELECT grant_version::int FROM next_private.connections WHERE id='connection-a'`;
        equal(row.grant_version, 1);
        await allowed("connector", { action: "read", resourceIds: ["task-a"] });
        await cleanPool();
      },
    );
    await step("connector cannot use owner grant methods", async () => {
      await denies(
        async () =>
          app.auth.withAuthorization(await identity("connector"), {
            action: "list",
          }, async (_, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            await tx.revokeConnection("connection-a");
          }),
        503,
      );
      await allowed("connector", { action: "read", resourceIds: ["task-a"] });
    });
    await step("callback rollback and connection context cleanup", async () => {
      await denies(
        async () =>
          app.auth.withAuthorization(
            await identity(),
            { action: "owner" },
            async (_, tx) => {
              assert(tx instanceof PostgresAuthTransaction);
              await tx
                .sql`UPDATE next_private.tasks SET title='must rollback' WHERE id='task-a'`;
              throw new Error(
                "synthetic internal error with no client disclosure",
              );
            },
          ),
        503,
      );
      equal(
        (await admin`SELECT title FROM next_private.tasks WHERE id='task-a'`)[0]
          .title,
        "Synthetic A",
      );
      await cleanPool();
    });
    await step(
      "revocation atomically advances versions and blocks stale identity",
      async () => {
        const old = await identity("connector");
        const result = await app.auth.withAuthorization(await identity(), {
          action: "owner",
        }, (_, tx) => {
          assert(tx instanceof PostgresAuthTransaction);
          return tx.revokeConnection("connection-a");
        });
        equal(result, { grantVersion: 2, revision: 2 });
        await denies(
          () => app.auth.withAuthorization(old, { action: "list" }, () => true),
          403,
        );
      },
    );
    await step(
      "database lock timeout fails closed and pooled connection recovers",
      async () => {
        const fast = gateway("auth-timeout", 100);
        const entered = barrier(), release = barrier();
        const holder = admin.begin(async (raw) => {
          const sql = raw as TransactionQuery;
          await sql`SELECT id FROM next_private.connections WHERE id='connection-a' FOR UPDATE`;
          entered.release();
          await release.promise;
        });
        await entered.promise;
        try {
          await denies(
            async () =>
              fast.auth.withAuthorization(await identity("connector", fast), {
                action: "list",
              }, () => true),
            503,
          );
        } finally {
          release.release();
          await holder;
        }
        await cleanPool(fast.pool);
      },
    );
    await step(
      "statement timeout rolls back callback changes and clears pooled context",
      async () => {
        const fast = gateway("auth-statement-timeout", 100);
        await denies(
          async () =>
            fast.auth.withAuthorization(await identity("owner", fast), {
              action: "owner",
            }, async (_, tx) => {
              assert(tx instanceof PostgresAuthTransaction);
              await tx
                .sql`UPDATE next_private.tasks SET title='timeout rollback' WHERE id='task-a'`;
              await tx.sql`SELECT pg_sleep(0.3)`;
            }),
          503,
        );
        equal(
          (await admin`SELECT title FROM next_private.tasks WHERE id='task-a'`)[
            0
          ].title,
          "Synthetic A",
        );
        await cleanPool(fast.pool);
      },
    );
    await step(
      "grant revocation commits first: blocked authorization never calls callback",
      async () => {
        const revoke = gateway("revoke-first"),
          reader = gateway("read-after-revoke");
        const entered = barrier(), release = barrier();
        const revocation = revoke.auth.withAuthorization(
          await identity("owner", revoke),
          { action: "owner" },
          async (_, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            await tx.revokeConnection("connection-a");
            entered.release();
            await release.promise;
          },
        );
        await entered.promise;
        let called = false;
        const read = denies(
          async () =>
            reader.auth.withAuthorization(await identity("connector", reader), {
              action: "list",
            }, () => {
              called = true;
            }),
          403,
        );
        try {
          await blocked("read-after-revoke");
        } finally {
          release.release();
        }
        await revocation;
        await read;
        equal(called, false);
      },
    );
    await step(
      "authorization commits first: revocation waits for callback commit",
      async () => {
        const reader = gateway("read-first"),
          revoke = gateway("revoke-after-read");
        const entered = barrier(), release = barrier();
        const read = reader.auth.withAuthorization(
          await identity("connector", reader),
          { action: "routine_write", resourceIds: ["task-a"] },
          async (_, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            entered.release();
            await release.promise;
            await tx
              .sql`UPDATE next_private.tasks SET title='committed before revocation' WHERE id='task-a'`;
          },
        );
        await entered.promise;
        const revocation = revoke.auth.withAuthorization(
          await identity("owner", revoke),
          { action: "owner" },
          async (_, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            return await tx.revokeConnection("connection-a");
          },
        );
        try {
          await blocked("revoke-after-read");
        } finally {
          release.release();
        }
        await read;
        await revocation;
        equal(
          (await admin`SELECT title FROM next_private.tasks WHERE id='task-a'`)[
            0
          ].title,
          "committed before revocation",
        );
        await denies(
          async () =>
            reader.auth.withAuthorization(await identity("connector", reader), {
              action: "list",
            }, () => true),
          403,
        );
      },
    );
    await step(
      "provider deletion commits first: locked session lookup rejects",
      async () => {
        const reader = gateway("read-after-logout");
        const entered = barrier(), release = barrier();
        const logout = admin.begin(async (raw) => {
          await (raw as TransactionQuery)`DELETE FROM auth.sessions WHERE id=${CONNECTOR}`;
          entered.release();
          await release.promise;
        });
        await entered.promise;
        const read = denies(
          async () =>
            reader.auth.withAuthorization(await identity("connector", reader), {
              action: "list",
            }, () => true),
          401,
        );
        try {
          await blocked("read-after-logout");
        } finally {
          release.release();
        }
        await logout;
        await read;
      },
    );
    await step(
      "authorized callback holds provider session lock until commit",
      async () => {
        const reader = gateway("read-before-logout");
        const entered = barrier(), release = barrier();
        const read = reader.auth.withAuthorization(
          await identity("connector", reader),
          { action: "list" },
          async () => {
            entered.release();
            await release.promise;
          },
        );
        await entered.promise;
        const logout = admin`DELETE FROM auth.sessions WHERE id=${CONNECTOR}`
          .execute();
        try {
          await blocked("auth-admin");
        } finally {
          release.release();
        }
        await read;
        await logout;
        await denies(
          async () =>
            reader.auth.withAuthorization(await identity("connector", reader), {
              action: "list",
            }, () => true),
          401,
        );
      },
    );
    await step(
      "grant replacement commits first: waiting authorization rereads project associations",
      async () => {
        const owner = gateway("replace-first"),
          reader = gateway("read-after-replace");
        const entered = barrier(), release = barrier();
        const replacement = owner.auth.withAuthorization(
          await identity("owner", owner),
          { action: "owner" },
          async (_, tx) => {
            assert(tx instanceof PostgresAuthTransaction);
            await tx.replaceConnectionGrant("connection-a", {
              capabilities: ["read"],
              projectIds: ["project-other"],
              includeInbox: false,
            });
            entered.release();
            await release.promise;
          },
        );
        await entered.promise;
        const read = denies(
          async () =>
            reader.auth.withAuthorization(await identity("connector", reader), {
              action: "read",
              resourceIds: ["task-a"],
            }, () => true),
          403,
        );
        try {
          await blocked("read-after-replace");
        } finally {
          release.release();
        }
        await replacement;
        await read;
      },
    );
  } finally {
    await Promise.all(pools.map((pool) => pool.end({ timeout: 1 })));
    await admin.end({ timeout: 1 });
  }
});
