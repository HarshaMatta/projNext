// Static browser client: publishable config only; access token kept briefly in tab session storage.
export const FLOW = "next.oauth.flow", SESSION = "next.oauth.owner", OPERATION = "next.oauth.operation";
export function validateConfig(config, locationOrigin) {
  for (const name of ["supabaseUrl", "gatewayUrl", "appBaseUrl"]) {
    const url = new URL(config[name]);
    if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash) throw new Error("Invalid public configuration");
  }
  const supabase = new URL(config.supabaseUrl), gateway = new URL(config.gatewayUrl), base = new URL(config.appBaseUrl);
  if (supabase.pathname !== "/" || gateway.origin !== supabase.origin || gateway.pathname !== "/functions/v1/v2" ||
    base.origin !== locationOrigin || !base.pathname.endsWith("/") ||
    typeof config.publishableKey !== "string" || !config.publishableKey.startsWith("sb_publishable_")) {
    throw new Error("Invalid public configuration");
  }
  return config;
}
export async function loadConfig() {
  const response = await fetch(new URL("config.json", import.meta.url), { credentials: "omit", cache: "no-store" });
  if (!response.ok) throw new Error("Connection setup is not published yet.");
  return validateConfig(await response.json(), location.origin);
}
export function authorizationId(search) {
  const params = new URLSearchParams(search), ids = params.getAll("authorization_id");
  if (ids.length !== 1 || !/^[A-Za-z0-9._:-]{1,200}$/.test(ids[0])) throw new Error("Open a new connection request from your assistant.");
  return ids[0];
}
export function readStored(storage, key, now = Date.now()) {
  let item;
  try { item = JSON.parse(storage.getItem(key)); } catch { /* invalid tab storage */ }
  if (!item || !Number.isFinite(item.expiresAt) || item.expiresAt <= now) { storage.removeItem(key); return null; }
  return item;
}
export function clearApprovalState(storage) { storage.removeItem(FLOW); storage.removeItem(OPERATION); }
export function clearSession(storage) { storage.removeItem(SESSION); clearApprovalState(storage); }
export function handleConsentError(error, storage, now = Date.now()) {
  if (error?.code === "consent_restart_required") {
    clearApprovalState(storage);
    const preserveSession = Boolean(readStored(storage, SESSION, now));
    return {
      preserveSession,
      showManageLink: true,
      message: error.message || "Start a new authorization request from your assistant. If it remembers an earlier authorization, unlink Next there first.",
    };
  }
  clearSession(storage);
  return {
    preserveSession: false,
    showManageLink: false,
    message: error?.message || "The request could not be completed.",
  };
}
export async function startSignIn(config, id, storage) {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const verifier = btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
  const challenge = btoa(String.fromCharCode(...digest)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  storage.setItem(FLOW, JSON.stringify({ id, verifier, expiresAt: Date.now() + 600000 }));
  const url = new URL(config.supabaseUrl + "/auth/v1/authorize");
  url.search = new URLSearchParams({ provider: "apple", redirect_to: config.appBaseUrl + "auth/callback.html",
    code_challenge: challenge, code_challenge_method: "s256" }).toString();
  // Supabase Auth maintains/validates the provider OAuth state; our continuation is bound by PKCE.
  return url.href;
}
export async function exchangeCallback(config, code, storage, fetcher = fetch) {
  const flow = readStored(storage, FLOW);
  storage.removeItem(FLOW); // One attempt; stale/cross-tab callbacks cannot reuse the verifier.
  if (!flow || typeof code !== "string" || !code) throw new Error("Sign-in expired. Start a new connection.");
  const response = await fetcher(config.supabaseUrl + "/auth/v1/token?grant_type=pkce", {
    method: "POST", credentials: "omit", redirect: "error",
    headers: { apikey: config.publishableKey, "Content-Type": "application/json" },
    body: JSON.stringify({ auth_code: code, code_verifier: flow.verifier }),
  });
  if (!response.ok) throw new Error("Sign-in could not be completed. Start a new connection.");
  const session = await response.json();
  if (typeof session.access_token !== "string" || !Number.isFinite(session.expires_in)) throw new Error("Invalid sign-in response");
  storage.setItem(SESSION, JSON.stringify({ accessToken: session.access_token,
    expiresAt: Date.now() + Math.min(session.expires_in * 1000, 600000) }));
  // Refresh tokens are deliberately not persisted by this short consent flow.
  return flow.id;
}
export async function signInWithPassword(config, email, password, storage, fetcher = fetch) {
  const normalized = typeof email === "string" ? email.trim() : "";
  if (!normalized || normalized.length > 320 || /[\s\u0000-\u001f\u007f]/.test(normalized) ||
    !normalized.includes("@") || typeof password !== "string" || !password || password.length > 1024) {
    throw new Error("Enter a valid email and password.");
  }
  const response = await fetcher(config.supabaseUrl + "/auth/v1/token?grant_type=password", {
    method: "POST", credentials: "omit", redirect: "error",
    headers: { apikey: config.publishableKey, "Content-Type": "application/json" },
    body: JSON.stringify({ email: normalized, password }),
  });
  if (!response.ok) throw new Error("Email sign-in failed. Verify reviewer credentials and retry.");
  const session = await response.json();
  if (typeof session.access_token !== "string" || !Number.isFinite(session.expires_in)) throw new Error("Invalid sign-in response");
  clearApprovalState(storage);
  storage.setItem(SESSION, JSON.stringify({ accessToken: session.access_token,
    expiresAt: Date.now() + Math.min(session.expires_in * 1000, 600000) }));
  return true;
}
export async function gateway(config, token, path, body, method = body ? "POST" : "GET", fetcher = fetch) {
  const response = await fetcher(config.gatewayUrl + path, { method, credentials: "omit", redirect: "error",
    headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
    ...(body ? { body: JSON.stringify(body) } : {}) });
  const data = await response.json().catch(() => null);
  const code = data?.code;
  if (!response.ok) {
    const message = code === "consent_restart_required"
      ? "Start a new authorization request from your assistant. If it remembers an earlier authorization, unlink Next there first."
      : "The request could not be completed.";
    throw Object.assign(new Error(message), { status: response.status, code });
  }
  if (!data) throw new Error("The server did not return a result.");
  return data;
}
