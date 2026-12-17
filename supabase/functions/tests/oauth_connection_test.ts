import postgres from "postgres";
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import { createAuthenticator } from "../_shared/auth.ts";
import { type TransactionQuery, PostgresAuthStore } from "../_shared/postgres_auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { createOAuthConsentGateway } from "../_shared/oauth_consent.ts";
import { loadOAuthClients, type OAuthProvider, SupabaseOAuthProvider } from "../_shared/oauth_provider.ts";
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
const GEMINI = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee", GEMINI_SESSION = "20000000-0000-4000-8000-000000000010";
const GEMINI_REDIRECT = "https://gemini.example.invalid/oauth/callback";
const MUSE = "ffffffff-ffff-4fff-8fff-ffffffffffff", MUSE_SESSION = "20000000-0000-4000-8000-000000000011";
const MUSE_REDIRECT = "https://agent.meta.ai/api/hatch/oauth/callback";
const providerConfig = { issuer: ISSUER, publishableKey: "sb_publishable_synthetic", siteOrigin: ORIGIN };
const chatgptRegistration = {
  clientId: CLIENT, provider: "chatgpt", displayName: "ChatGPT", redirectUris: [REDIRECT], enabled: true,
};
const geminiRegistration = {
  clientId: GEMINI, provider: "gemini", displayName: "Gemini", redirectUris: [GEMINI_REDIRECT], enabled: true,
};
const museRegistration = {
  clientId: MUSE, provider: "muse", displayName: "Muse", redirectUris: [MUSE_REDIRECT], enabled: true,
};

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
    permitsBinding: (clientId, redirectUri, provider) =>
      clientId === CLIENT && redirectUri === REDIRECT && provider === "chatgpt",
    details: (id) => {
      if (failDetails) throw new Error("Synthetic private provider detail must not escape");
      return Promise.resolve(remembered ? { redirectUrl: REDIRECT + "?code=synthetic" } : {
      authorizationId: id, ownerUserId: A, clientId: CLIENT, clientName: "Synthetic ChatGPT", provider: "chatgpt",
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
    await t.step("NX092 fresh Gemini and Muse consent requires the exact Inbox grant and preserves historical receipts", async () => {
      const registrations = [chatgptRegistration, geminiRegistration, museRegistration];
      const upstream: typeof fetch = (input, init) => {
        const path = new URL(new Request(input, init).url).pathname.split("/");
        const authorizationId = path[5];
        const registration = registrations.find((client) => authorizationId.startsWith(client.provider + "-"));
        assert(registration, "Synthetic request must identify a registered client");
        if (path[6] === "consent") {
          equal(JSON.parse(String(init?.body)).action, "approve");
          providerCalls++;
          return Promise.resolve(Response.json({ redirect_url: registration.redirectUris[0] + "?code=synthetic" }));
        }
        return Promise.resolve(Response.json({ authorization_id: authorizationId, user: { id: A },
          client: { id: registration.clientId, name: "Untrusted display label" },
          redirect_uri: registration.redirectUris[0], scope: "openid" }));
      };
      const oauth = new SupabaseOAuthProvider({ ...providerConfig, clients: registrations }, upstream);
      const consent = createOAuthConsentGateway(auth, oauth);
      async function send(id: string, body?: unknown, bearer?: string) {
        return await consent(new Request("https://local.invalid/v2/consent/" + id + (body ? "/approve" : ""), {
          method: body ? "POST" : "GET", headers: { Authorization: "Bearer " + (bearer ?? await token()), "Content-Type": "application/json" },
          ...(body ? { body: JSON.stringify(body) } : {}),
        }));
      }
      async function requestGrant(id: string) {
        const response = await send(id); equal(response.status, 200);
        const details = await response.json();
        return { workspaceId: "workspace-a", entityId: id, mutationId: "grant-" + id, expectedRevision: 0,
          action: "create_connection", data: { provider: details.provider, clientId: details.clientId,
            authorizationRequestId: id, consentNonce: details.consentNonce,
            grant: { capabilities: ["read", "routine_write"], projects: { projectIds: [] as string[], includeInbox: true } } } };
      }
      async function savedGrant(id: string) {
        const rows = await admin`SELECT capabilities,include_inbox,
          ARRAY(SELECT project_id FROM next_private.connection_projects WHERE connection_id=${id} ORDER BY project_id) AS project_ids
          FROM next_private.connections WHERE id=${id}`;
        equal(rows.length, 1);
        return { capabilities: rows[0].capabilities, projects: { projectIds: rows[0].project_ids, includeInbox: rows[0].include_inbox } };
      }
      async function totals(id: string) {
        return (await admin`SELECT
          (SELECT count(*)::int FROM next_private.connections WHERE id=${id}) AS connections,
          (SELECT count(*)::int FROM next_private.entities WHERE id=${id}) AS entities,
          (SELECT count(*)::int FROM next_private.mutation_receipts WHERE mutation_id=${"grant-" + id}) AS receipts,
          (SELECT count(*)::int FROM next_private.change_events WHERE entity_id=${id}) AS events`)[0];
      }
      const exact = { capabilities: ["read", "routine_write"], projects: { projectIds: [] as string[], includeInbox: true } };
      const broad = { capabilities: ["read", "routine_write", "submit_proposals"],
        projects: { projectIds: ["project-a"], includeInbox: false } };
      const invalid: [string, typeof exact][] = [
        ["project", { ...exact, projects: { projectIds: ["project-a"], includeInbox: true } }],
        ["no-inbox", { ...exact, projects: { projectIds: ["project-a"], includeInbox: false } }],
        ["read-only", { ...exact, capabilities: ["read"] }],
        ["proposals", { ...exact, capabilities: ["read", "submit_proposals"] }],
        ["excessive", { ...exact, capabilities: ["read", "routine_write", "submit_proposals"] }],
      ];
      for (const provider of ["gemini", "muse"]) {
        for (const [variant, grant] of invalid) {
          await reset(); const id = provider + "-reject-" + variant, body = await requestGrant(id);
          const attempted = { ...body, data: { ...body.data, grant } };
          validateSchema(attempted, "CreateConnection");
          await errorResponse(await send(id, attempted), 403, "forbidden", id);
          equal(providerCalls, 0, id + " must not approve at provider");
          equal(await admin`SELECT state,mutation_id,connection_id,payload_sha256 FROM next_private.oauth_consents WHERE authorization_id=${id}`,
            [{ state: "pending", mutation_id: null, connection_id: null, payload_sha256: null }], id + " stays unstaged");
          equal(await totals(id), { connections: 0, entities: 0, receipts: 0, events: 0 }, id + " leaves no grant artifacts");
        }
        for (const reversed of [false, true]) {
          await reset(); const id = provider + "-accept-" + reversed, body = await requestGrant(id);
          if (reversed) body.data.grant.capabilities.reverse();
          validateSchema(body, "CreateConnection");
          // A submitted provider cannot turn a bound Inbox-only client into ChatGPT.
          await errorResponse(await send(id, { ...body, data: { ...body.data, provider: "chatgpt" } }), 403, "forbidden", id + " forged provider");
          equal(providerCalls, 0);
          const response = await send(id, body); equal(response.status, 200, id);
          const applied = await response.json();
          equal(await savedGrant(id), body.data.grant, id + " persists exact grant");
          equal(await state(id), "consumed"); equal(providerCalls, 1);
          equal(await (await send(id, body)).json(), { receipt: applied.receipt, replayed: true, reconnectRequired: true });
          equal(providerCalls, 1, id + " replay does not approve again");
          equal(await totals(id), { connections: 1, entities: 1, receipts: 1, events: 1 });
        }
      }
      await reset();
      const chatId = "chatgpt-broad", chatBody = await requestGrant(chatId);
      chatBody.data.grant = broad; validateSchema(chatBody, "CreateConnection");
      equal((await send(chatId, chatBody)).status, 200, "ChatGPT retains broader project and proposal grants");
      equal(await savedGrant(chatId), broad); equal(providerCalls, 1);

      await reset();
      const historicalId = "muse-historical", historical = await requestGrant(historicalId);
      const approved = await send(historicalId, historical); equal(approved.status, 200);
      const applied = await approved.json();
      // Model a fully committed historical broad Muse grant without requesting a fresh broad approval.
      historical.data.grant = broad; validateSchema(historical, "CreateConnection");
      const hash = await payloadHash(historical);
      await admin.begin(async (transaction) => {
        const sql = transaction as TransactionQuery;
        await sql`UPDATE next_private.connections SET capabilities=${sql.array(broad.capabilities)}::text[],include_inbox=false WHERE id=${historicalId}`;
        await sql`INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id) VALUES ('workspace-a',${historicalId},'project-a')`;
        await sql`UPDATE next_private.oauth_consents SET payload_sha256=${hash},expires_at=now()-interval '1 second' WHERE authorization_id=${historicalId}`;
        await sql`UPDATE next_private.mutation_receipts SET payload_sha256=${hash} WHERE mutation_id=${historical.mutationId}`;
        await sql`UPDATE next_private.change_events SET record=jsonb_set(record,'{grant}',${sql.json(broad)}::jsonb) WHERE entity_id=${historicalId}`;
      });
      const receipt = { ...applied.receipt, payloadSha256: hash };
      await errorResponse(await send(historicalId, historical, await token({ session_id: OTHER })), 403, "forbidden", "historical receipt owner session");
      await errorResponse(await send(historicalId, { ...historical, data: { ...historical.data, grant: exact } }), 409,
        "idempotency_payload_mismatch", "historical receipt changed grant");
      equal(await (await send(historicalId, historical)).json(), { receipt, replayed: true, reconnectRequired: true }, "historical consumed broad receipt");
      equal(providerCalls, 1, "historical replay never contacts provider");
      equal(await savedGrant(historicalId), broad, "historical grant remains unchanged");
      equal(await totals(historicalId), { connections: 1, entities: 1, receipts: 1, events: 1 });
      const event = (await admin`SELECT record FROM next_private.change_events WHERE entity_id=${historicalId}`)[0].record;
      validateSchema(event, "Connection"); equal(event.grant, broad);
    });
    await t.step("Gemini OAuth, narrow Inbox tools and owner revocation leave ChatGPT working", async () => {
      await reset();
      await admin`INSERT INTO auth.sessions(id,user_id,not_after,oauth_client_id)
        VALUES (${GEMINI_SESSION}::uuid,${A}::uuid,now()+interval '1 hour',${GEMINI}::uuid)`;
      const owner = await token(), chatgpt = await token({ session_id: CONNECTOR, client_id: CLIENT, aud: RESOURCE });
      const gemini = await token({ session_id: GEMINI_SESSION, client_id: GEMINI, aud: RESOURCE });
      const geminiWithNativeAudience = await token({ session_id: GEMINI_SESSION, client_id: GEMINI });
      const other = await token({ sub: B, session_id: "10000000-0000-4000-8000-000000000002" });
      const upstream: typeof fetch = (input, init) => {
        const path = new URL(new Request(input, init).url).pathname.split("/");
        const authorizationId = path[5];
        const geminiRequest = authorizationId.startsWith("gemini");
        const clientId = geminiRequest ? GEMINI : CLIENT;
        const redirect = authorizationId === "chat-swapped" ? GEMINI_REDIRECT
          : authorizationId === "gemini-swapped" || !geminiRequest ? REDIRECT : GEMINI_REDIRECT;
        if (authorizationId === "gemini-remembered") {
          return Promise.resolve(Response.json({ redirect_url: redirect + "?code=synthetic" }));
        }
        if (path[6] === "consent") {
          providerCalls++;
          const callback = authorizationId === "gemini-swapped-after-approval" ? REDIRECT : redirect;
          const denied = JSON.parse(String(init?.body)).action === "deny";
          const responseQuery = denied ? "?error=access_denied&error_description=Declined&state=synthetic" : "?code=synthetic";
          return Promise.resolve(Response.json({ redirect_url: callback + responseQuery }));
        }
        return Promise.resolve(Response.json({ authorization_id: authorizationId, user: { id: A },
          client: { id: clientId, name: "Untrusted display label" }, redirect_uri: redirect, scope: "openid" }));
      };
      function previewRouter(status: "enabled" | "disabled" | "removed") {
        const clients = [chatgptRegistration];
        if (status !== "removed") clients.push({ ...geminiRegistration, enabled: status === "enabled" });
        const oauth = new SupabaseOAuthProvider({ ...providerConfig, clients }, upstream);
        const native = createAuthenticator({ issuer: ISSUER, audiences: ["authenticated"], keyResolver: resolver,
          allowConnection: (connection) => oauth.allowsNativeConnection(connection) }, store);
        const mcp = createAuthenticator({ issuer: ISSUER, audiences: [RESOURCE], keyResolver: resolver,
          allowConnection: (connection) => oauth.allowsMcpConnection(connection) }, store);
        return withBrowserCors(createGatewayRouter(native, undefined, { mcpAuth: mcp,
          mcp: { resourceUrl: RESOURCE, metadataUrl: METADATA, authorizationServerUrl: ISSUER, allowedOrigins: [ORIGIN] },
          oauthConsent: createOAuthConsentGateway(native, oauth) }), [ORIGIN]);
      }
      const enabled = previewRouter("enabled"), disabled = previewRouter("disabled"), removed = previewRouter("removed");
      function send(path: string, bearer: string, body?: unknown, method = body ? "POST" : "GET", route = enabled) {
        return route(new Request("https://local.invalid/v2" + path, { method,
          headers: { Authorization: "Bearer " + bearer, "Content-Type": "application/json", Origin: ORIGIN },
          ...(body === undefined ? {} : { body: JSON.stringify(body) }) }));
      }
      async function requestGrant(requestId: string) {
        const response = await send("/consent/" + requestId, owner);
        equal(response.status, 200);
        const details = await response.json();
        return { workspaceId: "workspace-a", entityId: requestId, mutationId: "grant-" + requestId, expectedRevision: 0,
          action: "create_connection", data: { provider: details.provider, clientId: details.clientId,
            authorizationRequestId: requestId, consentNonce: details.consentNonce,
            grant: { capabilities: ["read", "routine_write"], projects: { projectIds: [], includeInbox: true } } } };
      }
      equal((await send("/consent/gemini-swapped", owner)).status, 503);
      equal((await send("/consent/chat-swapped", owner)).status, 503);
      equal(await state("gemini-swapped"), undefined);
      equal(await state("chat-swapped"), undefined);
      const grant = await requestGrant("gemini-preview"), approve = "/consent/gemini-preview/approve";
      equal(grant.data.provider, "gemini");
      equal((await send(approve, owner, grant, "POST", disabled)).status, 409);
      equal((await send(approve, owner, grant, "POST", removed)).status, 409);
      equal((await send(approve, owner, { ...grant, data: { ...grant.data, provider: "chatgpt" } })).status, 403);
      const broader = { ...grant.data.grant, projects: { projectIds: ["project-a"], includeInbox: true } };
      equal((await send(approve, owner, { ...grant, data: { ...grant.data, grant: broader } })).status, 403);
      equal(providerCalls, 0);
      const cancelled = await requestGrant("gemini-cancelled");
      const cancelledResponse = await send("/consent/gemini-cancelled/deny", owner, { consentNonce: cancelled.data.consentNonce });
      equal(cancelledResponse.status, 200);
      equal(await cancelledResponse.json(), {
        denied: true, redirectUrl: GEMINI_REDIRECT + "?error=access_denied&error_description=Declined&state=synthetic",
      });
      equal(await state("gemini-cancelled"), "denied");
      const swapped = await requestGrant("gemini-swapped-after-approval");
      await errorResponse(await send("/consent/gemini-swapped-after-approval/approve", owner, swapped), 409,
        "consent_restart_required", "different configured client's callback after provider approval");
      equal(await state("gemini-swapped-after-approval"), "indeterminate");
      const rejectedGrants = await admin`SELECT count(*)::int AS count FROM next_private.connections WHERE client_id=${GEMINI}`;
      equal(rejectedGrants[0].count, 0);
      const consent = await send(approve, owner, grant);
      equal(consent.status, 200);
      const applied = await consent.json();
      equal(applied.redirectUrl, GEMINI_REDIRECT + "?code=synthetic");
      equal(await (await send(approve, owner, grant)).json(),
        { receipt: applied.receipt, replayed: true, reconnectRequired: true });
      await errorResponse(await send("/consent/gemini-remembered", owner), 409, "consent_restart_required",
        "remembered Gemini redirect must not release a fresh authorization code");
      const relink = await requestGrant("gemini-relink");
      await errorResponse(await send("/consent/gemini-relink/approve", owner, relink), 409, "connection_already_exists",
        "fresh provider consent cannot overwrite the saved Next grant");
      equal(providerCalls, 3, "denial, mismatched approval and valid approval each reach the provider once");
      const chatGrant = await requestGrant("chat-preview");
      equal((await send("/consent/chat-preview/approve", owner, chatGrant)).status, 200);
      await admin`INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id)
        VALUES ('workspace-a','gemini-preview','project-a')`;
      const rpc = (method: string, params?: unknown) => ({ jsonrpc: "2.0", id: 1, method, params });
      const invoke = (name: string, args: unknown) => rpc("tools/call", { name, arguments: args });
      function toolData(value: { result: { content: { text: string }[] } }) {
        return JSON.parse(value.result.content[0].text);
      }
      async function tool(name: string, args: unknown) {
        const response = await send("/mcp", gemini, invoke(name, args));
        equal(response.status, 200);
        return toolData(await response.json());
      }
      const source = await send("/mcp", chatgpt, invoke("attach_source", {
        sourceRefId: "gemini-source", taskId: "task-inbox", provider: "chatgpt",
        containerId: "private-thread", itemId: "private-message",
      }));
      equal(source.status, 200); equal(toolData(await source.json()).status, "source_attached");
      const discovery = rpc("tools/list");
      const previewTools = (await (await send("/mcp", gemini, discovery)).json()).result.tools;
      equal(previewTools.map((value: { name: string }) => value.name), ["list_tasks", "get_task", "create_task", "update_task"]);
      const legacyTools = (await (await send("/mcp", chatgpt, discovery)).json()).result.tools;
      equal(legacyTools.length, 11);
      equal((await send("/mcp", gemini, discovery, "POST", disabled)).status, 403);
      equal((await send("/mcp", gemini, discovery, "POST", removed)).status, 403);
      equal((await send("/mcp", chatgpt, discovery, "POST", disabled)).status, 200);
      equal((await send("/me", geminiWithNativeAudience)).status, 403);
      equal((await send("/mcp", gemini, invoke("get_task", { taskId: "task-b" }))).status, 403);
      equal((await tool("get_task", { taskId: "task-a" })).error, "forbidden");
      const inbox = { id: "task-inbox", title: "Synthetic inbox", status: "open", revision: 1 };
      equal(await tool("list_tasks", {}), { tasks: [inbox], count: 1 });
      equal(await tool("get_task", { taskId: "task-inbox" }), inbox);
      const chatTask = toolData(await (await send("/mcp", chatgpt, invoke("get_task", { taskId: "task-inbox" }))).json());
      equal(chatTask.sources[0].sourceContainerId, "private-thread");
      for (const [name, args, errorCode] of [
        ["delete_task", { taskId: "task-inbox" }, -32601],
        ["update_task", { taskId: "task-inbox", title: "Invalid", expectedRevision: 1, mutationId: "extra", status: "completed" }, -32602],
        ["list_tasks", { projectId: "project-a" }, -32602],
      ] as const) {
        equal((await (await send("/mcp", gemini, invoke(name, args))).json()).error.code, errorCode);
      }
      const create = { taskId: "gemini-inbox", mutationId: "gemini-create", title: "Capture from Gemini" };
      const created = await tool("create_task", create);
      equal(created.status, "created"); assert(created.receiptId); equal(created.confirmedRecord, undefined);
      equal(await tool("create_task", create), created);
      equal((await tool("create_task", { ...create, title: "Different" })).error, "idempotency_payload_mismatch");
      const edit = { taskId: create.taskId, mutationId: "gemini-edit", expectedRevision: 1, title: "Renamed in Gemini" };
      equal((await tool("update_task", edit)).status, "updated");
      equal((await tool("update_task", { ...edit, mutationId: "stale-edit" })).error, "conflict");
      const protection = { workspaceId: "workspace-a", entityId: create.taskId, expectedRevision: 2,
        mutationId: "protect-gemini-title", action: "set_field_protection", data: { fields: ["title"], enabled: true } };
      equal((await send("/tasks/gemini-inbox/protection", owner, protection, "PUT")).status, 200);
      const proposed = await tool("update_task", { ...edit, mutationId: "protected-edit", expectedRevision: 3, title: "Pending title" });
      equal(proposed.status, "proposed_for_review"); assert(proposed.creationReceipt.receiptId);
      equal((await tool("get_task", { taskId: create.taskId })).title, edit.title);

      const revoke = { workspaceId: "workspace-a", entityId: grant.entityId, expectedRevision: 1,
        mutationId: "gemini-revoke", action: "revoke_connection" };
      const path = "/connections/" + grant.entityId;
      equal((await send(path, gemini, revoke, "DELETE")).status, 401);
      equal((await send(path, other, { ...revoke, workspaceId: "workspace-b" }, "DELETE")).status, 404);
      equal((await send(path, owner, { ...revoke, expectedRevision: 2 }, "DELETE")).status, 409);
      const preflight = await send(path, owner, undefined, "OPTIONS");
      assert(preflight.headers.get("Access-Control-Allow-Methods")?.includes("DELETE"));
      const revoked = await send(path, owner, revoke, "DELETE");
      equal(revoked.status, 200); const receipt = await revoked.json();
      equal(receipt.action, "revoke_connection"); equal(receipt.afterRevision, 2);
      equal(await (await send(path, owner, revoke, "DELETE")).json(), receipt);
      equal((await send(path, owner, { ...revoke, expectedRevision: 2 }, "DELETE")).status, 409);
      equal((await send("/mcp", gemini, invoke("create_task", create))).status, 403);
      equal((await send("/mcp", gemini, rpc("initialize"))).status, 403);
      equal((await send("/mcp", chatgpt, discovery)).status, 200);
      equal((await send("/me", owner)).status, 200);
      const events = await admin`SELECT record FROM next_private.change_events WHERE entity_id='gemini-preview' ORDER BY revision`;
      equal(events.map((row) => row.record.status), ["active", "revoked"]);
      const reconnected = await send("/consent/gemini-relink/approve", owner, relink);
      equal(reconnected.status, 200);
      equal((await reconnected.json()).redirectUrl, GEMINI_REDIRECT + "?code=synthetic");
      const counts = await admin`SELECT
        (SELECT count(*)::int FROM next_private.tasks WHERE id='gemini-inbox') AS tasks,
        (SELECT count(*)::int FROM next_private.mutation_receipts WHERE mutation_id='gemini-create') AS receipts`;
      equal(counts[0], { tasks: 1, receipts: 1 });
    });
    await t.step("Consumer Muse lists, gets, creates and renames Inbox tasks with clearly labelled writes", async () => {
      await reset();
      await admin`INSERT INTO auth.sessions(id,user_id,not_after,oauth_client_id)
        VALUES (${MUSE_SESSION}::uuid,${A}::uuid,now()+interval '1 hour',${MUSE}::uuid)`;
      const owner = await token(), chatgpt = await token({ session_id: CONNECTOR, client_id: CLIENT, aud: RESOURCE });
      const muse = await token({ session_id: MUSE_SESSION, client_id: MUSE, aud: RESOURCE });
      const museWithNativeAudience = await token({ session_id: MUSE_SESSION, client_id: MUSE });
      const upstream: typeof fetch = (input, init) => {
        const path = new URL(new Request(input, init).url).pathname.split("/");
        const authorizationId = path[5];
        const museRequest = authorizationId.startsWith("muse");
        const clientId = museRequest ? MUSE : CLIENT;
        const redirect = authorizationId === "muse-swapped" ? GEMINI_REDIRECT : museRequest ? MUSE_REDIRECT : REDIRECT;
        if (path[6] === "consent") {
          const callback = authorizationId === "muse-swapped" ? GEMINI_REDIRECT : redirect;
          const denied = JSON.parse(String(init?.body)).action === "deny";
          const responseQuery = denied ? "?error=access_denied&error_description=Declined&state=synthetic" : "?code=synthetic";
          return Promise.resolve(Response.json({ redirect_url: callback + responseQuery }));
        }
        return Promise.resolve(Response.json({ authorization_id: authorizationId, user: { id: A },
          client: { id: clientId, name: museRequest ? "Meta Muse" : "ChatGPT" }, redirect_uri: redirect, scope: "openid" }));
      };
      const clients = [chatgptRegistration, geminiRegistration, museRegistration];
      const oauth = new SupabaseOAuthProvider({ ...providerConfig, clients }, upstream);
      const native = createAuthenticator({ issuer: ISSUER, audiences: ["authenticated"], keyResolver: resolver,
        allowConnection: (connection) => oauth.allowsNativeConnection(connection) }, store);
      const mcp = createAuthenticator({ issuer: ISSUER, audiences: [RESOURCE], keyResolver: resolver,
        allowConnection: (connection) => oauth.allowsMcpConnection(connection) }, store);
      const router = withBrowserCors(createGatewayRouter(native, undefined, { mcpAuth: mcp,
        mcp: { resourceUrl: RESOURCE, metadataUrl: METADATA, authorizationServerUrl: ISSUER, allowedOrigins: [ORIGIN] },
        oauthConsent: createOAuthConsentGateway(native, oauth) }), [ORIGIN]);

      function send(path: string, bearer: string, body?: unknown, method = body ? "POST" : "GET") {
        return router(new Request("https://local.invalid/v2" + path, { method,
          headers: { Authorization: "Bearer " + bearer, "Content-Type": "application/json", Origin: ORIGIN },
          ...(body === undefined ? {} : { body: JSON.stringify(body) }) }));
      }
      async function requestGrant(requestId: string) {
        const response = await send("/consent/" + requestId, owner);
        equal(response.status, 200);
        const details = await response.json();
        return { workspaceId: "workspace-a", entityId: requestId, mutationId: "grant-" + requestId, expectedRevision: 0,
          action: "create_connection", data: { provider: details.provider, clientId: details.clientId,
            authorizationRequestId: requestId, consentNonce: details.consentNonce,
            grant: { capabilities: ["read", "routine_write"], projects: { projectIds: [], includeInbox: true } } } };
      }

      // Swapped callback is rejected
      equal((await send("/consent/muse-swapped", owner)).status, 503);
      equal(await state("muse-swapped"), undefined);

      // Approve valid Muse grant
      const grant = await requestGrant("muse-preview");
      equal(grant.data.provider, "muse");
      equal(grant.data.clientId, MUSE);
      const approve = "/consent/muse-preview/approve";
      const consent = await send(approve, owner, grant);
      equal(consent.status, 200);
      const applied = await consent.json();
      equal(applied.redirectUrl, MUSE_REDIRECT + "?code=synthetic");
      equal(await (await send(approve, owner, grant)).json(),
        { receipt: applied.receipt, replayed: true, reconnectRequired: true });

      const chatGrant = await requestGrant("chat-preview-for-muse-isolation");
      equal((await send("/consent/chat-preview-for-muse-isolation/approve", owner, chatGrant)).status, 200);

      const rpc = (method: string, params?: unknown) => ({ jsonrpc: "2.0", id: 1, method, params });
      const invoke = (name: string, args: unknown) => rpc("tools/call", { name, arguments: args });
      function toolData(value: { result: { content: { text: string }[] } }) {
        return JSON.parse(value.result.content[0].text);
      }
      async function tool(name: string, args: unknown) {
        const response = await send("/mcp", muse, invoke(name, args));
        equal(response.status, 200);
        return toolData(await response.json());
      }

      // Tool discovery returns the 4 Inbox tools
      const discovery = rpc("tools/list");
      const toolsResponse = await (await send("/mcp", muse, discovery)).json();
      const tools = toolsResponse.result.tools;
      equal(tools.map((t: { name: string }) => t.name), ["list_tasks", "get_task", "create_task", "update_task"]);

      // Native audience cannot access /me or /mcp
      equal((await send("/me", museWithNativeAudience)).status, 403);

      // Milestone 1: 1. List Inbox tasks (initially has task-inbox from seed)
      const listBefore = await tool("list_tasks", {});
      assert(Array.isArray(listBefore.tasks));
      equal(listBefore.tasks.length, 1);
      equal(listBefore.tasks[0].id, "task-inbox");

      // Milestone 1: 2. Create task with clearly labelled title
      const createPayload = {
        taskId: "muse-task-roadmap",
        mutationId: "mut-muse-create-roadmap",
        title: "[MUSE TEST] Draft project roadmap",
      };
      const created = await tool("create_task", createPayload);
      equal(created.status, "created");
      equal(created.taskId, "muse-task-roadmap");
      equal(created.revision, 1);
      assert(created.receiptId);

      // Idempotency check: identical retry returns identical receipt
      const createdRetry = await tool("create_task", createPayload);
      equal(createdRetry, created);

      // Payload mismatch rejected
      equal((await tool("create_task", { ...createPayload, title: "[MUSE TEST] Altered title" })).error,
        "idempotency_payload_mismatch");

      // Milestone 1: 3. Get task
      const fetched = await tool("get_task", { taskId: "muse-task-roadmap" });
      equal(fetched, {
        id: "muse-task-roadmap",
        title: "[MUSE TEST] Draft project roadmap",
        status: "open",
        revision: 1,
      });

      // Milestone 1: 4. Rename task (update_task)
      const renamePayload = {
        taskId: "muse-task-roadmap",
        mutationId: "mut-muse-rename-roadmap",
        expectedRevision: 1,
        title: "[MUSE TEST] Finalize project roadmap",
      };
      const renamed = await tool("update_task", renamePayload);
      equal(renamed.status, "updated");
      equal(renamed.taskId, "muse-task-roadmap");
      equal(renamed.revision, 2);

      // Stale revision rejected
      equal((await tool("update_task", { ...renamePayload, mutationId: "mut-muse-stale" })).error, "conflict");

      // Verify renamed title via get_task
      const fetchedRenamed = await tool("get_task", { taskId: "muse-task-roadmap" });
      equal(fetchedRenamed.title, "[MUSE TEST] Finalize project roadmap");
      equal(fetchedRenamed.revision, 2);

      // Verify list_tasks contains the created and renamed task
      const listAfter = await tool("list_tasks", {});
      equal(listAfter.count, 2);
      const found = listAfter.tasks.find((t: { id: string }) => t.id === "muse-task-roadmap");
      assert(found);
      equal(found.title, "[MUSE TEST] Finalize project roadmap");
      equal(found.revision, 2);

      // Disallowed operations: delete_task returns -32601 (unavailable)
      const deleteAttempt = await (await send("/mcp", muse, invoke("delete_task", { taskId: "muse-task-roadmap" }))).json();
      equal(deleteAttempt.error.code, -32601);

      // Outside inbox access rejected
      equal((await send("/mcp", muse, invoke("get_task", { taskId: "task-a" }))).status, 403);

      // Revoke connection by owner
      const revoke = {
        workspaceId: "workspace-a", entityId: grant.entityId, expectedRevision: 1,
        mutationId: "muse-revoke", action: "revoke_connection",
      };
      const revoked = await send("/connections/" + grant.entityId, owner, revoke, "DELETE");
      equal(revoked.status, 200);

      // Post-revocation access denied
      equal((await send("/mcp", muse, invoke("get_task", { taskId: "muse-task-roadmap" }))).status, 403);
      equal((await send("/mcp", chatgpt, discovery)).status, 200);
    });
  } finally { await pool.end(); await admin.end(); }
});

