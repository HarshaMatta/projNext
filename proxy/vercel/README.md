# Next Connect Controlled-Domain Proxy (`NX-077`)

This zero-cost proxy hosts root `.well-known` ownership challenges and forwards Next V2 MCP + RFC 9728 protected-resource requests to the hosted Supabase Edge Function without requiring a paid Supabase Pro custom-domain add-on.

## Deployment Routes

- `GET /.well-known/openai-apps-challenge` → `200 text/plain` containing `OPENAI_APPS_CHALLENGE_TOKEN` (no redirects; returns `404` when unset)
- `GET /.well-known/google-connected-apps` → `200 application/json` containing `{"verification_tokens": [...]}` parsed from `GOOGLE_CONNECTED_APPS_TOKENS` (no redirects; returns `404` when unset)
- `GET /.well-known/oauth-protected-resource` (and subpaths) → forwards to `${NEXT_UPSTREAM_GATEWAY_ORIGIN}/functions/v1/v2/.well-known/oauth-protected-resource`
- `/functions/v1/v2/mcp` & `/v2/mcp` → forwards `POST`, `GET`, and `OPTIONS` cleanly to `${NEXT_UPSTREAM_GATEWAY_ORIGIN}/functions/v1/v2/mcp`, preserving `401`, `WWW-Authenticate`, `MCP-Protocol-Version`, and `Origin` (non-MCP REST paths are rejected with `404` on the proxy domain)

## Required Environment Variables

### Vercel (`proxy/vercel` root directory)
- `NEXT_UPSTREAM_GATEWAY_ORIGIN`: `https://qccanuremdtywpaelcwm.supabase.co`
- `OPENAI_APPS_CHALLENGE_TOKEN`: exact OpenAI challenge string (`YC88IKBlcZEszrkKjncSQnYViJcfeA1Yj2Nv39jmF8k`)
- `GOOGLE_CONNECTED_APPS_TOKENS`: Google verification token JSON array or comma-separated token(s) once issued in Connected Console

### Supabase Edge Function `v2` transition compatibility
When switching `NEXT_MCP_RESOURCE_URL` and `NEXT_MCP_METADATA_URL` to the controlled proxy hostname:
- `NEXT_MCP_RESOURCE_URL=https://<controlled-host>/functions/v1/v2/mcp`
- `NEXT_MCP_METADATA_URL=https://<controlled-host>/functions/v1/v2/.well-known/oauth-protected-resource`
- `NEXT_MCP_LEGACY_RESOURCE_URLS=["https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp"]`
- Keep `NEXT_AUTH_ISSUER=https://qccanuremdtywpaelcwm.supabase.co/auth/v1` unchanged (`oauth_client_audiences` accepts any `https://.../v2/mcp` audience without a schema migration).

## Purchase & Verification Caveat

Importing `proxy/vercel` on your existing GitHub-linked Vercel Hobby account (`vercel[bot]`, `$0`) is the zero-cost path. If OpenAI or Google rejects a shared `*.vercel.app` domain during live domain verification, attaching a privately owned custom domain (purchase requires explicit owner approval) to this same proxy resolves it without code changes.
