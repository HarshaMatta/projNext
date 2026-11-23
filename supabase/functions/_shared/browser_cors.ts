/** Bearer-only browser access. No cookies or wildcard/reflective origins. */
export function withBrowserCors(handler: (request: Request) => Promise<Response>, allowedOrigins: readonly string[]) {
  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("Origin");
    if (origin !== null && !allowedOrigins.includes(origin)) {
      return Response.json({ code: "forbidden", message: "Origin is not allowed" },
        { status: 403, headers: { "Cache-Control": "no-store", Vary: "Origin" } });
    }
    const headers = new Headers({ "Cache-Control": "no-store", Vary: "Origin" });
    if (origin) headers.set("Access-Control-Allow-Origin", origin);
    if (request.method === "OPTIONS") {
      headers.set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS");
      headers.set("Access-Control-Allow-Headers", "Authorization, Content-Type, Accept, MCP-Protocol-Version, X-Effect-Plan-Id");
      return new Response(null, { status: 204, headers });
    }
    const response = await handler(request);
    const result = new Headers(response.headers);
    for (const [key, value] of headers) result.set(key, value);
    return new Response(response.body, { status: response.status, headers: result });
  };
}
