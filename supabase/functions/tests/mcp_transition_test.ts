import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose";
import {
  type AuthStore,
  type AuthTransaction,
  createAuthenticator,
} from "../_shared/auth.ts";
import {
  allowedMcpAudiences,
  createMcpHttpHandler,
  mcpResourceMetadata,
  parseLegacyResourceUrls,
  validateMcpHttpConfig,
} from "../_shared/mcp_http.ts";
import { createProxyHandler } from "../../../proxy/vercel/handler.mjs";

function assert(value: unknown, message = "Assertion failed"): asserts value {
  if (!value) throw new Error(message);
}

Deno.test("controlled-domain proxy serves direct 200 OpenAI and Google challenges and fails closed when unset", async () => {
  const unconfigured = createProxyHandler({
    NEXT_UPSTREAM_GATEWAY_ORIGIN: "https://upstream.example.invalid",
  });
  const missingOpenAI = await unconfigured(
    new Request("https://next-connect.vercel.app/.well-known/openai-apps-challenge"),
  );
  assert(missingOpenAI.status === 404);
  const missingGoogle = await unconfigured(
    new Request("https://next-connect.vercel.app/.well-known/google-connected-apps"),
  );
  assert(missingGoogle.status === 404);

  const configured = createProxyHandler({
    NEXT_UPSTREAM_GATEWAY_ORIGIN: "https://upstream.example.invalid",
    OPENAI_APPS_CHALLENGE_TOKEN: "synthetic-openai-challenge-token",
    GOOGLE_CONNECTED_APPS_TOKENS: '["synthetic-google-token-1","synthetic-google-token-2"]',
  });

  const openaiResp = await configured(
    new Request("https://next-connect.vercel.app/.well-known/openai-apps-challenge"),
  );
  assert(openaiResp.status === 200);
  assert(openaiResp.headers.get("content-type")?.startsWith("text/plain"));
  assert(openaiResp.headers.get("cache-control") === "no-store");
  assert(await openaiResp.text() === "synthetic-openai-challenge-token");

  const googleResp = await configured(
    new Request("https://next-connect.vercel.app/.well-known/google-connected-apps"),
  );
  assert(googleResp.status === 200);
  assert(googleResp.headers.get("content-type")?.startsWith("application/json"));
  const googleJson = await googleResp.json();
  assert(
    JSON.stringify(googleJson) ===
      JSON.stringify({ verification_tokens: ["synthetic-google-token-1", "synthetic-google-token-2"] }),
  );

  const postChallenge = await configured(
    new Request("https://next-connect.vercel.app/.well-known/google-connected-apps", { method: "POST" }),
  );
  assert(postChallenge.status === 405);
});

Deno.test("controlled-domain proxy forwards MCP POST/401/WWW-Authenticate and rejects path traversal", async () => {
  const seen: { url: string; method: string; auth: string | null; proto: string | null; body: string }[] = [];
  const handler = createProxyHandler({
    NEXT_UPSTREAM_GATEWAY_ORIGIN: "https://upstream.example.invalid",
  }, async (input, init) => {
    const body = init?.body ? await new Response(init.body).text() : "";
    const headers = new Headers(init?.headers);
    seen.push({
      url: String(input),
      method: init?.method ?? "GET",
      auth: headers.get("authorization"),
      proto: headers.get("mcp-protocol-version"),
      body,
    });
    if (String(input).endsWith("/.well-known/oauth-protected-resource")) {
      return Response.json({
        resource: "https://next-connect.vercel.app/functions/v1/v2/mcp",
        authorization_servers: ["https://upstream.example.invalid/auth/v1"],
      });
    }
    return Response.json(
      { code: "unauthenticated" },
      {
        status: 401,
        headers: {
          "WWW-Authenticate":
            'Bearer resource_metadata="https://next-connect.vercel.app/functions/v1/v2/.well-known/oauth-protected-resource"',
        },
      },
    );
  });

  const traversal = await handler(
    new Request("https://next-connect.vercel.app/functions/v1/v2/..%2fadmin"),
  );
  assert(traversal.status === 404 || traversal.status === 400);
  const doubleEncoded = await handler(
    new Request("https://next-connect.vercel.app/functions/v1/v2/%252e%252e/admin"),
  );
  assert(doubleEncoded.status === 404);
  const nonMcpRest = await handler(
    new Request("https://next-connect.vercel.app/functions/v1/v2/me"),
  );
  assert(nonMcpRest.status === 404);
  const slashSmuggle = await handler(
    new Request("https://next-connect.vercel.app/v2///evil.example/mcp"),
  );
  assert(slashSmuggle.status === 404);
  assert(seen.length === 0);

  const failingProxy = createProxyHandler({
    NEXT_UPSTREAM_GATEWAY_ORIGIN: "https://upstream.example.invalid",
  }, () => Promise.reject(new Error("upstream socket failure")));
  const outage = await failingProxy(
    new Request("https://next-connect.vercel.app/functions/v1/v2/mcp", { method: "POST" }),
  );
  assert(outage.status === 502 && outage.headers.get("cache-control") === "no-store");

  const metadata = await handler(
    new Request("https://next-connect.vercel.app/.well-known/oauth-protected-resource"),
  );
  assert(metadata.status === 200);
  assert((await metadata.json()).resource === "https://next-connect.vercel.app/functions/v1/v2/mcp");

  const rpc = await handler(
    new Request("https://next-connect.vercel.app/functions/v1/v2/mcp", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "MCP-Protocol-Version": "2025-11-25",
      },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize" }),
    }),
  );
  assert(rpc.status === 401);
  assert(
    rpc.headers.get("www-authenticate") ===
      'Bearer resource_metadata="https://next-connect.vercel.app/functions/v1/v2/.well-known/oauth-protected-resource"',
  );
  assert(seen[1].url === "https://upstream.example.invalid/functions/v1/v2/mcp");
  assert(seen[1].proto === "2025-11-25");
});

