# Independent Reviewer Access & Seeding Runbook (`NX-078`)

This runbook covers non-Apple reviewer sign-in, synthetic demo workspace provisioning, reset, credential rotation, and cleanup across ChatGPT, Gemini, Muse, and Claude without using personal owner credentials or production data.

## 1. Architecture & Auth Pipeline

- Supabase Auth on `qccanuremdtywpaelcwm.supabase.co` supports email/password authentication alongside Sign in with Apple (`/auth/v1/settings` reports `"external.email": true`).
- `docs/connect/consent.html` and `docs/connect/manage.html` (`client.js` → `signInWithPassword`, `auth-ui.js`) allow directory reviewers to open **Directory reviewer or email sign-in** (or visit `?reviewer=1`), authenticate via `POST /auth/v1/token?grant_type=password`, store only a 10-minute `sessionStorage` access token (no `refresh_token`), and run through the standard `oauth_consents`, `connections`, and `next_private.workspaces` authorization pipeline.
- Owner workspace bootstrap in `PostgresAuthTransaction.getWorkspaceOwnedBy` creates `next_private.accounts`, `account_identities`, and `workspaces` automatically on the reviewer account's first authenticated `/v2/me` or consent call — zero custom database schema changes required.

## 2. Provisioning Synthetic Reviewer Accounts (One-Time Manual Setup)

Create two dedicated disposable Supabase Auth users in **Supabase Dashboard → Authentication → Users → Add user** (with **Auto Confirm User** checked; MFA disabled; no personal Apple identity linked):
1. **Reviewer Account A** (primary synthetic demo workspace) — assign a strong random password stored only in your password manager and OpenAI/Google/Muse private reviewer credential fields (never commit to Git).
2. **Reviewer Account B** (cross-account isolation check) — separate email & random password.

*(Keep `"disable_signup": false` or restrict unwanted self-signups as desired; reviewer accounts do not require public signup UI exposure because only **Sign in with email** exists on `consent.html` / `manage.html`.)*

## 3. Seed, Verify, and Reset Demo Workspace

Run `tools/seed_next_reviewer.py` with credentials supplied strictly in environment variables (never saved to files):

```sh
export NEXT_REVIEWER_EMAIL="<reviewer-a-email>"
export NEXT_REVIEWER_PASSWORD="<reviewer-a-password>"
export NEXT_REVIEWER_B_EMAIL="<reviewer-b-email>"
export NEXT_REVIEWER_B_PASSWORD="<reviewer-b-password>"

python3 tools/seed_next_reviewer.py setup   # Create missing fixtures
python3 tools/seed_next_reviewer.py verify  # Check expected fixtures without mutating
python3 tools/seed_next_reviewer.py reset   # Revoke active grants + delete extra test tasks + restore fixtures
```

Seeded fixtures (matched in Inbox by title/status using fresh `seed-<uuid>` IDs so prior soft-deletes never cause `409 entity_id_conflict`):
- **Account A (Inbox)**:
  - `Sample: draft weekly update` (`open`)
  - `Sample: completed review task` (`completed`)
  - `Sample: follow up` (`open`)
  - `Sample: follow up` (`open`)
- **Account B (Inbox)**:
  - `Sample: isolated second account task` (`open`)

## 4. Rotation, Expiry, and Cleanup

- **Rotation**: Rotate reviewer passwords in Supabase Auth after directory review approval or every 90 days; update any ongoing portal credentials if keeping automated health monitoring active.
- **Reset between provider reviews**: Run `python3 tools/seed_next_reviewer.py reset` between ChatGPT, Gemini, and Muse review cycles so active OAuth connections are revoked and extra test tasks created during review are soft-deleted cleanly.
- **Cleanup**: Delete synthetic accounts A and B (and run `Manage Connections` cleanup) when directory review accounts are no longer retained.

## 5. Private Portal Login Instructions Template

Paste into OpenAI **2. Reviewer credentials** (`Username and password`) / Gemini / Muse private reviewer notes (supplying Account A's actual email/password only inside the secure portal field):

- **Login URL**: `https://harshamatta.github.io/projNext/connect/consent.html?reviewer=1` (opened automatically with `?authorization_id=...` during OAuth link; expand **Directory reviewer or email sign-in** if not auto-expanded)
- **Tenant / Workspace**: Personal Inbox (`workspace-<reviewer-uuid>`, created automatically)
- **Sign-in steps**: Start connecting Next from the assistant, expand **Directory reviewer or email sign-in** on the Next consent screen, sign in with the provided demo email and password (no 2FA), verify only Inbox scope is shown, check confirmation, and select **Connect**. Manage or revoke access at `https://harshamatta.github.io/projNext/connect/manage.html`.
