import { authorizationId, exchangeCallback, handleConsentError, readStored, signInWithPassword, startSignIn, validateConfig, FLOW, OPERATION, SESSION } from "../../../docs/connect/client.js";
import { finishGeminiRevocation, pendingGeminiSignIns } from "../../../docs/connect/gemini-access.js";
import { finishAssistantRevocation, pendingAssistantSignIns } from "../../../docs/connect/assistant-access.js";
function assert(value: unknown): asserts value { if (!value) throw new Error("Assertion failed"); }
const config = { supabaseUrl: "https://synthetic.supabase.co", gatewayUrl: "https://synthetic.supabase.co/functions/v1/v2",
  appBaseUrl: "https://pages.example.invalid/projNext/", publishableKey: "sb_publishable_synthetic" };
function storage() { const map = new Map<string, string>(); return { getItem: (key: string) => map.get(key) ?? null,
  setItem: (key: string, value: string) => { map.set(key, value); }, removeItem: (key: string) => { map.delete(key); } }; }
Deno.test("browser config rejects foreign gateway, unsafe base and ambiguous authorization IDs", () => {
  validateConfig(config, "https://pages.example.invalid");
  for (const candidate of [{ ...config, gatewayUrl: "https://evil.invalid/functions/v1/v2" },
    { ...config, appBaseUrl: "https://evil.invalid/projNext/" }, { ...config, publishableKey: "private-key" }]) {
    let failed = false; try { validateConfig(candidate, "https://pages.example.invalid"); } catch { failed = true; } assert(failed);
  }
  assert(authorizationId("?authorization_id=one") === "one");
  for (const query of ["", "?authorization_id=a&authorization_id=b", "?authorization_id=../escape"]) {
    let failed = false; try { authorizationId(query); } catch { failed = true; } assert(failed);
  }
});
Deno.test("browser PKCE callback uses one verifier and retains no refresh token", async () => {
  const tab = storage(), url = new URL(await startSignIn(config, "request", tab));
  assert(url.pathname === "/auth/v1/authorize"); assert(url.searchParams.get("provider") === "apple");
  assert(url.searchParams.get("code_challenge_method") === "s256"); assert(url.searchParams.get("code_challenge")?.length === 43);
  let calls = 0;
  const fetcher: typeof fetch = (_input, init) => {
    calls++; const body = JSON.parse(String(init?.body)); assert(body.code_verifier.length === 43); assert(body.auth_code === "synthetic-code");
    return Promise.resolve(Response.json({ access_token: "synthetic-access", refresh_token: "must-not-persist", expires_in: 3600 }));
  };
  assert(await exchangeCallback(config, "synthetic-code", tab, fetcher) === "request");
  assert(tab.getItem(FLOW) === null); assert(!tab.getItem(SESSION)?.includes("must-not-persist"));
  let failed = false; try { await exchangeCallback(config, "synthetic-code", tab, fetcher); } catch { failed = true; }
  assert(failed && calls === 1); assert(readStored(tab, SESSION, Date.now() + 600001) === null);
});

Deno.test("Gemini access management uses the Apple sign-in callback without an assistant authorization", async () => {
  const tab = storage();
  await startSignIn(config, null, tab);
  const result = await exchangeCallback(config, "synthetic-code", tab, () =>
    Promise.resolve(Response.json({ access_token: "synthetic-access", expires_in: 600 })));
  assert(result === null);
  assert(tab.getItem(FLOW) === null);
  assert(readStored(tab, SESSION)?.accessToken === "synthetic-access");
});

const geminiClient = "10000000-0000-4000-8000-000000000001";
const chatgptClient = "20000000-0000-4000-8000-000000000002";
const museClient = "30000000-0000-4000-8000-000000000003";
const revokedGemini = { provider: "gemini", status: "revoked", clientId: geminiClient };
const revokedChatGPT = { provider: "chatgpt", status: "revoked", clientId: chatgptClient };
const revokedMuse = { provider: "muse", status: "revoked", clientId: museClient };
const remembered = [{ client: { id: geminiClient } }, { client: { id: chatgptClient } }, { client: { id: museClient } }];

