# Next V2 — ChatGPT Custom Action & Assistant Connector

This directory contains the production OpenAPI 3.1 schema and setup instructions for connecting **OpenAI ChatGPT** (Custom GPTs and OpenAI Actions) to Next V2.

---

## 1. Overview

The ChatGPT connector integrates personal AI assistance with the Next V2 task database using either:
1. **Direct Action Endpoints** (`/v2/tasks`): Clean RESTful actions with optimistic concurrency checks and mutation receipts.
2. **Model Context Protocol Gateway** (`/v2/mcp`): JSON-RPC 2.0 endpoint supporting `tools/list` and `tools/call`.

All requests are strictly confined to the user's granted project scope and authenticated via OAuth 2.0 Bearer tokens.

---

## 2. Setting Up in ChatGPT Custom GPT

### Step 1: Create a Custom GPT
1. In ChatGPT, navigate to **Explore GPTs** -> **+ Create**.
2. Go to the **Configure** tab.
3. Set Name to `Next Assistant` and Description to `Personal task manager and project tracker`.
4. In Instructions, provide:
   ```markdown
   You are an assistant connected to Next V2.
   Always check existing tasks using listTasks before creating duplicates.
   When capturing tasks from user conversation, always attach the conversation or message ID as a source reference.
   Never delete tasks without explicit confirmation from the user.
   ```

### Step 2: Add Actions
1. Under **Actions**, click **Create new action**.
2. Click **Import from URL** or paste the raw contents of [`openapi.yaml`](file:///Users/harsha/Harsha/Code/projNext-gemini-nx004/connectors/chatgpt/openapi.yaml).
3. The endpoints (`listTasks`, `createTask`, `getTask`, `updateTask`, `deleteTask`, `executeMcpJsonRpc`) will be automatically detected.

### Step 3: Configure Authentication
1. Under **Authentication**, select **OAuth**.
2. **Client ID**: Your registered OAuth Client ID for ChatGPT.
3. **Client Secret**: Registered client secret (or leave empty if using public PKCE).
4. **Authorization URL**: `https://<YOUR_SUPABASE_PROJECT>.supabase.co/auth/v1/authorize`
5. **Token URL**: `https://<YOUR_SUPABASE_PROJECT>.supabase.co/auth/v1/token`
6. **Scope**: `read routine_write`
7. **Token Exchange Method**: Default (POST request with Basic auth or request body).

---

## 3. Idempotency & Deduplication Guidelines

- **Mutation IDs**: Every write action (`createTask`, `updateTask`, `deleteTask`) requires a unique `mutationId` (UUID v4).
  - If a network error or timeout occurs, ChatGPT retries with the **same** `mutationId`.
  - Next V2 will return the cached `MutationReceipt` without creating duplicate tasks or duplicate sequence allocations.
- **Source References**: When creating tasks from conversation topics:
  - Populate `sourceRef.provider` with `"chatgpt"`.
  - Populate `sourceRef.containerId` with the conversation ID.
  - Populate `sourceRef.itemId` with the message ID.
- **Revision Safety**: Updates require `expectedRevision`. If the user edited the task in the native app in the meantime, Next V2 returns `409 Conflict`, prompting the assistant to re-fetch the latest state before reapplying changes.

---

## 4. Privacy & Boundary Rules

- **Zero Data Leakage**: No authentication tokens or secret credentials are ever printed in logs or sent to third-party trackers.
- **Scope Confined**: Assistant cannot read or write tasks outside the specific projects granted during initial authorization consent.
