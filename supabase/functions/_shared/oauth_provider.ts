import type { ConnectionRecord } from "./auth.ts";

/** Supabase Auth v2.197.0 protocol port. No service credential, token storage or token logging. */
export interface OAuthDetails {
  authorizationId: string;
  ownerUserId: string;
  clientId: string;
  clientName: string;
  provider?: "chatgpt" | "gemini";
  redirectUri: string;
  scopes: string[];
}
export interface OAuthProvider {
  details(id: string, authorization: string): Promise<OAuthDetails | { redirectUrl: string } | { restartRequired: true }>;
  consent(id: string, action: "approve" | "deny", authorization: string): Promise<string>;
  permitsBinding?(clientId: string, redirectUri: string, provider: string): boolean;
}
export interface OAuthProviderConfig {
  issuer: string;
  publishableKey: string;
  siteOrigin: string;
  allowedClientIds: readonly string[];
  allowedRedirectUris: readonly string[];
  gemini?: { clientId: string; redirectUris: readonly string[] };
}

function exactHttps(value: string): URL {
  const url = new URL(value);
  if (url.protocol !== "https:" || url.username || url.password || url.hash) throw new Error("Invalid OAuth URL");
  return url;
}

export function validateProviderRedirect(value: string, registered: string): string {
  const actual = exactHttps(value), expected = exactHttps(registered);
  if (actual.origin !== expected.origin || actual.pathname !== expected.pathname ||
    [...expected.searchParams].some(([k, v]) => actual.searchParams.get(k) !== v)) {
    throw new Error("Provider redirect mismatch");
  }
  return actual.href;
}

function matchingRedirect(value: string, registrations: readonly string[]): string | undefined {
  for (const registered of registrations) {
    try { return validateProviderRedirect(value, registered); } catch { /* try the next registered target */ }
  }
}

export class SupabaseOAuthProvider implements OAuthProvider {
  constructor(private readonly config: OAuthProviderConfig, private readonly fetcher: typeof fetch = fetch) {
    const issuer = exactHttps(config.issuer), origin = exactHttps(config.siteOrigin);
    if (issuer.search || issuer.pathname !== "/auth/v1" || origin.origin !== config.siteOrigin ||
      !config.publishableKey || !Array.isArray(config.allowedClientIds) || !config.allowedClientIds.length ||
      !Array.isArray(config.allowedRedirectUris) || !config.allowedRedirectUris.length ||
      config.allowedClientIds.some((id) => !/^[a-f0-9-]{36}$/i.test(id))) {
      throw new TypeError("Invalid explicit OAuth provider configuration");
    }
    config.allowedRedirectUris.forEach(exactHttps);
    if (config.gemini !== undefined) {
      const gemini = config.gemini;
      if (!gemini || Object.keys(gemini).some((key) => key !== "clientId" && key !== "redirectUris") ||
        typeof gemini.clientId !== "string" || !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(gemini.clientId) ||
        config.allowedClientIds.some((id) => id.toLowerCase() === gemini.clientId) ||
        !Array.isArray(gemini.redirectUris) || !gemini.redirectUris.length ||
        new Set(gemini.redirectUris).size !== gemini.redirectUris.length) {
        throw new TypeError("Invalid Gemini OAuth client configuration");
      }
      const legacyDestinations = config.allowedRedirectUris.map((uri) => {
        const url = exactHttps(uri);
        return url.origin + url.pathname;
      });
      for (const uri of gemini.redirectUris) {
        if (typeof uri !== "string") throw new TypeError("Invalid Gemini OAuth callback");
        const url = exactHttps(uri);
        if (legacyDestinations.includes(url.origin + url.pathname)) {
          throw new TypeError("Gemini and ChatGPT OAuth callbacks must use different destinations");
        }
      }
    }
  }

  permitsBinding(clientId: string, redirectUri: string, provider: string): boolean {
    if (provider === "gemini") {
      return this.config.gemini?.clientId === clientId &&
        this.config.gemini.redirectUris.includes(redirectUri);
    }
    return provider === "chatgpt" && this.config.allowedClientIds.includes(clientId) &&
      this.config.allowedRedirectUris.includes(redirectUri);
  }

  allowsNativeConnection(connection: ConnectionRecord): boolean {
    return connection.provider !== "gemini" && connection.clientId !== this.config.gemini?.clientId;
  }

  allowsMcpConnection(connection: ConnectionRecord): boolean {
    return (connection.provider === "gemini") === (connection.clientId === this.config.gemini?.clientId);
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
    // ChatGPT resume behavior; Gemini must restart with fresh Next consent.
    if (typeof body.redirect_url === "string") {
      const redirectUrl = matchingRedirect(body.redirect_url, this.config.allowedRedirectUris);
      if (redirectUrl) return { redirectUrl };
      if (matchingRedirect(body.redirect_url, this.config.gemini?.redirectUris ?? [])) return { restartRequired: true };
      throw new Error("Unregistered provider redirect");
    }
    const client = body.client as Record<string, unknown> | undefined;
    const user = body.user as Record<string, unknown> | undefined;
    const provider = typeof client?.id === "string" && client.id === this.config.gemini?.clientId
      ? "gemini" : "chatgpt";
    if (body.authorization_id !== id || typeof user?.id !== "string" ||
      typeof client?.id !== "string" ||
      typeof body.redirect_uri !== "string" || !this.permitsBinding(client.id, body.redirect_uri, provider) ||
      typeof body.scope !== "string") throw new Error("Invalid provider authorization details");
    return { authorizationId: id, ownerUserId: user.id, clientId: client.id,
      clientName: provider === "gemini" ? "Gemini" : typeof client.name === "string" ? client.name.slice(0, 200) : "ChatGPT",
      ...(provider === "gemini" ? { provider } : {}),
      redirectUri: body.redirect_uri, scopes: body.scope.split(" ").filter(Boolean) };
  }

  async consent(id: string, action: "approve" | "deny", authorization: string): Promise<string> {
    const body = await this.call(id, authorization, action);
    if (typeof body.redirect_url !== "string") throw new Error("Invalid provider consent response");
    const redirectUrl = matchingRedirect(body.redirect_url,
      [...this.config.allowedRedirectUris, ...(this.config.gemini?.redirectUris ?? [])]);
    if (!redirectUrl) throw new Error("Unregistered provider redirect");
    return redirectUrl;
  }
}
