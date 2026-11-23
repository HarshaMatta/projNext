import type { ConnectionRecord } from "./auth.ts";

type AssistantProvider = "chatgpt" | "gemini" | "muse";
interface AssistantClient {
  readonly clientId: string;
  readonly provider: AssistantProvider;
  readonly displayName: string;
  readonly redirectUris: readonly string[];
  readonly enabled: boolean;
}

/** Supabase Auth v2.197.0 protocol port. No service credential, token storage or token logging. */
export interface OAuthDetails {
  authorizationId: string;
  ownerUserId: string;
  clientId: string;
  clientName: string;
  provider: AssistantProvider;
  redirectUri: string;
  scopes: string[];
}
export interface OAuthProvider {
  details(id: string, authorization: string): Promise<OAuthDetails | { redirectUrl: string } | { restartRequired: true }>;
  consent(id: string, action: "approve" | "deny", authorization: string, registeredRedirect: string): Promise<string>;
  permitsBinding(clientId: string, redirectUri: string, provider: string): boolean;
}
export interface OAuthProviderConfig {
  issuer: string;
  publishableKey: string;
  siteOrigin: string;
  clients: unknown;
}

function parseConfiguration(raw: string | undefined): unknown {
  if (raw === undefined) return undefined;
  try { return JSON.parse(raw); } catch { throw new TypeError("Malformed OAuth client configuration"); }
}

export function loadOAuthClients(env: (name: string) => string | undefined): unknown {
  const registry = env("NEXT_OAUTH_CLIENTS");
  if (registry !== undefined) return parseConfiguration(registry);

  // The deployed legacy variables describe one ChatGPT registration. Multiple
  // IDs have no unambiguous association with the flat callback list.
  const legacyIds = parseConfiguration(env("NEXT_OAUTH_ALLOWED_CLIENT_IDS"));
  if (!Array.isArray(legacyIds) || legacyIds.length !== 1) {
    throw new TypeError("Configure NEXT_OAUTH_CLIENTS for multiple OAuth clients");
  }
  const clients: unknown[] = [{ clientId: legacyIds[0], provider: "chatgpt", displayName: "ChatGPT",
    redirectUris: parseConfiguration(env("NEXT_OAUTH_ALLOWED_REDIRECT_URIS")), enabled: true }];
  const gemini = parseConfiguration(env("NEXT_GEMINI_OAUTH_CLIENT"));
  if (gemini !== undefined) {
    if (!gemini || typeof gemini !== "object" || Array.isArray(gemini) ||
      Object.keys(gemini).some((key) => key !== "clientId" && key !== "redirectUris")) {
      throw new TypeError("Invalid legacy Gemini OAuth client configuration");
    }
    clients.push({ ...gemini, provider: "gemini", displayName: "Gemini", enabled: true });
  }
  return clients;
}

function exactHttps(value: string): URL {
  const url = new URL(value);
  if (url.protocol !== "https:" || url.username || url.password || url.hash) throw new Error("Invalid OAuth URL");
  return url;
}

export function validateProviderRedirect(value: string, registered: string): string {
  const actual = exactHttps(value), expected = exactHttps(registered);
  if (actual.origin !== expected.origin || actual.pathname !== expected.pathname) {
    throw new Error("Provider redirect mismatch");
  }
  const responseParameters = new Set(["code", "state", "error", "error_description"]);
  for (const key of new Set([...expected.searchParams.keys(), ...actual.searchParams.keys()])) {
    const registeredValues = expected.searchParams.getAll(key);
    const receivedValues = actual.searchParams.getAll(key);
    // Supabase may append its OAuth response fields. Other query parameters
    // are part of the registered destination, including their multiplicity.
    if (!registeredValues.length && responseParameters.has(key) && receivedValues.length === 1) continue;
    if (registeredValues.length !== receivedValues.length ||
      registeredValues.some((value, i) => value !== receivedValues[i])) {
      throw new Error("Provider redirect mismatch");
    }
  }
  return actual.href;
}

function matchingRedirect(value: string, registrations: readonly string[]): string | undefined {
  for (const registered of registrations) {
    try { return validateProviderRedirect(value, registered); } catch { /* try the next registered target */ }
  }
}

export class SupabaseOAuthProvider implements OAuthProvider {
  private readonly clients = new Map<string, AssistantClient>();