Deno.test("only a remembered revoked Gemini grant offers sign-in cleanup", async () => {
  let calls = 0;
  const fetcher: typeof fetch = (input, init) => {
    calls++;
    assert(String(input) === config.supabaseUrl + "/auth/v1/user/oauth/grants");
    assert(init?.method === "GET");
    return Promise.resolve(Response.json(remembered));
  };
  const pending = await pendingGeminiSignIns(config, "apple-owner", [revokedGemini, revokedChatGPT, revokedMuse, revokedGemini], fetcher);
  assert(pending.length === 1 && pending[0] === geminiClient);
  const activeAgain = [{ ...revokedGemini, status: "active" }, revokedGemini, revokedChatGPT];
  assert(!(await pendingGeminiSignIns(config, "apple-owner", activeAgain, fetcher)).length);
  assert(!(await pendingGeminiSignIns(config, "apple-owner", Array(500).fill(revokedGemini), fetcher)).length);
  assert(calls === 1);
  await pendingGeminiSignIns(config, "apple-owner", [revokedGemini], () =>
    Promise.resolve(Response.json([{}]))).then(() => assert(false), (error) =>
    assert(error.message === "Unexpected OAuth grant response."));
});

Deno.test("Gemini sign-in cleanup uses only the owner and exact client, accepts empty 204, and can retry", async () => {
  let deletes = 0;
  let grant = true;
  let fail = true;
  const fetcher: typeof fetch = (input, init) => {
    const url = new URL(String(input));
    assert(init?.credentials === "omit" && init?.redirect === "error");
    assert(new Headers(init?.headers).get("Authorization") === "Bearer apple-owner");
    if (url.pathname === "/functions/v1/v2/connections") {
      assert(url.searchParams.get("workspaceId") === "owner-workspace");
      return Promise.resolve(Response.json({ items: [revokedChatGPT, revokedGemini, revokedMuse] }));
    }
    assert(url.pathname === "/auth/v1/user/oauth/grants");
    assert(new Headers(init?.headers).get("apikey") === config.publishableKey);
    if (init?.method === "GET") return Promise.resolve(Response.json(grant ? remembered : [remembered[1]]));
    assert(init?.method === "DELETE" && url.searchParams.get("client_id") === geminiClient);
    deletes++;
    if (fail) return Promise.resolve(new Response(null, { status: 503 }));
    grant = false;
    return Promise.resolve(new Response(null, { status: 204 }));
  };
  const finish = () => finishGeminiRevocation(config, "apple-owner", "owner-workspace", geminiClient, fetcher);
  await finish().then(() => assert(false), (error) => assert(error.status === 503));
  fail = false;
  await finish();
  await finish();
  assert(deletes === 2);
});

Deno.test("cleanup rechecks Next and refuses a reconnected or non-Gemini client", async () => {
  let reads = 0;
  const fetcher: typeof fetch = (input, init) => {
    assert(new URL(String(input)).pathname === "/functions/v1/v2/connections" && init?.method === "GET");
    reads++;
    return Promise.resolve(Response.json({ items: [revokedGemini, { ...revokedGemini, status: "active" }, revokedChatGPT] }));
  };
  for (const client of [geminiClient, chatgptClient, museClient]) {
    await finishGeminiRevocation(config, "apple-owner", "owner-workspace", client, fetcher)
      .then(() => assert(false), (error) => assert(error.code === "gemini_connection_changed"));
  }
  assert(reads === 3);
});

