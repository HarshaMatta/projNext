# ChatGPT → Next Inbox (NX-065 local connection packet)

This packet implements an interactive MCP connection. It has not been deployed or connected to ChatGPT. Local signed-token/provider-fixture tests do not establish hosted OAuth, iPhone convergence or unattended scheduling.

The supported first observation is: connect an explicitly approved Inbox grant, ask ChatGPT to add **Submit my research notes**, and observe exactly one record in the iPhone Inbox. Preserve the same `mutationId`, `taskId` and exact arguments for a network retry. Different IDs represent different operations; titles are not uniqueness keys. Do not invent conversation/message IDs or imply access to private ChatGPT history. The MCP `create_task` descriptor omits source references; protected and destructive changes continue through Next review.

## Local surfaces

- `POST /v2/mcp`: authenticated stateless Streamable HTTP, JSON responses, protocol 2025-03-26 or 2025-06-18. Valid initialized/cancelled notifications return 202 with no body. GET/SSE and sessions are unsupported (authenticated GET returns 405).
- `GET /v2/.well-known/oauth-protected-resource`: configured public resource and provider issuer; never derived from Host headers. The canonical deployed URL includes `/functions/v1/v2/`.
- `GET /v2/consent/{authorization_id}`: owner-only provider details and durable ten-minute nonce, bound to the owner, original owner session, workspace, verified client and redirect.
- `POST /v2/consent/{authorization_id}/approve`: frozen `CreateConnection` envelope. Explicit Next grant is staged, the provider is approved outside SQL, then nonce/connection/receipt/event commit atomically. Only this production route creates a connection. `POST /v2/connections` returns 405 in the production profile; old memory-consent helpers remain test fixtures only.
- `POST /v2/consent/{authorization_id}/deny`: `{ "consentNonce": "..." }`, permanently retires local consent before provider denial.

A timeout, process interruption or failed finalize after provider approval leaves consent approving/indeterminate and no new access. Do not retry provider approval automatically. Start a new authorization after checking provider consent state. A committed exact replay returns its original receipt without reissuing a provider code; reconnect if the redirect response was lost. A remembered-provider-consent redirect never creates or reactivates a Next grant. Revoked sessions/grants remain denied by the existing authoritative locks.

## Configuration to review before any hosted change

The server requires the existing database/cursor/issuer/native audience settings plus:

- `NEXT_MCP_RESOURCE_URL`: exact external HTTPS MCP URL; for this project `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp`.
- `NEXT_MCP_METADATA_URL`: exact external protected resource metadata URL.
- `NEXT_GATEWAY_ALLOWED_ORIGINS`: JSON array of exact HTTPS browser origins. Include `https://harshamatta.github.io`; server-to-server requests omit Origin. Unknown origins are denied, with no wildcard CORS or browser cookies.
- `NEXT_OAUTH_SITE_ORIGIN`: configured Supabase Site URL **origin** (provider consent endpoints require the matching Origin).
- `NEXT_SUPABASE_PUBLISHABLE_KEY`: publishable key only.
- `NEXT_OAUTH_ALLOWED_CLIENT_IDS`: JSON array containing only the dedicated preregistered ChatGPT OAuth client UUID.
- `NEXT_OAUTH_ALLOWED_REDIRECT_URIS`: JSON array of the exact callback copied from the actual ChatGPT connection screen. Do not guess callbacks or enable DCR.

Publish `docs/connect/config.json` from `config.example.json` with only the public project URL, publishable key, gateway URL and existing Pages base URL. The committed template contains placeholders. Register the exact app callback `https://harshamatta.github.io/projNext/auth/callback.html` and consent URL `https://harshamatta.github.io/projNext/connect/consent.html` in Supabase. Apple’s provider callback remains Supabase `/auth/v1/callback`, distinct from this app callback. Group web/native Apple identity so sign-in resolves the same existing Next account; do not merge by email. The static flow uses Supabase provider state and PKCE, strips callback codes immediately, persists no refresh token and expires tab-local access after at most ten minutes. Clear the tab on shared computers.

### Dedicated MCP audience hook

Native/owner tokens retain audience `authenticated`. MCP accepts **only** the exact configured resource URL; it does not accept native tokens as a fallback. Supabase Auth v2.197.0 accepts a `resource` request but does not propagate it into token audience. The additive `mcp_access_token_hook(jsonb)` changes only a trusted `claims.client_id` found in the admin-managed `oauth_client_audiences` table. The table starts empty and the hook is not activated by migration. It grants no Next capability.

After independent review and user approval, configure a dedicated client mapping and the Custom Access Token Hook using official Supabase setup. Test actual initial **and refreshed** JWT audiences, issuer, `client_id` and authoritative session binding; test native sign-in still produces `authenticated`. Never widen the MCP audience allowlist to make a setup failure pass. These hosted steps have not been run.

## Human connection and experiment (after reviewed deployment)

In current ChatGPT documentation the entry point is **Plugins → Add custom MCP server**; older interfaces may show developer mode/custom app controls. Account availability and UI must be observed. Use the exact hosted MCP URL and preregistered client credentials/PKCE flow supported by that screen. This packet does not assert the account is configured or that GPT Actions can complete the same flow.

Open the actual consent request, sign in with the same Apple identity as the iPhone, review the verified app and Inbox rights, and explicitly connect. Ask ChatGPT once to add the target title. Record the tool mutation/task IDs, receipt, canonical revision and user-observed iPhone count without tokens or personal content. Retry the identical request only when verifying transport replay. No title-only deduplication is promised.

Full NX-065 remains open until separately observed: two accounts and differently scoped grants; hosted expiry/refresh/logout and immediate revocation; provider-triggered runs with both native apps closed, correlated run/mutation/receipt/reopened revision; duplicate/missed/no-work handling; two independent proposals, stale review, owner correction protection and cross-client replay. Interactive success is not evidence of unattended execution.

## Rollout and rollback boundary

No deployment is authorized by this guide. Before later writes, obtain a fresh verified backup covering current Inbox data and compare exact applied migration history. Use a reviewed forward-upgrade bundle; the historical fresh-install profile is unsuitable for an existing project. Do not recreate roles, replace old migration bytes, reset the database or remove user records.

If rolling back, revoke/disable the dedicated OAuth client and its Next grant **before** disabling the hook or restoring an older gateway: the old MCP gateway accepted `authenticated` tokens. Disabling only the hook does not revoke access. Preserve data, receipts and recovery artifacts. Restore provider/hook/function configuration only through the separately approved rollback packet.

## Sources read November 18, 2026

- [Supabase MCP authentication](https://supabase.com/docs/guides/auth/oauth-server/mcp-authentication)
- [Supabase OAuth server and consent](https://supabase.com/docs/guides/auth/oauth-server/getting-started)
- [Supabase custom access token hook](https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook)
- [Pinned provider authorization routes and response shape](https://github.com/supabase/auth/blob/v2.197.0/internal/api/oauthserver/authorize.go)
- [Pinned token audience generation](https://github.com/supabase/auth/blob/v2.197.0/internal/tokens/service.go)
- [MCP Streamable HTTP](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports)

`openapi.yaml` describes the implemented MCP diagnostic HTTP operation only; it is not a verified GPT Actions integration.
