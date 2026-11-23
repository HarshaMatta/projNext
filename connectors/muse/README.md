# Meta Muse → Next Inbox Connector (NX-032 / Muse Preview)

Status: **local backend implementation tested; live Muse connection pending**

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
