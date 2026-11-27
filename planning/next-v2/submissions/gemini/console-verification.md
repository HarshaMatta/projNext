# Gemini / Google Connected Console Verification Notes

Verified against official Google documentation (`developers.google.com/connected-apps`, `/connected-apps/gpc/{prerequisites,perform-the-steps,troubleshooting}`, and `/connected-apps/mcp/oauth`) and read-only browser probes on November 26, 2026:

## 1. Portal Sign-In and Account Eligibility State

- **Signed-in Google Account**: Confirmed signed in as `harsha.v.matta@gmail.com` (observed via disabled `Contact email address` on `connected.google.com/console/help/?apply` and the `play.google.com/console/signup` account notice).
- **`https://play.google.com/console` (`Creating a developer account`)**: Confirmed `harsha.v.matta@gmail.com` does **not** currently own an existing Google Play Developer account (shows organization/personal signup chooser; creating one requires Play Developer registration/purchase and identity verification).
- **`https://connected.google.com/console`**: Redirects even while signed in to `https://connected.google.com/console/signup`, rendering an in-app HTTP 404 screen (`Page not found`, `Go to Play Console`). No existing Connected Console listing for `Next` is accessible or visible on this account.
- **`https://connected.google.com/console/help/?apply`**: Loaded HTTP 200 without redirect, displaying **"Register your interest to create and manage connected apps"** (Connected Apps Platform Public Preview waitlist; notes strictly limited capacity with no guaranteed access) and `Do you have an existing Play Developer account? *` (`Yes` / `No`, currently showing `No` and the 17-field waitlist form, unsent awaiting publisher approval).
- **Eligibility prerequisites** (`developers.google.com/connected-apps/gpc/prerequisites`):
  - Requires Connected Apps preview enrollment + a registered Connected Console developer account with `View Connected Apps` or `Create and manage Connected Apps` permissions, and Connected Apps Terms of Service accepted by the account administrator.
  - Note: Linking an existing Play Console app bundle is required only for **Android MCP** (Jetpack AppFunctions); Next integrates as a remote **MCP server**, while `/console/signup` currently routes back to `Go to Play Console` unless preview enrollment grants access directly.

### Unsent Waitlist Form Fields Observed (`connected.google.com/console/help/?apply`)

Ready for owner confirmation before filling/submitting:
- **Contact email**: `harsha.v.matta@gmail.com` (locked)
- **Existing Play Developer account**: `No` (unless registering/switching to a Play Developer Google account first)
- **Integration path / product / server**: `Server-Side MCP`, `Gemini app`, endpoint `https://qccanuremdtywpaelcwm.supabase.co/functions/v1/v2/mcp`, `Public`, `MCP only (text only)`
- **Compliance selections**: `Read-only scope requests`, `Write scope requests`, `OAuth 2.1`, `Published privacy policy` (once PR #114 merges), `Alignment with the Connected App Platform policy`
- **Requires owner decision before submitting**: Whether to apply under `No` Play Developer account vs switch to another Google account with Play Console access, organization/app name (`Harsha Matta` / `Next`), company size/DAU/origin (`Fewer than 100`, `Fewer than 1M`), category dropdown selection, target availability (`Within 2-4 weeks` vs `Ready now`), and live other-LLM status (`No`).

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