Deno.test("Supabase provider HTTP uses documented routes, exact metadata and safe redirects", async () => {
  const requests: Request[] = [];
  let answer: unknown = { authorization_id: "request", client: { id: CLIENT, name: "ChatGPT" }, user: { id: A }, redirect_uri: REDIRECT, scope: "openid offline_access" };
  const fetcher: typeof fetch = (input, init) => { requests.push(new Request(input, init)); return Promise.resolve(Response.json(answer)); };
  const provider = new SupabaseOAuthProvider({ ...providerConfig, clients: [chatgptRegistration] }, fetcher);
  const details = await provider.details("request", "Bearer synthetic"); assert("clientId" in details); equal(details.clientId, CLIENT);
  equal(requests[0].url, ISSUER + "/oauth/authorizations/request"); equal(requests[0].headers.get("Origin"), ORIGIN);
  answer = { redirect_url: REDIRECT + "?code=synthetic" };
  await provider.consent("request", "approve", "Bearer synthetic", REDIRECT);
  equal(requests[1].url, ISSUER + "/oauth/authorizations/request/consent"); equal(await requests[1].json(), { action: "approve" });
  answer = { redirect_url: "https://evil.invalid/callback?code=synthetic" };
  let rejected = false; try { await provider.details("request", "Bearer synthetic"); } catch { rejected = true; } assert(rejected);
});

