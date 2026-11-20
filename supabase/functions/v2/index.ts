import postgres from "postgres";
import { createAuthenticator } from "../_shared/auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { PostgresAuthStore } from "../_shared/postgres_auth.ts";
import { validateMcpHttpConfig } from "../_shared/mcp_http.ts";
import { SupabaseOAuthProvider } from "../_shared/oauth_provider.ts";
import { createOAuthConsentGateway } from "../_shared/oauth_consent.ts";
import { withBrowserCors } from "../_shared/browser_cors.ts";

function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing gateway configuration: " + name);
  return value;
}

if (import.meta.main) {
  const pool = postgres(required("NEXT_GATEWAY_DATABASE_URL"), { max: 4, prepare: false });
  const store = new PostgresAuthStore(pool);
  const issuer = required("NEXT_AUTH_ISSUER");
  const geminiConfig = Deno.env.get("NEXT_GEMINI_OAUTH_CLIENT");
  const provider = new SupabaseOAuthProvider({ issuer, publishableKey: required("NEXT_SUPABASE_PUBLISHABLE_KEY"),
    siteOrigin: required("NEXT_OAUTH_SITE_ORIGIN"), allowedClientIds: JSON.parse(required("NEXT_OAUTH_ALLOWED_CLIENT_IDS")),
    allowedRedirectUris: JSON.parse(required("NEXT_OAUTH_ALLOWED_REDIRECT_URIS")),
    ...(geminiConfig === undefined ? {} : { gemini: JSON.parse(geminiConfig) }) });
  const origins = JSON.parse(required("NEXT_GATEWAY_ALLOWED_ORIGINS"));
  const mcp = validateMcpHttpConfig({ resourceUrl: required("NEXT_MCP_RESOURCE_URL"),
    metadataUrl: required("NEXT_MCP_METADATA_URL"), authorizationServerUrl: issuer, allowedOrigins: origins });
  const auth = createAuthenticator({
    issuer,
    audiences: [required("NEXT_AUTH_AUDIENCE")],
    allowConnection: (connection) => provider.allowsNativeConnection(connection),
  }, store);
  const mcpAuth = createAuthenticator({ issuer, audiences: [mcp.resourceUrl],
    allowConnection: (connection) => provider.allowsMcpConnection(connection),
  }, store);
  const router = withBrowserCors(createGatewayRouter(auth, undefined,
    { mcp, mcpAuth, oauthConsent: createOAuthConsentGateway(auth, provider) }), mcp.allowedOrigins);
  Deno.serve((request) => {
    const url = new URL(request.url);
    if (url.pathname.startsWith("/functions/v1/v2/")) {
      url.pathname = url.pathname.slice("/functions/v1".length);
      return router(new Request(url, request));
    }
    return router(request);
  });
}
