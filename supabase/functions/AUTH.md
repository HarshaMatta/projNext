# NX-011 local authentication foundation

This module implements the trusted identity and application-grant stage for the accepted NX-005 contract. It is local tested code, not a deployed endpoint, complete sign-in UI or verified OAuth connection. NX-011 remains incomplete until the first hosted Apple/OAuth flow and production adapter are exercised.

## Run the checks

Use Deno 2.9.6 from this directory:

```sh
rtk proxy deno check --frozen _shared/auth.ts tests/auth_test.ts
rtk proxy deno lint _shared/auth.ts tests/auth_test.ts
rtk proxy deno test --frozen tests/auth_test.ts
```

`deno.json` pins JOSE 6.2.15 and `deno.lock` records dependency integrity. CI runs those same credential-free checks. Tests generate ES256 and RSA signing keys in memory and exercise the production middleware with actual JOSE signatures. The transactional store is a synthetic in-memory test double; these tests do not establish PostgreSQL lock behavior, provider session access, real key rotation or hosted consent success.

## Implemented boundary

`createAuthenticator` verifies a compact Bearer token against a server-configured HTTPS issuer, audience allowlist and issuer JWKS. It allows ES256/RS256, requires a known key ID and user-role/session/expiry claims, rejects token-supplied key URLs and symmetric/service-role credentials, and keeps no token in the minted identity. The maximum accepted access-token lifetime is one hour with no clock tolerance; configure the provider accordingly. Network JWKS loading needs the deployed Deno process's explicit network permission. Tests use server-injected local keys.

`withAuthorization` accepts only identities minted by that authenticator. Inside one store transaction it locks and revalidates the authoritative session, binds optional OAuth client ID exactly, discovers the subject's personal workspace, then locks the current application connection grant. Signature validity alone cannot keep a revoked session or connection alive. Actor kind and database context derive from these verified records, never request account IDs, actor flags, OAuth scope text or a cached previous decision. Token and authoritative session expiry are checked again after awaited lookups immediately before the domain callback.

Connector grants contain application capabilities `read`, `routine_write` and `submit_proposals`, explicit project IDs and an explicit Inbox flag. They are not assumed custom provider OAuth scopes. Read requires a current active grant; write/proposal additionally require their capability. Project moves require both source and destination. A session's scope comes from its actual parent task. Owner-only operations reject connector actors. URL-shaped provider client IDs remain exact opaque identifiers without asserting provider CIMD support.

`protect` composes token verification and authorization around a trusted route callback. Public errors use the frozen contract's sanitized codes and `Cache-Control: no-store`. The module does not log tokens, claims, request payloads or provider diagnostics. Authentication failure is `unauthenticated`; store failure is `temporarily_unavailable`. Routes must also redact Authorization, refresh tokens and callback codes from access logs, tracing and exception collectors.

The route must validate its domain command and derive **all** touched resources and destination projects before building `AccessRequest`. Do not pass a caller's claimed access requirements through directly. A list handler must apply the returned `projectScope` to its actual query; receiving a scope object does not filter arbitrary queries automatically. Receipts, repeated idempotent requests and reads use the same current grant gate.

This stage does not apply mutations or decide protected-field, sealed-plan, proposal, multi-task or scheduled-run policy. The later mutation gateway must enforce those frozen policies in the same transaction, including current correction protection on retries. `routine_write` authorization alone does not authorize a destructive or protected-field effect. No HTTP service is mounted by this change.

## Production store port and SQL integration

`AuthStore.transaction` must use a trusted server connection and hold authoritative session/connection locks until the domain callback commits; exceptions must roll back. Revocation must use compatible row locking, giving an order between a completed authorized transaction and a committed revocation. Every subsequent call, including receipt replay, rechecks current state. Do not substitute a stale session/grant cache or locally decoded JWT payload for those reads.

The adapter is not implemented in this starter. It must establish server-only access to authoritative Supabase session state (including actual OAuth session/client association and logout/revocation behavior) and coordinate that state with the local application-grant transaction. If this cannot be made authoritative and race-safe on the selected host, fail closed and revise the adapter design before enabling the endpoint. Never synthesize an owner session when a provider client claim is absent.

The NX-010 integration contract is:

1. Verify the token, then look up and lock `session_id` and its authoritative subject/client association. No caller-supplied subject is accepted.
2. Use a trusted transaction with `SET LOCAL ROLE next_gateway`. `getWorkspaceOwnedBy(verifiedSubject)` first sets transaction-local `next.subject` from its verified argument; the owner-only workspace SELECT policy permits bootstrap without a workspace hint.
3. Resolve exactly that subject's personal workspace and call `setLocalIdentity` to set both `next.subject` and `next.workspace` with bound parameters and transaction-local lifetime.
4. Lock/read the current connection and project associations, load authoritative resource scopes and perform domain policy/effects under that same trusted context.
5. Commit or roll back before returning the connection to a pool. A fresh transaction has no inherited identity.