Deno.test("MCP HTTP transition config accepts both controlled-domain and legacy resource audiences while rejecting foreign ones", async () => {
  const legacyUrl = "https://legacy-project.supabase.co/functions/v1/v2/mcp";
  const controlledUrl = "https://next-connect.vercel.app/functions/v1/v2/mcp";
  const metadataUrl = "https://next-connect.vercel.app/functions/v1/v2/.well-known/oauth-protected-resource";
  const issuer = "https://legacy-project.supabase.co/auth/v1";

  const config = validateMcpHttpConfig({
    resourceUrl: controlledUrl,
    metadataUrl,
    authorizationServerUrl: issuer,
    allowedOrigins: [],
    legacyResourceUrls: parseLegacyResourceUrls(JSON.stringify([legacyUrl, controlledUrl])),
  });
  assert(
    JSON.stringify(allowedMcpAudiences(config)) === JSON.stringify([controlledUrl, legacyUrl]),
  );
  const metaJson = await mcpResourceMetadata(config).json();
  assert(metaJson.resource === controlledUrl);

  const { privateKey, publicKey } = await generateKeyPair("ES256");
  const jwk = { ...(await exportJWK(publicKey)), kid: "k1", alg: "ES256", use: "sig" };
  const keys = createLocalJWKSet({ keys: [jwk] });
  const now = 1_793_808_000;
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const sessionId = "20000000-0000-4000-8000-000000000001";
  const clientId = "30000000-0000-4000-8000-000000000003";

  const store: AuthStore = {
    transaction<T>(_body: (tx: AuthTransaction) => Promise<T>): Promise<T> {
      // Return early via a 401/unauthenticated sentinel when testing pre-handler audience checks,
      // or simulate missing session so valid audience reaches store lock while foreign aud stops at JWT verify.
      return Promise.resolve(null as unknown as T);
    },
  };
  let storeCalls = 0;
  const countingStore: AuthStore = {
    transaction<T>(_body: (tx: AuthTransaction) => Promise<T>): Promise<T> {
      storeCalls++;
      return store.transaction(_body);
    },
  };

  const mcpAuth = createAuthenticator({
    issuer,
    audiences: allowedMcpAudiences(config),
    keyResolver: keys,
    now: () => now,
  }, countingStore);

  const mint = (aud: string) =>
    new SignJWT({
      role: "authenticated",
      session_id: sessionId,
      client_id: clientId,
      iss: issuer,
      aud,
      sub: userId,
    })
      .setProtectedHeader({ alg: "ES256", kid: "k1" })
      .setIssuedAt(now - 10)
      .setExpirationTime(now + 300)
      .sign(privateKey);

  // Valid controlled-domain audience passes JWT verification and enters transaction store.
  const idNew = await mcpAuth.authenticate(
    new Request(controlledUrl, { headers: { Authorization: `Bearer ${await mint(controlledUrl)}` } }),
  );
  assert(idNew.clientId === clientId);

  // Valid legacy audience also passes JWT verification during transition.
  const idLegacy = await mcpAuth.authenticate(
    new Request(controlledUrl, { headers: { Authorization: `Bearer ${await mint(legacyUrl)}` } }),
  );
  assert(idLegacy.subjectUserId === userId);

  // Wrong audience fails JWT verification before reaching store; HTTP handler advertises new metadataUrl.
  const handler = createMcpHttpHandler(mcpAuth, config);
  const wrongResp = await handler(
    new Request(controlledUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${await mint("https://attacker.invalid/functions/v1/v2/mcp")}`,
      },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize" }),
    }),
  );
  assert(wrongResp.status === 401);
  assert(wrongResp.headers.get("www-authenticate") === `Bearer resource_metadata="${metadataUrl}"`);
  assert(storeCalls === 0);
});
