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
        "supabase/provider_auth_policy.sql")]
    # Copy committed bytes, including files ignored by a local developer configuration.
    files = {str(path.relative_to(root)): subprocess.check_output(
        ["git", "show", f"{sha}:{path.relative_to(root)}"], cwd=root) for path in paths}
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
        "NEXT_SYNC_CURSOR_SECRET=REPLACE_WITH_RANDOM_SECRET_AT_LEAST_32_CHARACTERS\n")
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
- Use an authenticated Supabase CLI and administrator psql service named next-v2-test-admin.
- Use only disposable test accounts; confirm project owner and existing data before proceeding.
- Capture a restorable backup, migration history, roles, Auth session columns/policies and existing
  function metadata. If migrations already exist or Auth differs from the tested fixture, stop
  and reconcile the exact differences; never repair migration history to suppress a mismatch.
- Confirm Auth uses ES256/RS256, audience authenticated, and access-token lifetime <=3600 seconds.
- The gateway requires auth.sessions id/user_id/oauth_client_id/not_after and auth.users id.
- Apple must authorize bundle ID com.matta.Next with valid signing/App Group entitlements.

After approval, from this bundle directory
1. supabase link --project-ref {reference}
2. supabase migration list --linked
3. supabase db push --linked --dry-run
   Compare the dry-run to manifest.json; apply only that reviewed missing migration set.
4. supabase db push --linked
5. psql -X -v ON_ERROR_STOP=1 service=next-v2-test-admin -f supabase/provider_auth_policy.sql
6. psql -X -v ON_ERROR_STOP=1 service=next-v2-test-admin -f gateway-role.sql
   In administrator psql: \\password next_gateway_runtime
7. Create a private secret file OUTSIDE this bundle from gateway-secrets.example.env, mode 0600.
   Use the restricted runtime role's TLS connection URL and a generated cursor secret.
   supabase secrets set --project-ref {reference} --env-file /absolute/private/gateway.env
8. supabase functions deploy v2 --project-ref {reference} --no-verify-jwt
   Platform JWT verification is disabled because the gateway itself verifies the configured
   issuer/JWKS, audience, session and live authorization on every request. No anonymous bypass.

Smoke and acceptance checks
- GET /functions/v1/v2/me without a Bearer token: gateway 401 invalid_token, never 404 or 2xx.
- Apple sign-in on iOS and Mac: owner /me profiles bind the same subject and workspace.
- With session JWTs retained only in Keychain: offline create/restart, cross-client edit,
  complete/reopen/reviewed delete, exact receipts and revisions; check all crash windows.
- Verify two accounts, expiry/refresh interruption, sign-out and A/B/A isolation across windows,
  restarted extension and widget refresh. Reject revoked/foreign sessions and connector owner_review.
- Preserve screenshots/results without credentials or personal content; retain exact source SHA.

Rollback / stop
- On authentication, isolation or integrity failure, stop native testing and disable new gateway
  connections with administrator SQL: ALTER ROLE next_gateway_runtime NOLOGIN;
  REVOKE next_gateway FROM next_gateway_runtime;
- Remove only the new function: supabase functions delete v2 --project-ref {reference}
  If a prior deployment was recorded, redeploy that recorded source/config instead.
- Preserve database, outboxes and evidence. Do not reverse data migrations or reset the project.
  Any database restoration or shared-secret deletion requires a separately reviewed recovery step.

Reference documentation
https://supabase.com/docs/guides/functions/function-configuration
https://supabase.com/docs/guides/getting-started/migrating-to-new-api-keys
https://supabase.com/docs/reference/cli/introduction
"""
    (output / "deployment-commands.txt").write_text(commands)
    manifest = {
        "task": "NX-063", "source_sha": sha, "project_url": f"https://{reference}.supabase.co",
        "hosted_changes_executed": False,
        "approval_required": True,
        "migrations": [path.name for path in paths if path.parent.name == "migrations"],
        "sha256": {str(path.relative_to(output)): hashlib.sha256(path.read_bytes()).hexdigest()
                   for path in sorted(output.rglob("*")) if path.is_file()},
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-url", required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    try:
        manifest = prepare(args.project_url, args.output_dir)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(2, f"Preparation refused: {error}\n")
    print(json.dumps({"source_sha": manifest["source_sha"], "bundle": str(args.output_dir.resolve()),
                      "hosted_changes_executed": False}))


if __name__ == "__main__":
    main()