Deno.test("explicit OAuth registry replaces legacy lists without creating ambiguous bindings", () => {
  const legacy: Record<string, string> = {
    NEXT_OAUTH_ALLOWED_CLIENT_IDS: JSON.stringify([CLIENT]),
    NEXT_OAUTH_ALLOWED_REDIRECT_URIS: JSON.stringify([REDIRECT]),
    NEXT_GEMINI_OAUTH_CLIENT: JSON.stringify({ clientId: GEMINI, redirectUris: [GEMINI_REDIRECT] }),
  };
  const configured = (variables: Record<string, string>) =>
    new SupabaseOAuthProvider({ ...providerConfig, clients: loadOAuthClients((key) => variables[key]) });
  const compatible = configured(legacy);
  assert(compatible.permitsBinding(CLIENT, REDIRECT, "chatgpt"));
  assert(compatible.permitsBinding(GEMINI, GEMINI_REDIRECT, "gemini"));
  assert(!compatible.permitsBinding(GEMINI, REDIRECT, "gemini"));
  const explicit = configured({ ...legacy, NEXT_OAUTH_CLIENTS: JSON.stringify([geminiRegistration]) });
  assert(!explicit.permitsBinding(CLIENT, REDIRECT, "chatgpt"));
  assert(explicit.permitsBinding(GEMINI, GEMINI_REDIRECT, "gemini"));
  const museExplicit = configured({ ...legacy, NEXT_OAUTH_CLIENTS: JSON.stringify([museRegistration]) });
  assert(!museExplicit.permitsBinding(CLIENT, REDIRECT, "chatgpt"));
  assert(museExplicit.permitsBinding(MUSE, MUSE_REDIRECT, "muse"));
  assert(!museExplicit.permitsBinding(MUSE, REDIRECT, "muse"));
  for (const config of [
    { ...legacy, NEXT_OAUTH_ALLOWED_CLIENT_IDS: JSON.stringify([CLIENT, GEMINI]) },
    { ...legacy, NEXT_OAUTH_CLIENTS: "[" },
    { ...legacy, NEXT_OAUTH_CLIENTS: "[]" },
    { ...legacy, NEXT_OAUTH_CLIENTS: JSON.stringify([chatgptRegistration, { ...geminiRegistration, clientId: CLIENT }]) },
    { ...legacy, NEXT_OAUTH_CLIENTS: JSON.stringify([{ ...chatgptRegistration, provider: "unknown" }]) },
    { ...legacy, NEXT_OAUTH_CLIENTS: JSON.stringify([{ ...chatgptRegistration, redirectUris: ["https://*.example.invalid/callback"] }]) },
  ]) {
    let rejected = false;
    try { configured(config as Record<string, string>); } catch { rejected = true; }
    assert(rejected, "Invalid registry must fail even when legacy settings are present");
  }
});

