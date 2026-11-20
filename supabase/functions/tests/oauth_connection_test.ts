import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { type TransactionQuery, PostgresAuthStore } from "../_shared/postgres_auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { createOAuthConsentGateway } from "../_shared/oauth_consent.ts";
import { type OAuthProvider, SupabaseOAuthProvider } from "../_shared/oauth_provider.ts";
import { withBrowserCors } from "../_shared/browser_cors.ts";
import { canonicalJson, payloadHash, validateSchema } from "../_shared/mutation_json.ts";

function assert(value: unknown, message = "Assertion failed"): asserts value { if (!value) throw new Error(message); }
function equal(actual: unknown, expected: unknown, context = "Values differ") {
  assert(canonicalJson(actual as never) === canonicalJson(expected as never),
    `${context}: expected ${JSON.stringify(expected)}, actual ${JSON.stringify(actual)}`);
}
async function errorResponse(response: Response, status: number, code: string, context: string) {
  equal(response.status, status, context + " status");
  equal(await response.json(), { code, message: code, retryable: status === 503 }, context + " body");
}
const A = "11111111-1111-4111-8111-111111111111", B = "22222222-2222-4222-8222-222222222222";
const OWNER = "10000000-0000-4000-8000-000000000001", OTHER = "10000000-0000-4000-8000-000000000003";
const CLIENT = "dddddddd-dddd-4ddd-8ddd-dddddddddddd", CONNECTOR = "20000000-0000-4000-8000-000000000009";
const ISSUER = "https://synthetic.example.invalid/auth/v1", RESOURCE = "https://gateway.example.invalid/functions/v1/v2/mcp";
const METADATA = "https://gateway.example.invalid/functions/v1/v2/.well-known/oauth-protected-resource";
const REDIRECT = "https://chatgpt.example.invalid/oauth/callback", ORIGIN = "https://pages.example.invalid";

