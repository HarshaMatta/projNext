# Directory Submission Handoff

## Baseline & Worktrees

- **`origin/main` baseline**: `ae83ff63e9158f083173534559c83af3059acf5e` (`ae83ff6`, PR #113, `NX-092` accepted; hosted Supabase `v2` gateway v8 enforcing `Inbox`-only grants for `gemini` and `muse`).
- **Directory submissions handoff worktree**: `/Users/harsha/Harsha/Code/projNext-directory-handoff` on branch `gemini/next-directory-submissions` (tracker claim `HarshaMatta:antigravity-dir-20261126` on `NX-076`; released prior paused Codex claim via `336b4b8`, claimed `6042cf7`, started `c2707b6`).
- **Privacy / Terms / Support PR worktree**: `/Users/harsha/Harsha/Code/projNext-nx083-policies` on branch `gemini/nx-083-connect-policies` (tracker owner `HarshaMatta:antigravity-nx083-20261126` on `NX-083`, moved to `in_review` via `0c43dedcaa007ab7d0b183573952b692afe32f91`).
  - Docs commit: `fd8e108e3a69442d6dc92249c3261a4977c66b5e`
  - Evidence commit: `99a91913b21bb9ee0793a623e530a9ea999d6129`
  - Reviewable PR: https://github.com/HarshaMatta/projNext/pull/114
- **Prior Codex directories preserved untouched**: `/Users/harsha/.codex/worktrees/next-directory-submissions/projNext` (`codex/next-directory-submissions`), `/Users/harsha/.codex/worktrees/next-connector-policies/projNext`, and `/Users/harsha/.codex/worktrees/nx079-muse-pilot/projNext` (`6262867`).
- **Scratch archive**: `/private/tmp/next-directory-submissions-20261126/` (synced updated `Next-ChatGPT-draft.zip`, `chatgpt/{plugin.json,review.md}`, `HANDOFF.md`; preserves `gemini/Next-512.png`, `muse/Next-512.png`, `muse/listing.md`, `muse/support-draft.md`).

## 1. ChatGPT (`platform.openai.com/plugins`)

- **Verified submission route & format**: Official OpenAI docs (`https://developers.openai.com/plugins/deploy/submission` and `/plugins/build/plugins`; `/apps-sdk/deploy/submission` redirects there) confirm remote HTTP MCP connections submit via [OpenAI Platform → Plugins](https://platform.openai.com/plugins) → **Upload new or existing plugin** → **With MCP** as a ZIP (`plugin.json` + `mcp.json` + `assets/next.png`).
- **Package & schema validation completed**:
  - Updated `chatgpt/plugin.json` to add top-level `"author"` (`Harsha Matta`, `harsha.v.matta@gmail.com`, `https://harshamatta.github.io/projNext/`) to prevent `plugin_developer_missing`, plus `review.commerce_description`.
  - Updated `chatgpt/review.md` with route/schema verification, domain-challenge & OAuth `provided`-client requirements, and per-tool annotation justifications for all 7 `MCP_TOOLS` (`list_tasks`, `get_task`, `create_task`, `update_task`, `delete_task`, `attach_source`, `record_sync_result`), flagging the scope mismatch with Inbox-only listing copy.
  - Rebuilt `/private/tmp/next-directory-submissions-20261126/Next-ChatGPT-draft.zip` (`plugin.json`, `mcp.json`, `assets/next.png` verified 1024×1024 PNG matching `docs/assets/app-icon.png`). Verified `plugin.json` passes `https://agent-plugins.org/schemas/1.0.0/plugin.schema.json` strictly (`uv run --no-project --with jsonschema`) and stripped `mcp.json` passes `mcp.schema.json` strictly while `mcp.json`'s OpenAI-documented `extensions.com.openai.auth` triggers the expected `additionalProperties: false` mismatch against upstream `agent-plugins.org` `1.0.0`.
- **Portal state**: Individual developer verification is now **Verified** on OpenAI (`Personal` org `org-YgqwlMNkeGZa9kDFweenG6wZ`, `Developer: Harsha Matta`), and **`Next-ChatGPT-draft.zip` uploaded cleanly with zero package errors**, creating private draft `plugin_asdk_app_6b08d45ca7b8819184245d8399ce3529` (version `1.0.0 · Draft` `appsub_6b08d45ca7b881918cdb027810ee3fff`, `Not submitted`, `Not published`):
  - Draft URL: `https://platform.openai.com/plugins/manage/plugin_asdk_app_6b08d45ca7b8819184245d8399ce3529?tab=details&version=appsub_6b08d45ca7b881918cdb027810ee3fff`
  - **`Metadata & Skills` findings**: `Make sure your privacy policy website is accessible.` (PR #114 still unmerged); `Incomplete review information` (`Required information missing in Reviewer credentials, Supporting content.`); non-blocking note `We couldn’t complete the check of your plugin’s name and description. Feel free to submit for additional review.`
  - **`MCPs` & `Connect MCP server` state** (inspected read-only without clicking Connect/Verify): MCP key `next`, URL `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp`, Auth `OAuth` (`baseScopes: ["openid"]`), `Domain not verified`. Drawer displays challenge URL `https://qccanuremdtywpaelcwm.supabase.co/.well-known/openai-apps-challenge` with token **`YC88IKBlcZEszrkKjncSQnYViJcfeA1Yj2Nv39jmF8k`** (`Challenge Base URL` must be an HTTPS origin on the MCP hostname or a parent hostname). **Connect** stays disabled until domain verification passes, and no static OAuth callback URL is shown prior to connection.
- **Exact blockers**:
  1. Live public policy URLs (PR #114 must merge to `main` so `/projNext/connect/{privacy,terms,support}/` stop returning 404).
  2. Domain verification at `https://qccanuremdtywpaelcwm.supabase.co/.well-known/openai-apps-challenge` for token `YC88IKBlcZEszrkKjncSQnYViJcfeA1Yj2Nv39jmF8k` (currently HTTP 404; managed `*.supabase.co` origin cannot serve arbitrary root `.well-known` files without a custom domain / reverse proxy on the MCP hostname or parent hostname).
  3. Dedicated directory `provided` OAuth client ID in `mcp.json` (plus new ZIP version uploaded **before** connecting MCP), portal callback URL registration after domain verification unlocks Connect, synthetic **Reviewer credentials**, **Supporting content** (`demo_recording_url`), decision on 7 `MCP_TOOLS` vs 4 Inbox tools, and owner consent for attestations / `Submit for review`.

## 2. Gemini (`connected.google.com/console`)

- **Prepared artifacts**:
  - `planning/next-v2/submissions/gemini/listing.md` (18-word description, 3 capabilities, 3 prompts starting `@Next` ×2 + natural ×1, `Next` 512×512 PNG at `/private/tmp/next-directory-submissions-20261126/gemini/Next-512.png`, 4-tool spec, 8-step reviewer runbook).
  - `planning/next-v2/submissions/gemini/console-verification.md` (verified Connected Console prerequisites, Play Developer / preview waitlist state, domain file format, OAuth `Pre-registered` fallback, and 6 app-specific redirect URI pattern).
- **Portal state**:
  - Signed in as Google Account `harsha.v.matta@gmail.com` (confirmed on `play.google.com/console/signup` and `connected.google.com/console/help/?apply`).
  - `play.google.com/console` opens `Creating a developer account` (no existing Google Play Developer account on `harsha.v.matta@gmail.com`).
  - `https://connected.google.com/console` redirects while signed in to `https://connected.google.com/console/signup` rendering an in-app 404 (`Page not found`, `Go to Play Console`); no `Next` draft is accessible yet.
  - `https://connected.google.com/console/help/?apply` (`agent-tab-4`) is **pre-filled and left unsent** with `Next (Harsha Matta)`, `Fewer than 100`, `Fewer than 1M`, `USA`, `Productivity`, `Server-Side MCP`, `Gemini app`, `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp`, `Public`, `MCP only (text only)`, `Within 2-4 weeks`, `No` (no live MCP yet), and `Read-only scope requests` / `Write scope requests` / `OAuth 2.1` checked; **`Published privacy policy`** and **`Alignment with the Connected App Platform policy`** remain **unchecked** and **`Submit` was not clicked**.
- **Exact blockers**:
  1. Account eligibility & preview access: `harsha.v.matta@gmail.com` lacks Connected Apps preview access / Play Developer account; `/console` routes to `/console/signup` (404), and `/console/help/?apply` requires publisher approval to submit the waitlist form (and/or switching to a Google account that holds Play Console / Connected Console access).
  2. Live public policy URLs (merge PR #114).
  3. Domain verification challenge file hosted directly with HTTP 200 (no redirects) at `https://qccanuremdtywpaelcwm.supabase.co/.well-known/google-connected-apps` (currently HTTP 404; custom domain/proxy consideration matches OpenAI).
  4. Creating the Connected App draft once enrolled to obtain and register the 6 exact `https://oauth-redirect.googleusercontent.com/{r,a}/<app-id>-...` callback URLs on a `Pre-registered` OAuth client (with optional custom auth/token URL overrides pointing to `/auth/v1`), plus seeded tester `@gmail.com` account and synthetic credentials.

## 3. Privacy, Terms, Support, and Technical Docs (`NX-083`)

- **Completed work**: Created `docs/connect/{privacy,terms,support,technical}/index.html`, `docs/terms/index.html`, and `planning/next-v2/evidence/NX-083.md`; added Next Connect cross-links to `docs/privacy/index.html` and `docs/support/index.html` without removing V1 App Store Markdown copy; verified HTML tags/refs and desktop + 320px browser layouts cleanly on commit `fd8e108` (`NX-083` PR #114).
- **Exact blocker**: PR #114 awaits review and merge into `main` (and GitHub Pages build) before live URLs (`https://harshamatta.github.io/projNext/connect/{privacy,terms,support,technical}/` and `/projNext/terms/`) resolve with HTTP 200 (all currently return HTTP 404).

## 4. Muse (`platform.muse.ai/submission`)

- **Portal state preserved untouched**: Form remains at **Review** with the 3 policy attestations **unchecked** (not submitted, not published, no reconnect attempts repeated; do not submit until `NX-079` and `NX-083` blockers clear).
- **Prepared artifacts**: `planning/next-v2/submissions/muse/listing.md`, `/private/tmp/next-directory-submissions-20261126/muse/Next-512.png`, and `planning/next-v2/submissions/muse/support-draft.md` (derived from `codex/nx079-muse-pilot` `6262867`).
- **Exact blockers**:
  1. `NX-079` connector runtime bug: hosted Muse `custom.next` fails `tools/list` with `missing access_token surrogate for credential custom.next` (unsent support inquiry drafted in `muse/support-draft.md` awaiting owner approval to send).
  2. PR #114 merge required so Muse's filled `API or MCP documentation` URL (`https://harshamatta.github.io/projNext/connect/technical/`) returns HTTP 200 instead of 404.
  3. Privacy & data questionnaire items still require owner policy/retention answers and explicit acceptance of Muse's 3 Review attestations before any submission.
