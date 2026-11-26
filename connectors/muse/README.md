# Meta Muse → Next Inbox Connector (NX-032 / Muse Preview)

Status: **local backend implementation tested; hosted M2 configured; M3, M4, and M5 live acceptance checks pending**

This connector defines the integration between Consumer Meta Muse (`muse.ai`) and Next V2's shared task gateway. It reuses Next's shared MCP gateway, durable OAuth 2.1 consent, and task mutation pipeline.

## Overview & Architecture

Consumer Meta Muse is Meta's flagship personal AI assistant platform operating on user-specific cloud VMs. Integrations on the Meta Muse Connector Platform use Model Context Protocol (MCP) Streamable HTTP with JSON-RPC 2.0.

- **Primary Endpoint**: `POST /v2/mcp` (Stateless Streamable HTTP, protocol `2025-03-26` / `2025-06-18`)
- **Protected Resource Metadata**: `GET /v2/.well-known/oauth-protected-resource`
- **Authentication**: OAuth 2.1 Authorization Code grant with PKCE (S256). Token audience strictly verified as the MCP resource URL (`https://<project-ref>.supabase.co/functions/v1/v2/mcp`).
- **Dynamic Client Registration**: Disabled in Next gateway. Unrestricted dynamic registration is forbidden; client bindings require explicit allowlisting in `NEXT_OAUTH_CLIENTS`.

## Sentinel Tool Classification

Tools exposed to Meta Muse conform to the Meta Sentinel Permission Framework:

| Tool | Category | Permission Policy | Notes |
|---|---|---|---|
| `list_tasks` | `read` | Read-only | Lists tasks in the user's Next Inbox with current revisions and status. |
| `get_task` | `read` | Read-only | Retrieves single task by `taskId`. Tasks outside Inbox return `403 forbidden`. |
| `create_task` | `ordinary_write` | Persistent write eligible | Creates a new task in Inbox. Idempotent on retry with same `mutationId`. |
| `update_task` | `ordinary_write` | Persistent write eligible | Renames an Inbox task. Concurrency check via `expectedRevision`. Protected titles require owner approval in Next. |
| `delete_task` | `sensitive_write` | Mandatory per-call approval | Connectors submit an `EffectPlan` and `Proposal` for owner review. Direct deletion restricted to owner. |

## Callback URLs & Client Registration Status

- **Authoritative Agent Callback**: `https://agent.meta.ai/api/hatch/oauth/callback`
  Meta's consumer AI agent platform (`agent.meta.ai`, codenamed Hatch / Muse) uses this standard redirect endpoint for the authorization code flow with PKCE (S256).
- **Preregistered Client Configuration**:
  ```json
  {
    "clientId": "<PREREGISTERED_MUSE_CLIENT_UUID>",
    "provider": "muse",
    "displayName": "Muse",
    "redirectUris": [
      "https://agent.meta.ai/api/hatch/oauth/callback"
    ],
    "enabled": true
  }
  ```
- **Live Verification Status**: While the callback endpoint is documented across Meta's agent integrations, live authorization and end-to-end task synchronization into the native Next client must be observed in the live setup flow.

## Idempotency and Revision Safety

All write operations (`create_task`, `update_task`) require:
1. `mutationId`: Client-generated UUID. Replaying the identical `mutationId` returns the original cached `MutationReceipt` without creating duplicate tasks or advancing revisions.
2. `taskId`: Task identifier.
3. `expectedRevision`: Enforces optimistic concurrency on updates; conflicts return structured `revision_conflict`.

## Second-User Onboarding (M5 — Documented, Live Second-User Test Pending)

Any second Next user can connect their own Meta Muse account to their own isolated Next Inbox workspace without access to owner credentials or administrative secrets. *(This workflow is documented for M5; end-to-end second-user testing remains open until M3/M4 pass and a second-user verification run completes.)*

### Public Connection Parameters

- **MCP Server URL**: `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp`
- **Protected Resource Metadata**: `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/.well-known/oauth-protected-resource`
- **OAuth Client ID (public, PKCE `S256`, `token_endpoint_auth_method: none`)**: `dad3229c-e1d0-4307-8a39-f1ad0356de52`
- **OAuth Client Secret**: None (leave empty)
- **Registered Callback URL**: `https://agent.meta.ai/api/hatch/oauth/callback`
- **Access Management Page**: `https://harshamatta.github.io/projNext/connect/manage.html`

### Onboarding Steps

1. **Initialize Next account & workspace:** Open the native Next macOS or iOS app and sign in with the user's own Apple ID (`com.matta.Next`). Confirm the user's own Inbox workspace loads cleanly.
2. **Add Next Inbox in Meta Muse (`https://muse.ai/`):** Configure or open the custom MCP connector using the MCP Server URL and public OAuth Client ID above (`dad3229c-e1d0-4307-8a39-f1ad0356de52`, no client secret).
3. **Approve Inbox-only consent:** Click **Connect** in Muse. When redirected to `consent.html`, click **Sign in with Apple** using the *same* Apple ID used in the native Next app.
4. **Verify consent details before approving:** Confirm the page displays client **Muse**, return origin `https://agent.meta.ai`, and Inbox-only permissions (`list_tasks`, `get_task`, `create_task`, `update_task`; projects excluded). Check the confirmation box and click **Connect Muse**.
5. **Verify workspace isolation & sync:**
   - Ask Muse to list Inbox tasks (`list_tasks`); confirm only that user's own Inbox tasks appear.
   - Ask Muse to create and rename a test Inbox task (`create_task`, `update_task`); confirm the task appears and updates in that user's native Next app.
   - Confirm `delete_task` and non-Inbox project tasks remain unavailable/denied.
6. **Revoke & reconnect cleanly:**
   - Open `https://harshamatta.github.io/projNext/connect/manage.html`, sign in with Apple if prompted, and click **Revoke Muse access**. This revokes the active Next connection and clears the remembered OAuth grant in Supabase Auth.
   - Unlink Next inside Muse if Muse still shows a prior connection, then click **Connect** in Muse again—Next will prompt for explicit approval instead of returning `409 consent_restart_required`.
