import postgres from "postgres";
import { createAuthenticator } from "../_shared/auth.ts";
import { createGatewayRouter } from "../_shared/endpoints.ts";
import { PostgresAuthStore } from "../_shared/postgres_auth.ts";

function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing gateway configuration: " + name);
  return value;
}

if (import.meta.main) {
  const pool = postgres(required("NEXT_GATEWAY_DATABASE_URL"), { max: 4, prepare: false });
  const auth = createAuthenticator({
    issuer: required("NEXT_AUTH_ISSUER"),
    audiences: [required("NEXT_AUTH_AUDIENCE")],
  }, new PostgresAuthStore(pool));
  const router = createGatewayRouter(auth);
  Deno.serve((request) => {
    const url = new URL(request.url);
    if (url.pathname.startsWith("/functions/v1/v2/")) {
      url.pathname = url.pathname.slice("/functions/v1".length);
      return router(new Request(url, request));
    }
    return router(request);
  });
}