`next_private` is not exposed to browser/native roles. Neither anon nor authenticated clients may read/write domain tables or set trusted database context. The gateway role is NOLOGIN/NOBYPASSRLS; deployment credentials and role membership are separate unconfigured operations. The session lookup may need a separately scoped provider-authoritative adapter; no service-role key belongs in the browser, native bundle or Pages.

## Hosted setup and first-host experiment still required

The existing native bundle identifier is `com.matta.Next`. No Apple sign-in entitlement, Apple Services ID, Supabase project/configuration or live connection was configured by this change. Native secure-session persistence in Keychain remains native authentication integration work.

The selected future callback/consent origin is the existing Pages site `https://harshamatta.github.io/projNext/`, served from `main/docs`. This change adds no HTML there and performs no deployment. Candidate post-auth callback and consent paths must be explicitly registered after their implementation and review; provider callback and application callback are different surfaces.

Before enabling a host:

1. Configure Apple native App ID and web Services ID grouped under the same primary Apple App ID. Map the stable Apple subject to the same Supabase user across native and web. Do not merge accounts by email or Apple private-relay address.
2. Configure the Apple provider return URL supplied by the selected Supabase project, normally `https://<project-ref>.supabase.co/auth/v1/callback`. Register the separately approved application callback URLs and static consent URL. Do not substitute a Pages post-auth callback for Apple's provider return URL.
3. Keep Apple `.p8` signing key and web OAuth client-secret JWT generation on the server. Regenerate the web client-secret JWT before its at-most-six-month expiry, with ownership, expiry monitoring and a verified rotation rehearsal. The private signing key is not rotated simply by regenerating that JWT and is never bundled in native code or Pages.
4. Implement browser PKCE/state and provider-supported consent using the actual authorization request identifier (`getAuthorizationDetails`, approve/deny). Publishable browser configuration only; no Supabase service credential or Apple private key. Native session/refresh secrets go in Keychain. Keep callback codes out of URLs/logs after exchange.
5. Register a disposable authorized OAuth client, verify the exact JWT issuer/audience/algorithm/session/client claims and provider session lookup under this host, and connect application read/routine-write/proposal grants to explicit project selection. Do not claim provider custom scopes or CIMD support from this module's representable client-ID grammar.
6. Run the reproducible two-user experiment below, retain sanitized receipts and exact host/account/permission results, then have another reviewer assess NX-011 acceptance. Missing account/project/consent setup is a blocker, not a passing result.

## Disposable first-host experiment

Use two synthetic user accounts A/B, two projects owned by A, one owned by B and one authorized connector. Use disposable tasks only. Record provider configuration versions, server commit, timestamps, sanitized request IDs/statuses and API mutation/receipt IDs; never retain access/refresh tokens or personal content.

- Complete Apple native and browser sign-in; verify the same stable Apple account resolves to one Supabase subject and one personal workspace. Verify logout and session expiry against authoritative provider state.
- Complete real connector approval and denial through the first selected host. Grant only A/project1 and no Inbox. Read project1 successfully; deny project2, B's project, Inbox and forged account/workspace IDs. Verify actual client binding rather than trusting a body/client hint.
- Allow a single authorized routine edit through the later mutation gateway, then narrow to read-only and deny another write. Verify proposal submission requires the separate application capability and destructive/protected/multiple-task effects obey proposal policy.
- Revoke the connection and retry reads, writes and an earlier successful idempotent request using the still-unexpired token. Deny all new authorization; do not replay a new effect. Verify actual receipt disclosure rules under current grant.
- Revoke/logout the provider session, repeat with its unexpired JWT and deny. Exercise expiry while requests wait for locks; concurrent revoke/write must have a documented transaction order and no effect authorized after committed revocation.
- Rotate provider signing keys with the host's real JWKS, and rehearse Apple web client-secret regeneration separately. Verify failures disclose no token/claim/private diagnostics in client output or operational logs.

No such hosted experiment was run. The concrete missing inputs are an approved configured Supabase Auth/OAuth project, grouped Apple web/native configuration, deployed reviewed callback/consent implementation, authoritative session/database adapter, and first-host authorization/consent. No credential request or deployment is part of this local starter.

## Primary references

- [Supabase JWTs](https://supabase.com/docs/guides/auth/jwts) and [OAuth token security](https://supabase.com/docs/guides/auth/oauth-server/token-security)
- [Supabase Apple sign-in](https://supabase.com/docs/guides/auth/social-sign-in/auth-apple) and [Apple web configuration](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web)
- [Supabase OAuth server setup and consent](https://supabase.com/docs/guides/auth/oauth-server/getting-started), [MCP authentication](https://supabase.com/docs/guides/auth/oauth-server/mcp-authentication)
- [JOSE JWT verification](https://github.com/panva/jose/blob/main/docs/jwt/verify/functions/jwtVerify.md), [Deno installation](https://docs.deno.com/runtime/getting_started/installation/)