Deno.test("two ChatGPT clients must use their own exact callbacks and remembered navigation must be unambiguous", async () => {
  const second = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
  const firstCallback = REDIRECT + "?channel=one", secondCallback = REDIRECT + "?channel=two";
  let answer: unknown;
  const fetcher: typeof fetch = () => Promise.resolve(Response.json(answer));
  const registrations = [
    { ...chatgptRegistration, redirectUris: [firstCallback] },
    { ...chatgptRegistration, clientId: second, displayName: "Next Sandbox", redirectUris: [secondCallback] },
  ];
  const provider = new SupabaseOAuthProvider({ ...providerConfig, clients: registrations }, fetcher);
  const upstream = (clientId: string, callback: string) => ({ authorization_id: "request",
    client: { id: clientId, name: "Ignore this upstream label" }, user: { id: A },
    redirect_uri: callback, provider: "gemini", scope: "openid" });
  answer = upstream(second, secondCallback);
  const verified = await provider.details("request", "Bearer synthetic");
  assert("clientId" in verified);
  equal(verified.clientId, second);
  equal(verified.provider, "chatgpt");
  equal(verified.clientName, "Next Sandbox");
  for (const callback of [firstCallback, secondCallback + "&extra=value"]) {
    answer = upstream(second, callback);
    let rejected = false;
    try { await provider.details("request", "Bearer synthetic"); } catch { rejected = true; }
    assert(rejected, "Fresh authorization must match the client's exact registration");
  }
  answer = { redirect_url: secondCallback + "&code=synthetic" };
  equal(await provider.details("request", "Bearer synthetic"), { redirectUrl: secondCallback + "&code=synthetic" });
  const shared = new SupabaseOAuthProvider({ ...providerConfig, clients: [
    ...registrations, { ...geminiRegistration, redirectUris: [secondCallback] },
  ] }, fetcher);
  equal(await shared.details("request", "Bearer synthetic"), { restartRequired: true });
  for (const [registered, actual] of [
    [REDIRECT, secondCallback + "&code=synthetic"],
    [secondCallback, secondCallback + "&channel=other&code=synthetic"],
    [secondCallback, secondCallback + "&code=first&code=second"],
  ]) {
    answer = { redirect_url: actual };
    let rejected = false;
    try { await provider.consent("request", "approve", "Bearer synthetic", registered); } catch { rejected = true; }
    assert(rejected, "Appended callback parameters cannot alter the registered destination or duplicate OAuth fields");
  }
});
