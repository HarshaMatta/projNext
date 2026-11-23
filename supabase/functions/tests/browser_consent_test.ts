import { authorizationId, exchangeCallback, readStored, startSignIn, validateConfig, FLOW, SESSION } from "../../../docs/connect/client.js";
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