Deno.test("only a remembered revoked Muse grant offers sign-in cleanup", async () => {
  let calls = 0;
  const fetcher: typeof fetch = (input, init) => {
    calls++;
    assert(String(input) === config.supabaseUrl + "/auth/v1/user/oauth/grants");
    assert(init?.method === "GET");
    return Promise.resolve(Response.json(remembered));
  };
  const pending = await pendingAssistantSignIns(config, "apple-owner", [revokedGemini, revokedChatGPT, revokedMuse, revokedMuse], "muse", fetcher);
  assert(pending.length === 1 && pending[0] === museClient);
  const activeAgain = [{ ...revokedMuse, status: "active" }, revokedMuse, revokedChatGPT];
  assert(!(await pendingAssistantSignIns(config, "apple-owner", activeAgain, "muse", fetcher)).length);
  assert(!(await pendingAssistantSignIns(config, "apple-owner", Array(500).fill(revokedMuse), "muse", fetcher)).length);
  assert(calls === 1);
});

Deno.test("Muse sign-in cleanup uses only the owner and exact client, accepts empty 204, and can retry", async () => {
  let deletes = 0;
  let grant = true;
  let fail = true;
  const fetcher: typeof fetch = (input, init) => {
    const url = new URL(String(input));
    assert(init?.credentials === "omit" && init?.redirect === "error");
    assert(new Headers(init?.headers).get("Authorization") === "Bearer apple-owner");
    if (url.pathname === "/functions/v1/v2/connections") {
      assert(url.searchParams.get("workspaceId") === "owner-workspace");
      return Promise.resolve(Response.json({ items: [revokedChatGPT, revokedGemini, revokedMuse] }));
    }
    assert(url.pathname === "/auth/v1/user/oauth/grants");
    assert(new Headers(init?.headers).get("apikey") === config.publishableKey);
    if (init?.method === "GET") return Promise.resolve(Response.json(grant ? remembered : [remembered[0], remembered[1]]));
    assert(init?.method === "DELETE" && url.searchParams.get("client_id") === museClient);
    deletes++;
    if (fail) return Promise.resolve(new Response(null, { status: 503 }));
    grant = false;
    return Promise.resolve(new Response(null, { status: 204 }));
  };
  const finish = () => finishAssistantRevocation(config, "apple-owner", "owner-workspace", museClient, "muse", fetcher);
  await finish().then(() => assert(false), (error) => assert(error.status === 503));
  fail = false;
  await finish();
  await finish();
  assert(deletes === 2);
});

Deno.test("Muse cleanup rechecks Next and refuses a reconnected or non-Muse client", async () => {
  let reads = 0;
  const fetcher: typeof fetch = (input, init) => {
    assert(new URL(String(input)).pathname === "/functions/v1/v2/connections" && init?.method === "GET");
    reads++;
    return Promise.resolve(Response.json({ items: [revokedMuse, { ...revokedMuse, status: "active" }, revokedGemini, revokedChatGPT] }));
  };
  for (const client of [museClient, geminiClient, chatgptClient]) {
    await finishAssistantRevocation(config, "apple-owner", "owner-workspace", client, "muse", fetcher)
      .then(() => assert(false), (error) => assert(error.code === "muse_connection_changed"));
  }
  assert(reads === 3);
});