Deno.test("NX065 local OAuth connection, transport and canonical Inbox boundary", async (t) => {
  const url = Deno.env.get("NEXT_AUTH_DATABASE_URL");
  assert(url, "Use the disposable PostgreSQL harness");
  const admin = postgres(url, { max: 4, onnotice: () => {} });
  const pool = postgres(url, { username: "next_auth_test_login", max: 4, onnotice: () => {} });
  const pair = await generateKeyPair("ES256");
  const resolver = createLocalJWKSet({ keys: [{ ...await exportJWK(pair.publicKey), kid: "local", alg: "ES256" }] });
  const store = new PostgresAuthStore(pool);
  const auth = createAuthenticator({ issuer: ISSUER, audiences: ["authenticated"], keyResolver: resolver }, store);
  const mcpAuth = createAuthenticator({ issuer: ISSUER, audiences: [RESOURCE], keyResolver: resolver }, store);
  const seed = await Deno.readTextFile(new URL("./fixtures/postgres_auth_seed.sql", import.meta.url));
  let providerCalls = 0, failProvider = false, failDetails = false, remembered = false;
  let onApprove: (() => Promise<void>) | undefined;
  const provider: OAuthProvider = {
    details: (id) => {
      if (failDetails) throw new Error("Synthetic private provider detail must not escape");
      return Promise.resolve(remembered ? { redirectUrl: REDIRECT + "?code=synthetic" } : {
      authorizationId: id, ownerUserId: A, clientId: CLIENT, clientName: "Synthetic ChatGPT",
      redirectUri: REDIRECT, scopes: ["openid", "offline_access"],
      });
    },
    consent: async (_id, _action) => {
      providerCalls++;
      if (onApprove) await onApprove();
      if (failProvider) throw new Error("Synthetic uncertain provider response");
      return REDIRECT + "?code=synthetic";
    },
  };
  const router = withBrowserCors(createGatewayRouter(auth, undefined, {
    mcpAuth, mcp: { resourceUrl: RESOURCE, metadataUrl: METADATA, authorizationServerUrl: ISSUER, allowedOrigins: [ORIGIN] },
    oauthConsent: createOAuthConsentGateway(auth, provider),
  }), [ORIGIN]);
  async function token(overrides: Record<string, unknown> = {}) {
    const now = Math.floor(Date.now() / 1000);
    return await new SignJWT({ role: "authenticated", session_id: OWNER, iss: ISSUER, aud: "authenticated", sub: A,
      iat: now - 1, exp: now + 600, ...overrides }).setProtectedHeader({ alg: "ES256", kid: "local" }).sign(pair.privateKey);
  }
  async function call(path: string, bearer: string | null, body?: unknown, headers: Record<string, string> = {}) {
    return await router(new Request("https://attacker-host.invalid/v2" + path, {
      method: body ? "POST" : "GET", headers: { ...(bearer ? { Authorization: "Bearer " + bearer } : {}),
        "Content-Type": "application/json", ...headers }, ...(body ? { body: JSON.stringify(body) } : {}),
    }));
  }
  async function reset() {
    await admin.unsafe(seed);
    await admin`INSERT INTO auth.sessions(id,user_id,not_after,oauth_client_id) VALUES
      (${OTHER}::uuid,${A}::uuid,now()+interval '1 hour',NULL),
      (${CONNECTOR}::uuid,${A}::uuid,now()+interval '1 hour',${CLIENT}::uuid)`;
    providerCalls = 0; failProvider = false; failDetails = false; remembered = false; onApprove = undefined;
  }
  async function pending(id = "request-1") {
    const response = await call("/consent/" + id, await token()); equal(response.status, 200);
    const details = await response.json();
    return { mutationId: "grant-" + id, entityId: "connection-" + id, workspaceId: "workspace-a",
      action: "create_connection", expectedRevision: 0, data: { provider: "chatgpt", clientId: CLIENT,
        authorizationRequestId: id, consentNonce: details.consentNonce,
        grant: { capabilities: ["read", "routine_write"], projects: { projectIds: [], includeInbox: true } } } };
  }
  async function state(id = "request-1") {
    return (await admin`SELECT state FROM next_private.oauth_consents WHERE authorization_id=${id}`)[0]?.state;
  }
  async function countGrants() { return Number((await admin`SELECT count(*) AS n FROM next_private.connections WHERE client_id=${CLIENT}`)[0].n); }
  try {
    await t.step("metadata ignores request host and CORS rejects foreign origins on owner routes", async () => {
      await reset();
      const response = await call("/.well-known/oauth-protected-resource", null); equal(response.status, 200);
      const metadata = await response.json(); equal(metadata.resource, RESOURCE); equal(metadata.authorization_servers, [ISSUER]);
      const unauthorized = await call("/mcp", null, { jsonrpc: "2.0", id: 1, method: "initialize" });
      equal(unauthorized.status, 401); assert(unauthorized.headers.get("WWW-Authenticate")?.includes(METADATA));
      equal((await call("/me", await token(), undefined, { Origin: "https://evil.invalid" })).status, 403);
      const cors = await router(new Request("https://local.invalid/v2/consent/request-1/approve", { method: "OPTIONS", headers: { Origin: ORIGIN } }));
      equal(cors.status, 204); equal(cors.headers.get("Access-Control-Allow-Origin"), ORIGIN);
      equal((await call("/connections", await token(), {})).status, 405);
    });
    await t.step("nonce survives restart and is bound to owner session, account, workspace and verified client", async () => {
      await reset(); const body = await pending();
      const anotherGateway = createOAuthConsentGateway(auth, provider);
      const resumed = await anotherGateway(new Request("https://local.invalid/v2/consent/request-1", { headers: { Authorization: "Bearer " + await token() } }));
      equal((await resumed.json()).consentNonce, body.data.consentNonce);
      await errorResponse(await call("/consent/request-1/approve", await token({ session_id: OTHER }), body), 403, "forbidden", "other owner session");
      await errorResponse(await call("/consent/request-1", await token({ sub: B, session_id: "10000000-0000-4000-8000-000000000002" })), 404, "not_found", "other account");
      await errorResponse(await call("/consent/request-1/approve", await token(), { ...body, workspaceId: "workspace-b" }), 403, "forbidden", "other workspace");
      await errorResponse(await call("/consent/request-1/approve", await token(), { ...body, data: { ...body.data, clientId: "forged-client" } }), 403, "forbidden", "unverified client");
      equal(providerCalls, 0); equal(await state(), "pending"); equal(await countGrants(), 0);
    });
    await t.step("unexpected provider errors return only the safe unavailable response", async () => {
      await reset(); failDetails = true;
      await errorResponse(await call("/consent/private-provider-error", await token()), 503, "temporarily_unavailable", "unexpected provider error");
      equal(await state("private-provider-error"), undefined); equal(await countGrants(), 0); equal(providerCalls, 0);
    });
    await t.step("concurrent approval calls provider once and atomically records connection receipt and event", async () => {
      await reset(); const body = await pending();
      let release!: () => void, entered!: () => void;
      const barrier = new Promise<void>((r) => { release = r; }); const started = new Promise<void>((r) => { entered = r; });
      onApprove = async () => { entered(); await barrier; };
      const first = call("/consent/request-1/approve", await token(), body);
      let response: Response;
      try {
        const reached = await Promise.race([started.then(() => "provider"), first.then((result) => result)]);
        assert(reached === "provider", `First approval completed before provider barrier: ${reached instanceof Response ? reached.status : reached}`);
        await errorResponse(await call("/consent/request-1/approve", await token(), body), 409, "consent_restart_required", "concurrent approval");
      } finally {
        release();
        response = await first;
      }
      equal(response.status, 200); const applied = await response.json();
      equal(await countGrants(), 1); equal(providerCalls, 1); equal(await state(), "consumed");
      const retried = await call("/consent/request-1/approve", await token(), body); equal(retried.status, 200);
      equal(await retried.json(), { receipt: applied.receipt, replayed: true, reconnectRequired: true }, "exact approval replay"); equal(providerCalls, 1);
      equal(applied.receipt.payloadSha256, await payloadHash(body), "receipt canonical payload hash");
      const reordered = { data: body.data, expectedRevision: 0, action: body.action, workspaceId: body.workspaceId,
        entityId: body.entityId, mutationId: body.mutationId };
      equal(await (await call("/consent/request-1/approve", await token(), reordered)).json(),
        { receipt: applied.receipt, replayed: true, reconnectRequired: true }, "canonical key-order replay");
      await errorResponse(await call("/consent/request-1/approve", await token(), { ...body, entityId: "different" }), 409, "idempotency_payload_mismatch", "changed replay payload");
      const totals = (await admin`SELECT
        (SELECT count(*) FROM next_private.mutation_receipts WHERE mutation_id='grant-request-1') AS receipts,
        (SELECT count(*) FROM next_private.change_events WHERE entity_id='connection-request-1') AS events`)[0];
      equal(Number(totals.receipts), 1); equal(Number(totals.events), 1);
      const event = (await admin`SELECT record,jsonb_typeof(record) AS record_type FROM next_private.change_events WHERE entity_id='connection-request-1'`)[0];
      equal(event.record_type, "object", "connection event JSON type");
      validateSchema(event.record, "Connection"); equal(event.record.grant, body.data.grant); equal(event.record.id, body.entityId);
      equal(providerCalls, 1, "replays never call provider");
    });
    await t.step("provider uncertainty, expiry, denial and logout cannot enable or retry a grant", async () => {
      for (const mode of ["uncertain", "expired", "denied", "logout"]) {
        await reset(); const body = await pending();
        if (mode === "uncertain") failProvider = true;
        if (mode === "expired") await admin`UPDATE next_private.oauth_consents SET expires_at=now()-interval '1 second'`;
        if (mode === "logout") onApprove = async () => { await admin`DELETE FROM auth.sessions WHERE id=${OWNER}::uuid`; };
        const response = mode === "denied" ? await call("/consent/request-1/deny", await token(), { consentNonce: body.data.consentNonce }) :
          await call("/consent/request-1/approve", await token(), body);
        if (mode === "denied") equal(response.status, 200);
        else await errorResponse(response, 409, "consent_restart_required", mode + " approval");
        equal(await countGrants(), 0);
        const previousCalls = providerCalls;
        equal((await call("/consent/request-1/approve", await token(), body)).status, mode === "logout" ? 401 : 409);
        equal(providerCalls, previousCalls); equal(await countGrants(), 0);
      }
    });
    await t.step("committed entity collision fails finalize before grant writes and forbids provider replay", async () => {
      await reset(); const body = await pending();
      let collisionVerified = false;
      // Commit a complete competing task before returning provider approval. Finalize fails at its first entity INSERT.
      onApprove = async () => {
        await admin.begin(async (transaction) => {
          const sql = transaction as TransactionQuery;
          await sql`INSERT INTO next_private.entities(workspace_id,id,entity_type)
            VALUES ('workspace-a','connection-request-1','task')`;
          await sql`INSERT INTO next_private.tasks(workspace_id,id,sort_key,title)
            VALUES ('workspace-a','connection-request-1','a0','Competing task')`;
        });
        const committed = await admin`SELECT e.entity_type,t.title,t.sort_key FROM next_private.entities e
          JOIN next_private.tasks t USING (workspace_id,id) WHERE e.workspace_id='workspace-a' AND e.id='connection-request-1'`;
        collisionVerified = committed.length === 1 && committed[0].entity_type === "task" &&
          committed[0].title === "Competing task" && committed[0].sort_key === "a0";
      };
      const response = await call("/consent/request-1/approve", await token(), body);
      assert(collisionVerified, "Competing task must be committed and visible before provider approval returns");
      await errorResponse(response, 409, "consent_restart_required", "committed collision finalize");
      equal(await state(), "indeterminate"); equal(await countGrants(), 0);
      equal((await admin`SELECT e.entity_type,t.title,t.sort_key FROM next_private.entities e
        JOIN next_private.tasks t USING (workspace_id,id) WHERE e.workspace_id='workspace-a' AND e.id='connection-request-1'`),
        [{ entity_type: "task", title: "Competing task", sort_key: "a0" }], "competing task persists");
      equal(Number((await admin`SELECT count(*) AS n FROM next_private.mutation_receipts WHERE mutation_id='grant-request-1'`)[0].n), 0);
      equal(Number((await admin`SELECT count(*) AS n FROM next_private.change_events WHERE entity_id='connection-request-1'`)[0].n), 0);
      await errorResponse(await call("/consent/request-1/approve", await token(), body), 409, "consent_restart_required", "collision replay"); equal(providerCalls, 1);
    });
    await t.step("remembered provider consent never creates or reactivates Next grants", async () => {
      await reset(); remembered = true;
      const response = await call("/consent/remembered", await token()); equal(response.status, 200);
      equal((await response.json()).applicationGrantUnchanged, true); equal(await countGrants(), 0);
      remembered = false; const body = await pending(); equal((await call("/consent/request-1/approve", await token(), body)).status, 200);
      await admin`UPDATE next_private.connections SET status='revoked',revoked_at=now(),grant_version=grant_version+1 WHERE client_id=${CLIENT}`;
      remembered = true; equal((await call("/consent/remembered-2", await token())).status, 200);
      equal((await call("/consent/request-1/approve", await token(), body)).status, 200);
      equal(Number((await admin`SELECT count(*) AS n FROM next_private.connections WHERE client_id=${CLIENT} AND status='active'`)[0].n), 0);
    });
    await t.step("MCP resource audience, protocol, notifications and exactly-once Inbox receipts", async () => {
      await reset(); const body = await pending(); equal((await call("/consent/request-1/approve", await token(), body)).status, 200);
      const connector = await token({ session_id: CONNECTOR, client_id: CLIENT, aud: RESOURCE });
      const rpc = { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-03-26" } };
      equal((await call("/mcp", await token({ session_id: CONNECTOR, client_id: CLIENT }), rpc)).status, 401);
      equal((await call("/mcp", await token({ session_id: CONNECTOR, client_id: CLIENT, aud: "https://wrong.invalid/mcp" }), rpc)).status, 401);
      equal((await (await call("/mcp", connector, rpc)).json()).result.protocolVersion, "2025-03-26");
      equal((await call("/mcp", connector, rpc, { "MCP-Protocol-Version": "unsupported" })).status, 400);
      const notification = await call("/mcp", connector, { jsonrpc: "2.0", method: "notifications/initialized" });
      equal(notification.status, 202); equal(await notification.text(), "");
      equal((await call("/mcp", null, { jsonrpc: "2.0", method: "notifications/initialized" })).status, 401);
      const write = { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "create_task", arguments: {
        mutationId: "research-note-create", taskId: "research-notes", title: "Submit my research notes" } } };
      equal((await call("/mcp", connector, { ...write, id: undefined })).status, 400);
      const first = await (await call("/mcp", connector, write)).json(); assert(!first.result.isError);
      const second = await (await call("/mcp", connector, write)).json(); assert(!second.result.isError);
      const totals = (await admin`SELECT
        (SELECT count(*) FROM next_private.tasks WHERE id='research-notes') AS tasks,
        (SELECT count(*) FROM next_private.mutation_receipts WHERE mutation_id='research-note-create') AS receipts,
        (SELECT count(*) FROM next_private.change_events WHERE entity_id='research-notes') AS events`)[0];
      equal(Number(totals.tasks), 1); equal(Number(totals.receipts), 1); equal(Number(totals.events), 1);
      await admin`UPDATE next_private.tasks SET title='Owner correction' WHERE id='research-notes'`;
      await call("/mcp", connector, write);
      equal((await admin`SELECT title FROM next_private.tasks WHERE id='research-notes'`)[0].title, "Owner correction");
      await admin`UPDATE next_private.connections SET status='revoked',revoked_at=now(),grant_version=grant_version+1 WHERE client_id=${CLIENT}`;
      equal((await call("/mcp", connector, write)).status, 403);
    });
    await t.step("dedicated client hook preserves native claims and maps initial and refreshed client claims", async () => {
      await admin`INSERT INTO next_private.oauth_client_audiences(client_id,audience) VALUES (${CLIENT}::uuid,${RESOURCE}) ON CONFLICT DO NOTHING`;
      const event = { user_id: A, claims: { aud: "authenticated", sub: A, role: "authenticated" }, authentication_method: "oauth" };
      equal((await admin`SELECT next_private.mcp_access_token_hook(${admin.json(event)}::jsonb) AS value`)[0].value, event);
      for (const method of ["oauth", "token_refresh"]) {
        const delegated = { ...event, claims: { ...event.claims, client_id: CLIENT }, authentication_method: method };
        const result = (await admin`SELECT next_private.mcp_access_token_hook(${admin.json(delegated)}::jsonb) AS value`)[0].value;
        equal(result, { ...delegated, claims: { ...delegated.claims, aud: RESOURCE } });
      }
      const privileges = await admin`SELECT has_function_privilege('next_gateway','next_private.mcp_access_token_hook(jsonb)','EXECUTE') AS gateway,
        has_function_privilege('authenticated','next_private.mcp_access_token_hook(jsonb)','EXECUTE') AS client`;
      equal(privileges[0].gateway, false); equal(privileges[0].client, false);
      const managed = await admin`SELECT 1 FROM pg_roles WHERE rolname='supabase_auth_admin'`;
      if (managed.length) {
        const result = await admin.begin(async (transaction) => { const sql = transaction as TransactionQuery; await sql`SET LOCAL ROLE supabase_auth_admin`;
          return await sql`SELECT next_private.mcp_access_token_hook(${sql.json({ ...event, claims: { ...event.claims, client_id: CLIENT } })}::jsonb) AS value`; });
        equal(result[0].value.claims.aud, RESOURCE);
      }
    });
  } finally { await pool.end(); await admin.end(); }
});

