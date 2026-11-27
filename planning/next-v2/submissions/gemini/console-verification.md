# Gemini / Google Connected Console Verification Notes

Verified against official Google documentation (`developers.google.com/connected-apps`, `/connected-apps/gpc/{prerequisites,perform-the-steps,troubleshooting}`, and `/connected-apps/mcp/oauth`) and read-only browser probes on November 26, 2026:

## 1. Portal Sign-In and Account Eligibility State

- **Signed-in Google Account**: Confirmed signed in as `harsha.v.matta@gmail.com` (observed via disabled `Contact email address` on `connected.google.com/console/help/?apply` and the `play.google.com/console/signup` account notice).
- **`https://play.google.com/console` (`Creating a developer account`)**: Confirmed `harsha.v.matta@gmail.com` does **not** currently own an existing Google Play Developer account (shows organization/personal signup chooser; creating one requires Play Developer registration/purchase and identity verification).
- **`https://connected.google.com/console`**: Redirects even while signed in to `https://connected.google.com/console/signup`, rendering an in-app HTTP 404 screen (`Page not found`, `Go to Play Console`). No existing Connected Console listing for `Next` is accessible or visible on this account.
- **`https://connected.google.com/console/help/?apply`**: Loaded HTTP 200 without redirect, displaying **"Register your interest to create and manage connected apps"** (Connected Apps Platform Public Preview waitlist; notes strictly limited capacity with no guaranteed access) and `Do you have an existing Play Developer account? *` (`No` selected). **Pre-filled in browser (`agent-tab-4`), unsent for owner review.**
- **Eligibility prerequisites** (`developers.google.com/connected-apps/gpc/prerequisites`):
  - Requires Connected Apps preview enrollment + a registered Connected Console developer account with `View Connected Apps` or `Create and manage Connected Apps` permissions, and Connected Apps Terms of Service accepted by the account administrator.
  - Note: Linking an existing Play Console app bundle is required only for **Android MCP** (Jetpack AppFunctions); Next integrates as a remote **MCP server**, while `/console/signup` currently routes back to `Go to Play Console` unless preview enrollment grants access directly.

### Pre-Filled Waitlist Form State (`agent-tab-4`, `connected.google.com/console/help/?apply`, unsent)

Filled and left open for owner review without clicking **Submit**:
- **Existing Play Developer account**: `No` (contact email locked to `harsha.v.matta@gmail.com`)
- **Organization / connected app name**: `Next (Harsha Matta)`
- **Company size / DAU / Origin / Audience / Category**: `Fewer than 100`, `Fewer than 1M`, `USA`, `USA`, `Productivity`
- **Capabilities summary**: Describes Sign in with Apple + OAuth 2.1 PKCE scoped Next Inbox access (`list`/`get`/`create`/`rename` tasks, optimistic revision checks, owner review for protected changes)
- **Integration path / product / server / UI / availability / live status**: `Server-Side MCP`, `Gemini app`, `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp`, `Public`, `MCP only (text only)`, `Within 2-4 weeks`, `No` (no live MCP on other LLM platforms yet)
- **Security & privacy compliance checkboxes**: `Read-only scope requests`, `Write scope requests`, and `OAuth 2.1` checked; **`Published privacy policy`**, `External scripts / calls`, and **`Alignment with the Connected App Platform policy`** intentionally left **UNCHECKED** pending owner review and [PR #114](https://github.com/HarshaMatta/projNext/pull/114) merge.
- **Owner review before clicking `Submit`**: Confirm/adjust `Play Developer account` (`No` vs another account), `USA` origin, `Within 2-4 weeks` estimate, merge PR #114 first if checking `Published privacy policy`, and check `Alignment with the Connected App Platform policy`.

## 2. Domain Ownership Verification Requirement

- Step 3 in Connected Console (`MCP server endpoints` → `Verify domain`) must succeed **before** the `Access credentials` section unlocks.
- Connected Console generates `google-connected-apps.json`:
  ```json
  {
    "verification_tokens": ["<YOUR_VERIFICATION_TOKEN>"]
  }
  ```
- This payload must be served at **`https://<mcp-domain>/.well-known/google-connected-apps`** (no `.json` suffix) with **HTTP 200 OK and zero HTTP redirects**.
- **Current blocker**: `https://qccanuremdtywpaelcwm.supabase.co/.well-known/google-connected-apps` returned HTTP 404 on November 26, 2026. Because Next's hosted MCP URL is on `*.supabase.co`, a custom origin/domain or platform `.well-known` support is required to serve `/.well-known/google-connected-apps` cleanly without redirects.

## 3. App-Specific OAuth Callback URIs and OAuth Registration

- Step 4 (`User-delegated (Authorization Code)`) generates **six exact app-specific Redirect URIs** for the created Connected App (`https://oauth-redirect.googleusercontent.com/r/<app-id>-<sanitized-domain>`, plus `/sandbox`/`/test` and `/a/...` variants) in **Server auth credentials** → **View / copy**. Wildcard redirect URIs (`*`) are rejected by many OAuth 2.1 providers, so all six generated URIs must be copied from the live draft and registered explicitly on the Gemini/Google OAuth client.
- Next's Supabase Auth discovery does not expose RFC 7591 `registration_endpoint` (DCR) or CIMD metadata. In Connected Console, choose **`Pre-registered`** under **Select how Google should authenticate with your OAuth server**, supply the dedicated pre-registered Google `Client ID` (and optional `Client secret`), and fill `Custom authorization endpoint` / `Custom token endpoint` explicitly from `https://qccanuremdtywpaelcwm.supabase.co/auth/v1/.well-known/oauth-authorization-server` if automatic discovery checks fail against the MCP origin.
- Select **Pop up** first (`Authenticate with your developer credentials`), falling back to **Redirect** if Sign in with Apple / static consent headers block iframe/popup presentation.
- Add `@gmail.com` tester addresses in Step 8 (`Manage testers`) before submitting via **Send for review** (requires approved `connect/{privacy,terms}` URLs and 512×512 PNG icon).
