const DEFAULT_UPSTREAM_ORIGIN = "https://qccanuremdtywpaelcwm.supabase.co";
const FORWARD_REQUEST_HEADERS = ["authorization", "content-type", "accept", "mcp-protocol-version", "origin"];
const FORWARD_RESPONSE_HEADERS = [
  "content-type",
  "cache-control",
  "www-authenticate",
  "mcp-protocol-version",
  "access-control-allow-origin",
  "access-control-allow-methods",
  "access-control-allow-headers",
  "access-control-expose-headers",
  "vary",
  "allow",
];

function noStoreText(body, status, contentType) {
  return new Response(body, {
    status,
    headers: {
      "Content-Type": contentType,
      "Cache-Control": "no-store",
    },
  });
}

function parseGoogleTokens(raw) {
  if (!raw || !String(raw).trim()) return [];
  const text = String(raw).trim();
  if (text.startsWith("[")) {
    const parsed = JSON.parse(text);
    if (!Array.isArray(parsed)) throw new Error("Invalid Google verification token list");
    return parsed.map((v) => String(v).trim()).filter(Boolean);
  }
  return text.split(",").map((v) => v.trim()).filter(Boolean);
}

function normalizeUpstreamOrigin(raw) {
  const url = new URL(raw || DEFAULT_UPSTREAM_ORIGIN);
  if (url.protocol !== "https:" || url.pathname !== "/" || url.search || url.hash) {
    throw new Error("Invalid upstream gateway origin");
  }
  return url.origin;
}

function mapGatewayPath(pathname) {
  let decoded;
  try {
    decoded = decodeURIComponent(pathname);
  } catch {
    return null;
  }
  if (decoded.includes("..") || decoded.includes("\\")) return null;
  if (
    pathname === "/.well-known/oauth-protected-resource" ||
    pathname.startsWith("/.well-known/oauth-protected-resource/")
  ) {
    return "/functions/v1/v2/.well-known/oauth-protected-resource";
  }
  if (pathname.startsWith("/functions/v1/v2/")) return pathname;
  if (pathname.startsWith("/v2/")) return "/functions/v1" + pathname;
  return null;
}

/** Controlled-origin Edge proxy serving root .well-known challenges and forwarding Next v2 MCP traffic. */
export function createProxyHandler(env = {}, fetcher = fetch) {
  const upstreamOrigin = normalizeUpstreamOrigin(env.NEXT_UPSTREAM_GATEWAY_ORIGIN);

  return async (request) => {
    const url = new URL(request.url);
    const { pathname } = url;

    if (pathname === "/.well-known/openai-apps-challenge") {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return noStoreText("Method not allowed", 405, "text/plain; charset=utf-8");
      }
      const token = (env.OPENAI_APPS_CHALLENGE_TOKEN || "").trim();
      if (!token || /[\r\n]/.test(token)) {
        return noStoreText("Not found", 404, "text/plain; charset=utf-8");
      }
      return noStoreText(request.method === "HEAD" ? null : token, 200, "text/plain; charset=utf-8");
    }

    if (pathname === "/.well-known/google-connected-apps") {
      if (request.method !== "GET" && request.method !== "HEAD") {
        return noStoreText(JSON.stringify({ error: "method_not_allowed" }), 405, "application/json; charset=utf-8");
      }
      let tokens;
      try {
        tokens = parseGoogleTokens(env.GOOGLE_CONNECTED_APPS_TOKENS);
      } catch {
        return noStoreText(JSON.stringify({ error: "invalid_configuration" }), 500, "application/json; charset=utf-8");
      }
      if (!tokens.length) {
        return noStoreText(JSON.stringify({ error: "not_found" }), 404, "application/json; charset=utf-8");
      }
      return noStoreText(
        request.method === "HEAD" ? null : JSON.stringify({ verification_tokens: tokens }),
        200,
        "application/json; charset=utf-8",
      );
    }

    const mappedPath = mapGatewayPath(pathname);
    if (!mappedPath) {
      return noStoreText("Not found", 404, "text/plain; charset=utf-8");
    }

    const targetUrl = new URL(mappedPath + url.search, upstreamOrigin);
    const headers = new Headers();
    for (const name of FORWARD_REQUEST_HEADERS) {
      const val = request.headers.get(name);
      if (val !== null) headers.set(name, val);
    }

    const hasBody = request.method !== "GET" && request.method !== "HEAD" && request.method !== "OPTIONS";
    const upstreamResponse = await fetcher(targetUrl.href, {
      method: request.method,
      headers,
      body: hasBody ? request.body : undefined,
      redirect: "manual",
    });

    const outHeaders = new Headers();
    for (const name of FORWARD_RESPONSE_HEADERS) {
      const val = upstreamResponse.headers.get(name);
      if (val !== null) outHeaders.set(name, val);
    }
    if (!outHeaders.has("cache-control")) outHeaders.set("cache-control", "no-store");

    return new Response(upstreamResponse.body, {
      status: upstreamResponse.status,
      headers: outHeaders,
    });
  };
}