Deno.test("Supabase provider HTTP uses documented routes, exact metadata and safe redirects", async () => {
  const requests: Request[] = [];
  let answer: unknown = { authorization_id: "request", client: { id: CLIENT, name: "ChatGPT" }, user: { id: A }, redirect_uri: REDIRECT, scope: "openid offline_access" };
  const fetcher: typeof fetch = (input, init) => { requests.push(new Request(input, init)); return Promise.resolve(Response.json(answer)); };
  const provider = new SupabaseOAuthProvider({ issuer: ISSUER, publishableKey: "sb_publishable_synthetic", siteOrigin: ORIGIN,
    allowedClientIds: [CLIENT], allowedRedirectUris: [REDIRECT] }, fetcher);
  const details = await provider.details("request", "Bearer synthetic"); assert("clientId" in details); equal(details.clientId, CLIENT);
  equal(requests[0].url, ISSUER + "/oauth/authorizations/request"); equal(requests[0].headers.get("Origin"), ORIGIN);
  answer = { redirect_url: REDIRECT + "?code=synthetic" };
  await provider.consent("request", "approve", "Bearer synthetic");
  equal(requests[1].url, ISSUER + "/oauth/authorizations/request/consent"); equal(await requests[1].json(), { action: "approve" });
  answer = { redirect_url: "https://evil.invalid/callback?code=synthetic" };
  let rejected = false; try { await provider.details("request", "Bearer synthetic"); } catch { rejected = true; } assert(rejected);
});
