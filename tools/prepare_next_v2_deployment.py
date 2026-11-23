#!/usr/bin/env python3
"""Copy a clean V2 gateway commit into a local review bundle. Never contacts a host."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]


def project_reference(url):
    parsed = urlsplit(url)
    if (parsed.scheme != "https" or parsed.username or parsed.password or parsed.query
            or parsed.fragment or parsed.path not in ("", "/") or parsed.port
            or not re.fullmatch(r"[a-z]{20}\.supabase\.co", parsed.netloc)):
        raise ValueError("Expected a bare hosted Supabase HTTPS project URL")
    return parsed.hostname.split(".")[0]


def prepare(project_url, output, root=ROOT):
    reference = project_reference(project_url)
    output = Path(output).resolve()
    root = Path(root).resolve()
    if output == root or root in output.parents:
        raise ValueError("Put the deployment bundle outside the source checkout")
    sha = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, text=True).strip()
    dirty = subprocess.check_output(["git", "-c", "core.fsmonitor=false", "status", "--porcelain"], cwd=root)
    if dirty:
        raise ValueError("Deployment review requires a clean source commit")
    paths = sorted((root / "supabase/migrations").glob("*.sql"))
    paths += sorted(path for path in (root / "supabase/functions/_shared").rglob("*")
                    if path.is_file() and path.suffix in {".ts", ".json"})
    paths += [root / name for name in (
        "supabase/functions/v2/index.ts", "supabase/functions/deno.json", "supabase/functions/deno.lock",
        "tools/rehearse_next_v2_backup.py")]
    for directory in (root / "docs/auth", root / "docs/connect", root / "connectors/chatgpt", root / "connectors/muse"):
        if directory.exists():
            paths += sorted(path for path in directory.rglob("*") if path.is_file() and path.name != "config.json")
    # Copy committed bytes, including files ignored by a local developer configuration.
    files = {str(path.relative_to(root)): subprocess.check_output(
        ["git", "show", f"{sha}:{path.relative_to(root)}"], cwd=root) for path in paths}
    migration_sources = {}
    for path in paths:
        if path.parent.name != "migrations":
            continue
        original = str(path.relative_to(root))
        override = root / "supabase/hosted/migrations" / path.name
        selected = str(override.relative_to(root)) if override.exists() else original
        content = subprocess.check_output(["git", "show", f"{sha}:{selected}"], cwd=root)
        files[original] = content
        migration_sources[path.name] = {"source": selected,
            "sha256": hashlib.sha256(content).hexdigest(),
            "canonical_sha256": hashlib.sha256(subprocess.check_output(
                ["git", "show", f"{sha}:{original}"], cwd=root)).hexdigest()}
    output.mkdir(parents=True, exist_ok=False)
    for name, content in files.items():
        destination = output / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(content)
    config = f'project_id = "{reference}"\n\n[functions.v2]\nverify_jwt = false\n'
    (output / "supabase/config.toml").write_text(config)
    (output / "gateway-secrets.example.env").write_text(
        f"NEXT_AUTH_ISSUER=https://{reference}.supabase.co/auth/v1\n"
        "NEXT_AUTH_AUDIENCE=authenticated\n"
        "NEXT_GATEWAY_DATABASE_URL=REPLACE_WITH_TLS_POOL_URL_FOR_NEXT_GATEWAY_RUNTIME\n"
        "NEXT_SYNC_CURSOR_SECRET=REPLACE_WITH_RANDOM_SECRET_AT_LEAST_32_CHARACTERS\n"
        f"NEXT_MCP_RESOURCE_URL=https://{reference}.supabase.co/functions/v1/v2/mcp\n"
        f"NEXT_MCP_METADATA_URL=https://{reference}.supabase.co/functions/v1/v2/.well-known/oauth-protected-resource\n"
        'NEXT_GATEWAY_ALLOWED_ORIGINS=["https://harshamatta.github.io"]\n'
        'NEXT_OAUTH_SITE_ORIGIN=https://harshamatta.github.io\n'
        'NEXT_SUPABASE_PUBLISHABLE_KEY=REPLACE_WITH_PUBLISHABLE_KEY\n'
        'NEXT_OAUTH_ALLOWED_CLIENT_IDS=["REPLACE_WITH_PREREGISTERED_CLIENT_UUID"]\n'
        'NEXT_OAUTH_ALLOWED_REDIRECT_URIS=["REPLACE_WITH_EXACT_CHATGPT_CALLBACK"]\n'
        '# Optional explicit registry (overrides both legacy lists). Keep the existing ChatGPT entry when adding Gemini.\n'
        '# NEXT_OAUTH_CLIENTS=[{"clientId":"REPLACE_WITH_CHATGPT_CLIENT_UUID","provider":"chatgpt","displayName":"ChatGPT","redirectUris":["REPLACE_WITH_EXACT_CHATGPT_CALLBACK"],"enabled":true},{"clientId":"REPLACE_WITH_GEMINI_CLIENT_UUID","provider":"gemini","displayName":"Gemini","redirectUris":["REPLACE_WITH_EXACT_GEMINI_CALLBACK"],"enabled":true}]\n')
    (output / "gateway-role.sql").write_text(
        "-- Administrator executes only after inspecting existing roles and approving the deployment.\n"
        "CREATE ROLE next_gateway_runtime LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS;\n"
        "GRANT next_gateway TO next_gateway_runtime;\n"
        "-- Set a generated password using psql's interactive \\password next_gateway_runtime.\n")
    commands = f"""NX-063 HOSTED DEPLOYMENT REVIEW — NOT EXECUTED
