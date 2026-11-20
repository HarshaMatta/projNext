/** Supabase Auth v2.197.0 protocol port. No service credential, token storage or token logging. */
export interface OAuthDetails {
  authorizationId: string;
  ownerUserId: string;
  clientId: string;
  clientName: string;
  redirectUri: string;
  scopes: string[];
}
export interface OAuthProvider {
  details(id: string, authorization: string): Promise<OAuthDetails | { redirectUrl: string }>;
  consent(id: string, action: "approve" | "deny", authorization: string): Promise<string>;
}
export interface OAuthProviderConfig {
  issuer: string;
  publishableKey: string;
  siteOrigin: string;
  allowedClientIds: readonly string[];
  allowedRedirectUris: readonly string[];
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

export class SupabaseOAuthProvider implements OAuthProvider {
  constructor(private readonly config: OAuthProviderConfig, private readonly fetcher: typeof fetch = fetch) {
    const issuer = exactHttps(config.issuer), origin = exactHttps(config.siteOrigin);
    if (issuer.search || issuer.pathname !== "/auth/v1" || origin.origin !== config.siteOrigin ||
      !config.publishableKey || !config.allowedClientIds.length || !config.allowedRedirectUris.length ||
      config.allowedClientIds.some((id) => !/^[a-f0-9-]{36}$/i.test(id))) {
      throw new TypeError("Invalid explicit OAuth provider configuration");
    }
    config.allowedRedirectUris.forEach(exactHttps);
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

  private allowedRedirect(value: string): string {
    for (const registered of this.config.allowedRedirectUris) {
      try { return validateProviderRedirect(value, registered); } catch { /* try exact registered target */ }
    }
    throw new Error("Unregistered provider redirect");
  }

  async details(id: string, authorization: string): Promise<OAuthDetails | { redirectUrl: string }> {
    const body = await this.call(id, authorization);
    if (typeof body.redirect_url === "string") return { redirectUrl: this.allowedRedirect(body.redirect_url) };
    const client = body.client as Record<string, unknown> | undefined;
    const user = body.user as Record<string, unknown> | undefined;
    if (body.authorization_id !== id || typeof user?.id !== "string" ||
      typeof client?.id !== "string" || !this.config.allowedClientIds.includes(client.id) ||
      typeof body.redirect_uri !== "string" || !this.config.allowedRedirectUris.includes(body.redirect_uri) ||
      typeof body.scope !== "string") throw new Error("Invalid provider authorization details");
    return { authorizationId: id, ownerUserId: user.id, clientId: client.id,
      clientName: typeof client.name === "string" ? client.name.slice(0, 200) : "ChatGPT",
      redirectUri: body.redirect_uri, scopes: body.scope.split(" ").filter(Boolean) };
  }

  async consent(id: string, action: "approve" | "deny", authorization: string): Promise<string> {
    const body = await this.call(id, authorization, action);
    if (typeof body.redirect_url !== "string") throw new Error("Invalid provider consent response");
    return this.allowedRedirect(body.redirect_url);
  }
}