Deno.test("409 consent_restart_required preserves valid Apple session, clears stale approval state, and drops expired sessions", () => {
  const now = 1_700_000_000_000;
  const tab = storage();
  tab.setItem(SESSION, JSON.stringify({ accessToken: "apple-owner", expiresAt: now + 60000 }));
  tab.setItem(FLOW, JSON.stringify({ id: "req-1", verifier: "v", expiresAt: now + 60000 }));
  tab.setItem(OPERATION, JSON.stringify({ id: "req-old", expiresAt: now + 60000 }));

  const restartError = Object.assign(new Error("Start a new authorization request from your assistant."), {
    status: 409,
    code: "consent_restart_required",
  });
  const restartOutcome = handleConsentError(restartError, tab, now);
  assert(restartOutcome.preserveSession === true);
  assert(restartOutcome.showManageLink === true);
  assert(restartOutcome.message === restartError.message);
  assert(tab.getItem(SESSION) !== null);
  assert(tab.getItem(FLOW) === null);
  assert(tab.getItem(OPERATION) === null);

  // Expired session must not be retained even on 409 consent_restart_required.
  tab.setItem(FLOW, JSON.stringify({ id: "req-2", verifier: "v", expiresAt: now + 60000 }));
  tab.setItem(OPERATION, JSON.stringify({ id: "req-2", expiresAt: now + 60000 }));
  const expiredOutcome = handleConsentError(restartError, tab, now + 60000);
  assert(expiredOutcome.preserveSession === false);
  assert(expiredOutcome.showManageLink === true);
  assert(tab.getItem(SESSION) === null);
  assert(tab.getItem(FLOW) === null);
  assert(tab.getItem(OPERATION) === null);

  tab.setItem(SESSION, JSON.stringify({ accessToken: "apple-owner", expiresAt: now + 60000 }));
  tab.setItem(FLOW, JSON.stringify({ id: "req-3", verifier: "v", expiresAt: now + 60000 }));
  tab.setItem(OPERATION, JSON.stringify({ id: "req-3", expiresAt: now + 60000 }));
  const authError = Object.assign(new Error("The request could not be completed."), {
    status: 401,
    code: "unauthenticated",
  });
  const authOutcome = handleConsentError(authError, tab, now);
  assert(authOutcome.preserveSession === false);
  assert(authOutcome.showManageLink === false);
  assert(tab.getItem(SESSION) === null);
  assert(tab.getItem(FLOW) === null);
  assert(tab.getItem(OPERATION) === null);
});

Deno.test("reviewer password sign-in posts to password grant, retains no refresh token, and caps session TTL at 10m", async () => {
  const tab = storage();
  tab.setItem(FLOW, JSON.stringify({ id: "stale-flow", verifier: "v", expiresAt: Date.now() + 60000 }));
  tab.setItem(OPERATION, JSON.stringify({ id: "stale-op", expiresAt: Date.now() + 60000 }));

  let capturedUrl = "";
  let capturedBody = "";
  const okFetcher: typeof fetch = (input, init) => {
    capturedUrl = String(input);
    capturedBody = String(init?.body ?? "");
    assert(init?.method === "POST" && init?.credentials === "omit" && init?.redirect === "error");
    assert(new Headers(init?.headers).get("apikey") === config.publishableKey);
    return Promise.resolve(Response.json({
      access_token: "reviewer-jwt-access",
      refresh_token: "must-not-be-stored",
      expires_in: 3600,
    }));
  };

  assert(await signInWithPassword(config, " reviewer@example.invalid ", "synthetic-secret", tab, okFetcher) === true);
  assert(capturedUrl === config.supabaseUrl + "/auth/v1/token?grant_type=password");
  assert(JSON.parse(capturedBody).email === "reviewer@example.invalid");
  assert(tab.getItem(FLOW) === null && tab.getItem(OPERATION) === null);
  const storedRaw = tab.getItem(SESSION);
  assert(storedRaw !== null && !storedRaw.includes("must-not-be-stored") && !storedRaw.includes("synthetic-secret"));
  const parsed = JSON.parse(storedRaw);
  assert(parsed.accessToken === "reviewer-jwt-access");
  assert(parsed.expiresAt - Date.now() <= 600_000);

  let badInputErr = "";
  try { await signInWithPassword(config, "not-an-email", "pw", tab, okFetcher); } catch (e) { badInputErr = (e as Error).message; }
  assert(badInputErr === "Enter a valid email and password.");

  let badAuthErr = "";
  const failFetcher: typeof fetch = () => Promise.resolve(Response.json({ error: "invalid_grant" }, { status: 400 }));
  try { await signInWithPassword(config, "reviewer@example.invalid", "wrong-secret", tab, failFetcher); } catch (e) { badAuthErr = (e as Error).message; }
  assert(badAuthErr === "Email sign-in failed. Verify reviewer credentials and retry." && !badAuthErr.includes("wrong-secret"));
});