Source commit: {sha}
Target: https://{reference}.supabase.co

Prerequisites and approval boundary
- Obtain user approval of this bundle before any hosted change.
- Use the installed Supabase CLI 3.1.0 and the pinned PostgreSQL 17.11 Docker client.
- Use only disposable test accounts; confirm project owner and existing data before proceeding.
- Capture a restorable backup, migration history, roles, Auth session columns/policies and existing
  function metadata. If migrations already exist or Auth differs from the tested fixture, stop
  and reconcile the exact differences; never repair migration history to suppress a mismatch.
- Confirm Auth uses ES256/RS256, audience authenticated, and access-token lifetime <=3600 seconds.
- The gateway requires auth.sessions id/user_id/oauth_client_id/not_after and auth.users id.
- Apple must authorize bundle ID com.matta.Next with valid signing/App Group entitlements.

After approval, from this bundle directory
1. supabase db query --read-only --remote={reference} "select to_regnamespace('next_private'), to_regclass('supabase_migrations.schema_migrations');"
   This is a HOSTED FRESH-INSTALL profile. Both objects must be absent. If either exists,
   stop: prepare a separately reviewed forward upgrade; do not reuse a changed version silently.
   The hosted Auth boundary variant is explicit in manifest.json; historical repo SQL is unchanged.
2. Confirm recovery evidence covers the current pre-change state and the restore rehearsal passed.
   The backup helper tools/rehearse_next_v2_backup.py performs a read-only Auth/application
   export and network-isolated local restore. Keep raw recovery files private, outside this bundle.
   This does not cover Storage bytes, other managed schemas or Edge configuration/secrets.
   Enter the existing database password locally into the CLI environment (zsh hidden prompt):
     read -s 'SUPABASE_DB_PASSWORD?Existing database password: '
     export SUPABASE_DB_PASSWORD
   CLI 3.1.0 resolves this environment variable; use the existing postgres credential so the
   migration owner is postgres. Do not fall back to creating a CLI JIT login role.
3. supabase db push --remote={reference} --skip-vault --dry-run
   Compare the dry-run to manifest.json; apply only that reviewed missing migration set.
4. supabase db push --remote={reference} --skip-vault
5. No provider Auth policy/grant setup is required. The fixed session lookup is owned by
   postgres in next_private, with execution granted only to next_gateway.
6. Provision the restricted runtime login with the pinned Docker psql client below.
   Set NEXT_ADMIN_HOST to the session pooler hostname from Dashboard > Connect (port 5432),
   and NEXT_CA_FILE to an absolute local copy of the verified Supabase Root 2021 CA.
   Run from this bundle directory; --password prompts locally, with no password in arguments.
   docker run --rm -it --mount type=bind,source="$PWD",target=/bundle,readonly --mount type=bind,source="$NEXT_CA_FILE",target=/tmp/supabase-ca.crt,readonly -e PGSSLMODE=verify-full -e PGSSLROOTCERT=/tmp/supabase-ca.crt --entrypoint psql postgres:17.11@sha256:ff87138949ad9a46f32ff23bd6852b52ce024a13dffe9b4087be98292cdd3b4f --host="$NEXT_ADMIN_HOST" --port=5432 --username=postgres.{reference} --dbname=postgres --password -X -v ON_ERROR_STOP=1 -f /bundle/gateway-role.sql
   Repeat that Docker command with -c '\\password next_gateway_runtime' instead of -f /bundle/gateway-role.sql.
   It prompts for a new generated runtime password. Store that credential only in the private secret file.
