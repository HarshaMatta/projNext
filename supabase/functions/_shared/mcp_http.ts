import { createAuthenticator } from "./auth.ts";
import { handleMcpRequest, resolveMcpAccessRequest } from "./mcp.ts";
import { PostgresAuthTransaction } from "./postgres_auth.ts";

/** Public URLs are deployment configuration, never inferred from Host/Forwarded headers. */
export interface McpHttpConfig {
  resourceUrl: string;
  metadataUrl: string;
  authorizationServerUrl: string;
  allowedOrigins: readonly string[];
  legacyResourceUrls?: readonly string[];
}

function httpsUrl(value: string): URL {
  const url = new URL(value);
  if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash) {
    throw new TypeError("Expected an absolute HTTPS URL without credentials, query or fragment");
  }
  return url;
}

export function parseLegacyResourceUrls(raw: string | undefined): readonly string[] {
  if (raw === undefined || !raw.trim()) return [];
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new TypeError("Malformed NEXT_MCP_LEGACY_RESOURCE_URLS");
  }
  if (!Array.isArray(parsed) || parsed.some((entry) => typeof entry !== "string")) {
    throw new TypeError("NEXT_MCP_LEGACY_RESOURCE_URLS must be a JSON array of HTTPS /v2/mcp URLs");
  }
  return parsed;
}

export function allowedMcpAudiences(config: McpHttpConfig): readonly string[] {
  return [...new Set([config.resourceUrl, ...(config.legacyResourceUrls ?? [])])];
}

export function validateMcpHttpConfig(config: McpHttpConfig): McpHttpConfig {
  const resource = httpsUrl(config.resourceUrl), metadata = httpsUrl(config.metadataUrl);
  httpsUrl(config.authorizationServerUrl);
  if (resource.origin !== metadata.origin || !resource.pathname.endsWith("/v2/mcp") ||
    !metadata.pathname.endsWith("/v2/.well-known/oauth-protected-resource")) {
    throw new TypeError("MCP resource and metadata paths must use the configured gateway origin");
  }
  for (const origin of config.allowedOrigins) {
    if (httpsUrl(origin).origin !== origin) throw new TypeError("Expected an exact HTTPS origin");
  }
  const legacy: string[] = [];
  for (const urlText of config.legacyResourceUrls ?? []) {
    const parsed = httpsUrl(urlText);
    if (!parsed.pathname.endsWith("/v2/mcp")) {
      throw new TypeError("Legacy MCP resource URL must end with /v2/mcp");
    }
    if (urlText !== config.resourceUrl && !legacy.includes(urlText)) legacy.push(urlText);
  }
  return Object.freeze({
    ...config,
    allowedOrigins: Object.freeze([...config.allowedOrigins]),
    legacyResourceUrls: Object.freeze(legacy),
  });
}

export function mcpResourceMetadata(config: McpHttpConfig): Response {
  return Response.json({
    resource: config.resourceUrl,
    authorization_servers: [config.authorizationServerUrl],
    bearer_methods_supported: ["header"],
    resource_name: "Next Inbox",
  }, { headers: { "Cache-Control": "no-store" } });
}

/** Stateless Streamable HTTP with JSON responses. No SSE/session support is advertised. */
export function createMcpHttpHandler(
  auth: ReturnType<typeof createAuthenticator>,
  input?: McpHttpConfig,
) {
  const config = input ? validateMcpHttpConfig(input) : undefined;
  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("Origin");
    if (origin !== null && !config?.allowedOrigins.includes(origin)) {
      return Response.json({ code: "forbidden", message: "Origin is not allowed", retryable: false },
        { status: 403, headers: { "Cache-Control": "no-store", "Vary": "Origin" } });
    }
    const cors: Record<string, string> = { "Vary": "Origin", "Cache-Control": "no-store" };
    if (origin) cors["Access-Control-Allow-Origin"] = origin;
    cors["Access-Control-Expose-Headers"] = "WWW-Authenticate, MCP-Protocol-Version";
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: { ...cors,
        "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
        "Access-Control-Allow-Headers": "Authorization, Content-Type, Accept, MCP-Protocol-Version",
      } });
    }
    // Authentication and the live session/grant gate apply to notifications and GET too.
    const protectedHandler = auth.protect(
      request.method === "POST" ? resolveMcpAccessRequest : () => ({ action: "list" }),
      async (req, access, tx) => {
        if (req.method !== "POST") {
          return new Response(null, { status: 405, headers: { Allow: "POST, OPTIONS" } });
        }
        if (!req.headers.get("content-type")?.toLowerCase().startsWith("application/json")) {
          return Response.json({ code: "invalid_request", message: "Expected application/json" }, { status: 415 });
        }
        if (!(tx instanceof PostgresAuthTransaction)) throw new Error("PostgreSQL transaction required");
        return await handleMcpRequest(req, access, tx);
      },
    );
    const response = await protectedHandler(request);
    const headers = new Headers(response.headers);
    for (const [key, value] of Object.entries(cors)) headers.set(key, value);
    if (response.status === 401 && config) {
      headers.set("WWW-Authenticate", `Bearer resource_metadata="${config.metadataUrl}"`);
    }
    return new Response(response.body, { status: response.status, headers });
  };
}
