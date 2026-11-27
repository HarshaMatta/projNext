# Directory Submission Handoff

## Baseline, Worktrees, and Open PRs

- **`origin/main` baseline**: `ae83ff63e9158f083173534559c83af3059acf5e` (PR #113 / `NX-092`).
- **Directory submissions handoff (`NX-076`)**: `/Users/harsha/Harsha/Code/projNext-directory-handoff` on `gemini/next-directory-submissions` (`HarshaMatta:antigravity-dir-20261126`, `in_progress`).
- **Connect policies & technical docs (`NX-083`)**: `/Users/harsha/Harsha/Code/projNext-nx083-policies` on `gemini/nx-083-connect-policies` — [PR #114](https://github.com/HarshaMatta/projNext/pull/114) (`in_review`, head `f3d8824`). Reviewed and updated for 7-tool ChatGPT copy, signing-out vs. revocation semantics, and `.legal-links` footers on `consent.html` / `manage.html`.
- **Controlled-domain proxy & transition compatibility (`NX-077`)**: `/Users/harsha/Harsha/Code/projNext-nx077-domain` on `gemini/nx-077-domain-proxy` — [PR #115](https://github.com/HarshaMatta/projNext/pull/115) (`in_review`, code `aab6e983d5571481c28bb1b5b4c6ef73c6c8fe1c`, evidence `4640469`). Reuses existing zero-cost Vercel Hobby integration (`vercel[bot]`, `$0`) rather than paid Supabase Pro custom domains or unapproved domain purchases, and preserves legacy Supabase resource audiences during cutover (`NEXT_MCP_LEGACY_RESOURCE_URLS`).
- **Isolated reviewer access & seeding (`NX-078`)**: `/Users/harsha/Harsha/Code/projNext-nx078-reviewer` on `gemini/nx-078-reviewer-access` — [PR #116](https://github.com/HarshaMatta/projNext/pull/116) (head `aa847d57715f3b1d323a9088f904e0b07980c8fa`, `NX-078` stays `planned` / `waiting: NX-076` until `NX-076` is accepted). Adds email/password reviewer sign-in (`consent.html`, `manage.html`, `client.js`, `auth-ui.js`), `chatgpt` revocation support in `manage.html`, `tools/seed_next_reviewer.py`, and `planning/next-v2/submissions/reviewer-access.md` (with zero hardcoded credentials).
- **Prior Codex worktrees preserved untouched**: `/Users/harsha/.codex/worktrees/next-directory-submissions/projNext`, `/Users/harsha/.codex/worktrees/next-connector-policies/projNext`, `/Users/harsha/.codex/worktrees/nx079-muse-pilot/projNext` (`6262867`).
- **Scratch archive**: `/private/tmp/next-directory-submissions-20261126/` (synced `Next-ChatGPT-draft.zip`, `chatgpt/{plugin.json,review.md}`, `gemini/console-verification.md`, `HANDOFF.md`; retains `gemini/Next-512.png` and `muse/Next-512.png`).

## 1. ChatGPT (`platform.openai.com/plugins`)

- **Portal draft**: Private draft `plugin_asdk_app_6b08d45ca7b8819184245d8399ce3529` (version `1.0.0 · Draft` `appsub_6b08d45ca7b881918cdb027810ee3fff`, verified individual developer `Harsha Matta` on `Personal` org `org-YgqwlMNkeGZa9kDFweenG6wZ`, `Not submitted`, `Not published`).
- **7-tool listing alignment**: Preserved all 7 `MCP_TOOLS` (`list_tasks`, `get_task`, `create_task`, `update_task`, `delete_task`, `attach_source`, `record_sync_result`) and updated `chatgpt/plugin.json`, `chatgpt/review.md`, and rebuilt `/private/tmp/next-directory-submissions-20261126/Next-ChatGPT-draft.zip` (`plugin.json` passes `agent-plugins.org` `1.0.0/plugin.schema.json`; portable `mcp.json` passes `mcp.schema.json`). Reuse the existing uploaded draft via **Upload new version** once `mcp.json` includes `"client": { "mode": "provided", ... }` and the controlled domain is ready.
- **Remaining portal items**:
  1. Merge PR #114 (`connect/{privacy,terms,support}` live 200).
  2. Merge/deploy PR #115 (`proxy/vercel` on Vercel `$0` + `OPENAI_APPS_CHALLENGE_TOKEN=YC88IKBlcZEszrkKjncSQnYViJcfeA1Yj2Nv39jmF8k`) and verify domain (fallback to custom domain purchase only with explicit approval if shared `*.vercel.app` is rejected by OpenAI).
  3. Merge PR #116, create synthetic reviewer accounts A/B in Supabase Auth, run `tools/seed_next_reviewer.py setup`, create dedicated ChatGPT `provided` OAuth client + re-upload ZIP, capture callback URL after domain verification unlocks **Connect**, record a truthful synthetic native walkthrough video (`demo_recording_url` / `Supporting content`), populate `Reviewer credentials`, and confirm attestations / submit.

## 2. Gemini (`connected.google.com/console`)

- **Portal state**: Signed in as `harsha.v.matta@gmail.com` (no Play Developer account; `/console` → `/console/signup` 404). The Connected Apps Public Preview waitlist at `https://connected.google.com/console/help/?apply` (`agent-tab-4`) is pre-filled and waiting unsent (`Published privacy policy`, `Alignment with the Connected App Platform policy`, and `Submit` untouched).
- **Prepared artifacts**: `gemini/listing.md`, `/private/tmp/next-directory-submissions-20261126/gemini/Next-512.png`, `gemini/console-verification.md`.
- **Remaining blockers**: Owner approval to check policy boxes and submit waitlist in `agent-tab-4` (recommended after PR #114 merges), preview slot approval, deploying PR #115 (`/.well-known/google-connected-apps` direct HTTP 200), registering the 6 generated `oauth-redirect.googleusercontent.com` callbacks on a `Pre-registered` client, and `@gmail.com` tester + PR #116 reviewer credentials.

## 3. Privacy, Terms, Support, and Technical Docs (`NX-083` — [PR #114](https://github.com/HarshaMatta/projNext/pull/114))

- Pre-merge review completed at `f3d8824`. Live GitHub Pages URLs (`https://harshamatta.github.io/projNext/connect/{privacy,terms,support,technical}/`, `/projNext/terms/`) await owner confirmation of policy statements and merge to `main`.

## 4. Muse (`platform.muse.ai/submission`)

- Preserved untouched at **Review** with 3 attestations unchecked; no reconnect retries performed.
- Existing support draft in `muse/support-draft.md` (`NX-079` `custom.next` `missing access_token surrogate`) remains ready and unsent awaiting owner approval; `/projNext/connect/technical/` goes live upon PR #114 merge.

## Submission vs. Broader V2 Launch Boundary

- **Submission prerequisites**: Merging/deploying PR #114 (`NX-083`), PR #115 (`NX-077` proxy), PR #116 (`NX-078` reviewer accounts + `seed_next_reviewer.py`), directory OAuth client bindings, and a truthful synthetic native demo video (`demo_recording_url` for OpenAI). Completing all native V2 tasks (`NX-065`, `NX-069`, `NX-070`, `NX-082`) and shipping a public TestFlight build remain **full V2 launch requirements (`NX-089` / `NX-090`)**, tracked separately and not treated as hard prerequisites for starting/unblocking directory submissions unless a reviewer specifically requests live binary installation.