7. Create a private secret file OUTSIDE this bundle from gateway-secrets.example.env, mode 0600.
   Use the restricted runtime role's TLS connection URL and a generated cursor secret.
   supabase secrets set --remote={reference} --env-file /absolute/private/gateway.env
8. supabase functions deploy v2 --remote={reference} --no-verify-jwt
   Platform JWT verification is disabled because the gateway itself verifies the configured
   issuer/JWKS, audience, session and live authorization on every request. No anonymous bypass.
9. unset SUPABASE_DB_PASSWORD

Smoke and acceptance checks
- GET /functions/v1/v2/me without a Bearer token: gateway 401 invalid_token, never 404 or 2xx.
- Apple sign-in with approved test accounts: owner /me profiles bind the same subject and workspace.
- With session JWTs retained only in Keychain: offline create/restart, cross-client edit,
  complete/reopen/reviewed delete, exact receipts and revisions; check all crash windows.
- Verify two accounts, expiry/refresh interruption, sign-out and A/B/A isolation across windows,
  restarted extension and widget refresh. Reject revoked/foreign sessions and connector owner_review.
- Preserve screenshots/results without credentials or personal content; retain exact source SHA.
- macOS UI automation is waived for this handoff at the user's request.

Rollback / stop
- On authentication, isolation or integrity failure, stop native testing and disable new gateway
  connections with administrator SQL: ALTER ROLE next_gateway_runtime NOLOGIN;
  REVOKE next_gateway FROM next_gateway_runtime;
- Remove only the new function: supabase functions delete v2 --remote={reference}
  If a prior deployment was recorded, redeploy that recorded source/config instead.
- Preserve database, outboxes and evidence. Do not reverse data migrations or reset the project.
  Any database restoration or shared-secret deletion requires a separately reviewed recovery step.

Reference documentation
https://supabase.com/docs/guides/functions/function-configuration
https://supabase.com/docs/guides/getting-started/migrating-to-new-api-keys
https://supabase.com/docs/reference/cli/introduction
https://supabase.com/kb/troubleshooting/permission-errors-when-granting-custom-roles-access-to-the-auth-schema-9e32e7
https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
"""
    (output / "deployment-commands.txt").write_text(commands)
    manifest = {
        "task": "NX-063", "source_sha": sha, "project_url": f"https://{reference}.supabase.co",
        "hosted_changes_executed": False,
        "approval_required": True,
        "profile": "hosted-fresh-install",
        "required_cli_version": "3.1.0",
        "migration_sources": migration_sources,
        "migrations": [path.name for path in paths if path.parent.name == "migrations"],
        "sha256": {str(path.relative_to(output)): hashlib.sha256(path.read_bytes()).hexdigest()
                   for path in sorted(output.rglob("*")) if path.is_file()},
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest


def prepare_connection_upgrade(project_url, output, base, root=ROOT):
    """Exact additive upgrade relative to a previously reviewed source, never a host read/write."""
    root = Path(root).resolve()
    base_sha = subprocess.check_output(["git", "rev-parse", "--verify", base + "^{commit}"], cwd=root, text=True).strip()
    old_paths = subprocess.check_output(["git", "ls-tree", "-r", "--name-only", base_sha, "supabase/migrations"], cwd=root, text=True).splitlines()
    if not old_paths:
        raise ValueError("Upgrade baseline has no canonical migration history")
    for original in old_paths:
        override = original.replace("supabase/migrations/", "supabase/hosted/migrations/")
        existed = subprocess.run(["git", "cat-file", "-e", base_sha + ":" + override], cwd=root, capture_output=True).returncode == 0
        prior = subprocess.check_output(["git", "show", base_sha + ":" + (override if existed else original)], cwd=root)
        current = root / override if (root / override).exists() else root / original
        if not current.exists() or current.read_bytes() != prior:
            raise ValueError("Previously approved migration differs: " + original)
    manifest = prepare(project_url, output, root)
    output = Path(output).resolve()
    new = [name for name in manifest["migrations"] if "supabase/migrations/" + name not in old_paths]
    if not new:
        raise ValueError("No additive upgrade migrations")
    reference = project_reference(project_url)
    (output / "gateway-role.sql").unlink()
    (output / "deployment-commands.txt").write_text(f"""NX-065 FORWARD UPGRADE REVIEW — NOT EXECUTED