  constructor(private readonly config: OAuthProviderConfig, private readonly fetcher: typeof fetch = fetch) {
    const issuer = exactHttps(config.issuer), origin = exactHttps(config.siteOrigin);
    if (issuer.search || issuer.pathname !== "/auth/v1" || origin.origin !== config.siteOrigin ||
      !config.publishableKey || !Array.isArray(config.clients) || !config.clients.length) {
      throw new TypeError("Invalid explicit OAuth provider configuration");
    }
    for (const entry of config.clients) {
      if (!entry || typeof entry !== "object" || Array.isArray(entry) ||
        Object.keys(entry).some((key) => !["clientId", "provider", "displayName", "redirectUris", "enabled"].includes(key)) ||
        typeof entry.clientId !== "string" || !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(entry.clientId) ||
        this.clients.has(entry.clientId) || !["chatgpt", "gemini", "muse"].includes(entry.provider as string) ||
        typeof entry.displayName !== "string" || !entry.displayName.trim() || entry.displayName.length > 200 ||
        typeof entry.enabled !== "boolean" || !Array.isArray(entry.redirectUris) || !entry.redirectUris.length ||
        new Set(entry.redirectUris).size !== entry.redirectUris.length) {
        throw new TypeError("Invalid OAuth client registration");
      }
      for (const uri of entry.redirectUris) {
        if (typeof uri !== "string" || uri.includes("*") || !uri.startsWith("https://") || uri.trim() !== uri) {
          throw new TypeError("Invalid OAuth client callback");
        }
        exactHttps(uri);
      }
      this.clients.set(entry.clientId, Object.freeze({ clientId: entry.clientId, provider: entry.provider,
        displayName: entry.displayName.trim(), redirectUris: Object.freeze([...entry.redirectUris]), enabled: entry.enabled }));
    }
  }

  permitsBinding(clientId: string, redirectUri: string, provider: string): boolean {
    const client = this.clients.get(clientId);
    return !!client?.enabled && client.provider === provider && client.redirectUris.includes(redirectUri);
  }

  allowsNativeConnection(connection: ConnectionRecord): boolean {
    return connection.provider !== "gemini" && connection.provider !== "muse" && this.allowsMcpConnection(connection);
  }

  allowsMcpConnection(connection: ConnectionRecord): boolean {
    const client = this.clients.get(connection.clientId);
    if (client) return client.enabled && client.provider === connection.provider;
    // Existing connectors outside this registry continue using their stored grants.
    return connection.provider !== "chatgpt" && connection.provider !== "gemini" && connection.provider !== "muse";
  }

  private async call(id: string, authorization: string, action?: "approve" | "deny"): Promise<Record<string, unknown>> {
    try {
      const response = await this.fetcher(this.config.issuer + "/oauth/authorizations/" + encodeURIComponent(id) +
        (action ? "/consent" : ""), {
        method: action ? "POST" : "GET", redirect: "error", signal: AbortSignal.timeout(10000),
        headers: { Authorization: authorization, apikey: this.config.publishableKey,
          Origin: this.config.siteOrigin, "Content-Type": "application/json" },
        ...(action ? { body: JSON.stringify({ action }) } : {}),
      });
      if (!response.ok) throw new Error("Provider rejected authorization");
      const body = await response.json();
      if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error("Invalid provider response");
      return body;
    } catch {
      // Never include provider diagnostics, callback codes, body, credentials or URL in errors.
      throw new Error("OAuth provider request unavailable");
    }
  }

  async details(id: string, authorization: string): ReturnType<OAuthProvider["details"]> {
    const body = await this.call(id, authorization);
    // A remembered redirect has no verified client details. Keep the legacy
    // ChatGPT resume behavior for an unambiguous, enabled destination only.
    if (typeof body.redirect_url === "string") {
      const redirect = body.redirect_url;
      const matches = [...this.clients.values()].filter((client) => matchingRedirect(redirect, client.redirectUris));
      if (!matches.length) throw new Error("Unregistered provider redirect");
      if (matches.length !== 1 || matches[0].provider !== "chatgpt" || !matches[0].enabled) return { restartRequired: true };
      return { redirectUrl: exactHttps(redirect).href };
    }
    const client = body.client as Record<string, unknown> | undefined;
    const user = body.user as Record<string, unknown> | undefined;
    const registered = typeof client?.id === "string" ? this.clients.get(client.id) : undefined;
    if (body.authorization_id !== id || typeof user?.id !== "string" ||
      !registered?.enabled || typeof body.redirect_uri !== "string" || !registered.redirectUris.includes(body.redirect_uri) ||
      typeof body.scope !== "string") throw new Error("Invalid provider authorization details");
    return { authorizationId: id, ownerUserId: user.id, clientId: registered.clientId,
      clientName: registered.displayName, provider: registered.provider,
      redirectUri: body.redirect_uri, scopes: body.scope.split(" ").filter(Boolean) };
  }

  async consent(id: string, action: "approve" | "deny", authorization: string, registeredRedirect: string): Promise<string> {
    const body = await this.call(id, authorization, action);
    if (typeof body.redirect_url !== "string") throw new Error("Invalid provider consent response");
    return validateProviderRedirect(body.redirect_url, registeredRedirect);
  }
}
