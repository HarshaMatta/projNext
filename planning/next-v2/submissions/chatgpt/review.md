# ChatGPT directory review package

## Route and package verification

Official OpenAI Apps/Plugins documentation (`https://developers.openai.com/plugins/deploy/submission` and `/plugins/build/plugins`; `/apps-sdk/deploy/submission` redirects there) specifies that remote HTTP MCP connectors submit via [OpenAI Platform → Plugins](https://platform.openai.com/plugins) → **Upload new or existing plugin** → **With MCP**, packaged as a portable ZIP containing root `plugin.json`, root `mcp.json`, and referenced `assets/...` (`./assets/next.png`, verified 1024×1024 PNG).

Schema validation findings against `agent-plugins.org` 1.0.0 (`uv run --no-project --with jsonschema`, `jsonschema.Draft202012Validator`):

- `plugin.json` passes `https://agent-plugins.org/schemas/1.0.0/plugin.schema.json` cleanly, including top-level `author` (required by OpenAI validation alongside `interface.developerName` to avoid `plugin_developer_missing`) and `extensions.com.openai.{interface,review,publication}`. `review.demo_recording_url` stays omitted until the synthetic walkthrough video is recorded.
- `mcp.json` includes OpenAI's documented `extensions.com.openai.auth` block (`https://developers.openai.com/plugins/build/plugins#configure-mcp-authentication`), which does not accept strict `https://agent-plugins.org/schemas/1.0.0/mcp.schema.json` validation directly because that upstream 1.0.0 `streamableHttpServer` schema sets `"additionalProperties": false` (`type`, `url`, `headers` only) without `extensions`. Validating `mcp.json` structurally (keeping only `$schema`, `type`, `url` for schema check) passes `mcp.schema.json`, while the `extensions.com.openai.auth` keys are checked explicitly against OpenAI's reference.

## Upload and OAuth client requirements

Private draft created in OpenAI Platform on November 26, 2026 under verified individual developer `Harsha Matta` (`Personal` org `org-YgqwlMNkeGZa9kDFweenG6wZ`):

- **Draft URL**: `https://platform.openai.com/plugins/manage/plugin_asdk_app_6b08d45ca7b8819184245d8399ce3529?tab=details&version=appsub_6b08d45ca7b881918cdb027810ee3fff`
- **IDs & status**: Plugin `plugin_asdk_app_6b08d45ca7b8819184245d8399ce3529` · Version `1.0.0 · Draft` (`appsub_6b08d45ca7b881918cdb027810ee3fff`) · `MCP configuration: Configuration incomplete` · `Review status: Not submitted` · `Publication: Not published`
- **ZIP upload result**: `Next-ChatGPT-draft.zip` uploaded cleanly with zero package ingestion errors and imported `Next`, `Manage your Next Inbox`, `Harsha Matta`, `next-inbox`, `Productivity`, policy URLs, five positive cases, and three negative cases.
- **Automated findings (`Metadata & Skills`)**:
  - `Make sure your privacy policy website is accessible.` (Connect policy pages in PR #114 still return HTTP 404 until merged to `main`.)
  - `Incomplete review information` (`Required information missing in Reviewer credentials, Supporting content.` — add synthetic reviewer credentials and `demo_recording_url` privately in the portal before submitting.)
  - Info notice: `We couldn’t complete the check of your plugin’s name and description. Feel free to submit for additional review.`
- **Domain verification (`MCPs` → `Connect MCP server` drawer)**:
  - Required challenge URL: `https://qccanuremdtywpaelcwm.supabase.co/.well-known/openai-apps-challenge` (currently HTTP 404; drawer allows setting a custom `Challenge Base URL`: *"Use an HTTPS origin on the MCP hostname or a parent hostname. Paths are ignored."*)
  - Verification token: `YC88IKBlcZEszrkKjncSQnYViJcfeA1Yj2Nv39jmF8k`
  - **Connect** stays disabled in the portal until domain verification completes.

The hosted endpoint `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp` serves RFC 9728 protected-resource metadata and returns HTTP 401 with `WWW-Authenticate` on unauthenticated calls. Supabase Auth OAuth discovery (`/auth/v1/.well-known/oauth-authorization-server`) advertises PKCE `S256` without dynamic client registration (`registration_endpoint`), CIMD, or RFC 9207 `iss`. Before running **Connect** once domain verification passes, update `mcp.json` with `"client": { "mode": "provided", "clientId": "<directory-client-id>", "tokenEndpointAuthMethod": "<method>" }` using the dedicated directory OAuth client (not yet created in this handoff; preserve existing pilot clients), upload a new ZIP version, inspect saved **MCPs** settings, register the portal callback URL, and place any client secret only in OpenAI's secure portal field (never inside `mcp.json`).

## Reviewer instructions

Use the dedicated seeded Next workspace (`tools/seed_next_reviewer.py`, prepared in NX-078 PR #116) and enter reviewer sign-in instructions only in the private portal Review form (OpenAI rejects `test_credentials` and `reviewer_instructions` inside the ZIP). Connect the plugin using the isolated reviewer email/password path on `docs/connect/consent.html?reviewer=1`, approve **Inbox** access, execute the positive and negative prompts imported from `plugin.json` (covering all 7 tools including owner-reviewed deletion proposals, `attach_source`, and `record_sync_result`), verify one truthful native Next Inbox create/rename round-trip, and link the accessible synthetic walkthrough video URL (`Supporting content` / `demo_recording_url`) before final submission.

Seed open tasks in the test account including `Sample: draft weekly update`, `Sample: completed review task` (completed), two separate `Sample: follow up` tasks (to exercise ambiguity handling), and a second isolated account with `Sample: isolated second account task`. Protected changes and deletion calls return `proposed_for_review` (`EffectPlan`/`Proposal`) requiring explicit owner confirmation inside Next.

## Exposed MCP tools and annotation justifications

The ChatGPT endpoint preserves all seven working tools from `MCP_TOOLS` (`supabase/functions/_shared/mcp.ts`). Both `plugin.json` and the Connect legal/technical documentation accurately describe all seven capabilities (`list_tasks`, `get_task`, `create_task`, `update_task`, `delete_task`, `attach_source`, `record_sync_result`). Each descriptor carries server-set hints (`readOnlyHint`, `destructiveHint`, `idempotentHint`, `openWorldHint`), though runtime grants and Next's mutation/proposal engine remain authoritative:

- `list_tasks` (`readOnlyHint: true`, `destructiveHint: false`, `idempotentHint: true`, `openWorldHint: false`): Lists tasks within approved scope (`projectId` or Inbox, `status`, `limit` 1–50). Read-only; no state mutation or external network calls.
- `get_task` (`readOnlyHint: true`, `destructiveHint: false`, `idempotentHint: true`, `openWorldHint: false`): Retrieves one task and linked `source_refs` by `taskId` within approved scope. Read-only.
- `create_task` (`readOnlyHint: false`, `destructiveHint: false`, `idempotentHint: true`, `openWorldHint: false`): Creates a new task in approved scope using client-supplied `mutationId` and `taskId` with `mutation_receipts` deduplication so transport retries are idempotent; does not alter or delete existing tasks.
- `update_task` (`readOnlyHint: false`, `destructiveHint: true`, `idempotentHint: true`, `openWorldHint: false`): Modifies fields (`title`, `status`, `projectId`, `scheduledDate`, `priority`, `notes`) on an existing task guarded by `mutationId` and optimistic `expectedRevision`; conservatively marked `destructiveHint: true` because it overwrites existing task state.
- `delete_task` (`readOnlyHint: false`, `destructiveHint: true`, `idempotentHint: true`, `openWorldHint: false`): Creates an `EffectPlan`/`Proposal` requiring explicit owner confirmation inside Next rather than committing immediate deletion; conservatively marked `destructiveHint: true` and idempotent via `mutationId` + `expectedRevision`.
- `attach_source` (`readOnlyHint: false`, `destructiveHint: false`, `idempotentHint: false`, `openWorldHint: false`): Attaches or updates an external `source_refs` link (`provider`, `containerId`, `itemId`, `url`) on an approved task without altering external systems or deleting task content. (`idempotentHint` is currently `false` in `mcp.ts`.)
- `record_sync_result` (`readOnlyHint: false`, `destructiveHint: false`, `idempotentHint: true`, `openWorldHint: false`): Records run execution metadata (`runId`, `occurrenceKey`, `status`, optional `receiptIds`/`effectPlanId`/`errorCode`/`sourceHealth`) idempotently for assistant sync bookkeeping.

Re-upload updated `Next-ChatGPT-draft.zip` via **Upload new version** on the existing draft (`plugin_asdk_app_6b08d45ca7b8819184245d8399ce3529`) only once `mcp.json` adds `"client": { "mode": "provided", ... }` and the controlled-domain MCP URL (NX-077 PR #115) is deployed.

## Approval behavior

Select **Submit for review** only after public `connect/{privacy,terms,support}` URLs are live (PR #114), the controlled-domain challenge (PR #115) and OAuth client callback are verified, automated Metadata/MCP scans pass, independent reviewer credentials (PR #116) and `demo_recording_url` are populated, and the publisher accepts OpenAI's policy attestations. Approval unlocks a separate **Publish plugin** action.

[OpenAI submission guide](https://developers.openai.com/plugins/deploy/submission) · [Remote MCP review requirements](https://developers.openai.com/plugins/deploy/app-review)