Exact source: {manifest['source_sha']}
Previously reviewed source: {base_sha}
Target: https://{reference}.supabase.co
New migrations only: {', '.join(new)}

This is a review packet, not deployment authorization. Before writes obtain explicit user approval,
a FRESH verified backup covering current Inbox data, exact hosted migration history, existing function
and Auth hook/client/mapping configuration, and a tested rollback plan. Compare every historical
migration hash against the baseline; stop on divergence. Never repair history, reset data or recreate
runtime roles. Keep existing database/cursor secrets and native audience unchanged.

Review connectors/chatgpt/README.md and docs/connect/config.example.json in this bundle. Missing
inputs are the dedicated preregistered client UUID, exact ChatGPT callback, public browser config,
provider Site URL/Apple web callback setup and the approved hook mapping. Do not guess these values.
The application migrations create NO client mapping and do NOT enable the provider hook.

After approval, invoke only this exact bundle with Supabase CLI 3.1.0:
  supabase db push --remote={reference} --skip-vault --dry-run --workdir /ABSOLUTE/EXACT/BUNDLE
Inspect output: only the named new migrations may be pending. Stop otherwise.
  supabase db push --remote={reference} --skip-vault --workdir /ABSOLUTE/EXACT/BUNDLE
Enter credentials locally; never place passwords/tokens in arguments, this packet or evidence.
Review and set only the new gateway configuration values using a private env file outside this bundle.
Configure the dedicated client audience mapping and Custom Access Token Hook as a separately
reviewed exact SQL/configuration step, preserving native/no-client tokens. Validate initial and
refreshed client audience against the MCP resource before enabling the connection.
For a Gemini preview, use a separate preregistered client and its observed exact callbacks.
Map that client to the same MCP resource and add it to NEXT_OAUTH_CLIENTS alongside the
unchanged ChatGPT client and its exact callbacks. Do not replace the ChatGPT audience mapping.
Disable the Gemini entry in the registry to reject consent and existing Gemini tokens.
Before rolling back to a gateway that predates the preview restrictions, revoke all active
Gemini Next grants.
  supabase functions deploy v2 --remote={reference} --no-verify-jwt --workdir /ABSOLUTE/EXACT/BUNDLE
Publish the reviewed browser files plus public config through the existing Pages process only after
approval. No private credentials or refresh tokens belong in Pages. Do not change unknown existing
Auth configuration. Retain sanitized receipts and exact versions; local fixture tests are not hosted proof.

Rollback: revoke/disable the dedicated client AND Next application grant before disabling the hook
or restoring an older gateway that accepted authenticated tokens. Preserve Inbox data/receipts and
current recovery materials. Restore previous exact function/hook/config only through the approved
rollback plan; never reverse data migrations or delete user data.
""")
    manifest.update(task="NX-065", profile="hosted-forward-upgrade", upgrade_base_sha=base_sha,
                    new_migrations=new, missing_hosted_inputs=True)
    manifest["sha256"] = {str(path.relative_to(output)): hashlib.sha256(path.read_bytes()).hexdigest()
                           for path in sorted(output.rglob("*")) if path.is_file() and path.name != "manifest.json"}
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-url", required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--connection-upgrade-from", help="Previously reviewed gateway source SHA; prepare additive NX065 review only")
    args = parser.parse_args()
    try:
        manifest = prepare_connection_upgrade(args.project_url, args.output_dir, args.connection_upgrade_from) if args.connection_upgrade_from else prepare(args.project_url, args.output_dir)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(2, f"Preparation refused: {error}\n")
    print(json.dumps({"source_sha": manifest["source_sha"], "bundle": str(args.output_dir.resolve()),
                      "hosted_changes_executed": False}))


if __name__ == "__main__":
    main()
