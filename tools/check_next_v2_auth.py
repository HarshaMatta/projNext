#!/usr/bin/env python3
"""Real signed-JWT/PostgreSQL adapter tests in a disposable local Docker database.

No provisioning/deployment or real provider tokens. Uses a pinned existing image,
loopback-only random port, no host mounts, tmpfs data, and guaranteed cleanup.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IMAGE = "postgres:16@sha256:ca0bd484cb98bf4b24eb1010e73fb3fcbd6714d240fbc1a10eea5b7dbecb641d"


def run(args, *, data=None, cwd=ROOT, env=None, timeout=120, log_path=None):
    result = subprocess.run(args, input=data, capture_output=True, cwd=cwd, env=env, timeout=timeout)
    if log_path is not None:
        log_path.write_bytes(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError(f"{args[:3]} exited {result.returncode}: " + result.stdout.decode(errors="replace")[-12000:] + result.stderr.decode(errors="replace")[-12000:])
    return result.stdout + result.stderr


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--deno", default="deno")
    parser.add_argument("--allow-dirty", action="store_true")
    parser.add_argument("--mutations", action="store_true", help="Also run NX-012 mutation and transaction scenarios")
    parser.add_argument("--forward-upgrade", action="store_true", help="Seed the pre-NX065 schema and verify additive migration preservation")
    parser.add_argument("--domain-sync", action="store_true", help="Also run project/session canonical synchronization scenarios")
    parser.add_argument("--native-title-replay", action="store_true", help="Exercise the Swift engine against the local PostgreSQL-backed router (macOS)")
    parser.add_argument("--image", default=IMAGE, help="Pinned local PostgreSQL image; never pulled by this harness")
    parser.add_argument("--hosted-profile", action="store_true", help="Model hosted roles and use the explicit fresh-install Auth variant")
    parser.add_argument("--bundle-dir", type=Path, help="Verify and apply the exact prepared bundle with the hosted profile")
    parser.add_argument("--supabase-cli", help="Also dry-run/apply bundled migrations with this CLI against the disposable local URL")
    args = parser.parse_args()
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    source_sha = run(["git", "rev-parse", "HEAD"]).decode().strip()
    initial_status = run(["git", "-c", "core.fsmonitor=false", "status", "--porcelain"])
    container = "next-v2-auth-" + uuid.uuid4().hex[:12]
    report = {"source_sha": source_sha, "source_dirty": bool(initial_status),
              "image": args.image, "hosted_profile": args.hosted_profile, "bind": "127.0.0.1 ephemeral", "host_mounts": [],
              "data_storage": "container-only tmpfs", "provider_baseline": "supabase/auth v2.197.0 metadata fixture",
              "live_auth_tested": False, "passed": False}
    started = False
    administrator = "bootstrap_admin" if args.hosted_profile else "postgres"

    def sql(script):
        return run(["docker", "exec", "-i", container, "psql", "-X", "-v", "ON_ERROR_STOP=1",
                    "-h", "127.0.0.1", "-U", administrator, "-d", "postgres", "-At"], data=script)

    try:
        if initial_status and not args.allow_dirty:
            raise RuntimeError("Final authentication evidence requires a clean source commit")
        if args.bundle_dir:
            if not args.hosted_profile:
                raise RuntimeError("An exact hosted bundle requires --hosted-profile")
            bundle = args.bundle_dir.resolve()
            manifest = json.loads((bundle / "manifest.json").read_text())
            if manifest['source_sha'] != source_sha or manifest.get('profile') != 'hosted-fresh-install':
                raise RuntimeError("Bundle source/profile differs from the tested checkout")
            for name, digest in manifest['sha256'].items():
                if hashlib.sha256((bundle / name).read_bytes()).hexdigest() != digest:
                    raise RuntimeError("Bundle hash mismatch: " + name)
                if name.startswith('supabase/functions/') and (bundle / name).read_bytes() != (ROOT / name).read_bytes():
                    raise RuntimeError("Runtime source differs from copied bundle: " + name)
            report['bundle_source_sha'] = manifest['source_sha']
        else:
            bundle = None
        run(["docker", "run", "--detach", "--rm", "--pull=never", "--publish", "127.0.0.1::5432",
             "--tmpfs", "/var/lib/postgresql/data:rw,noexec,nosuid", "--name", container,
             "-e", "POSTGRES_HOST_AUTH_METHOD=trust", "-e", "POSTGRES_USER=" + administrator,
             "-e", "POSTGRES_DB=postgres", args.image], timeout=30)
        started = True
        for _ in range(150):
            ready = subprocess.run(["docker", "exec", container, "pg_isready", "-h", "127.0.0.1", "-U", administrator], capture_output=True)
            if ready.returncode == 0:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("Disposable PostgreSQL did not become ready")
        fixture = ROOT / "supabase/functions/tests/fixtures/provider_auth_v2.197.0.sql"
        sql(fixture.read_bytes())
        if args.hosted_profile:
            sql((ROOT / "supabase/tests/hosted-provider-privileges.sql").read_bytes())
        port = run(["docker", "port", container, "5432/tcp"]).decode().strip()
        if not port.startswith("127.0.0.1:") or not port.split(":")[-1].isdigit():
            raise RuntimeError("Expected loopback-only ephemeral database binding")
        report["provider_fixture_sha256"] = hashlib.sha256(fixture.read_bytes()).hexdigest()
        provider_policy = ROOT / "supabase/provider_auth_policy.sql"
        if provider_policy.exists() and not args.hosted_profile:
            report["provider_policy_sha256"] = hashlib.sha256(provider_policy.read_bytes()).hexdigest()
        report["migrations"] = []
        upgrade_before = None
        planning_upgrade = False
        def upgrade_snapshot():
            return sql(b"SELECT jsonb_build_object('entities',(SELECT jsonb_agg(to_jsonb(t) ORDER BY workspace_id,id) FROM next_private.entities t),'tasks',(SELECT jsonb_agg(to_jsonb(t) ORDER BY workspace_id,id) FROM next_private.tasks t),'connections',(SELECT jsonb_agg(to_jsonb(t) ORDER BY workspace_id,id) FROM next_private.connections t));")

        for migration in sorted(((bundle or ROOT) / "supabase/migrations").glob("*.sql")):
            if args.forward_upgrade and migration.name == ('20261120010000_domain_sync.sql' if args.domain_sync else '20261118010000_durable_oauth_consent.sql'):
                if args.supabase_cli:
                    raise RuntimeError("Use direct migration mode for the populated forward-upgrade rehearsal")
                # Entity/body consistency is deferred until the whole seed is loaded.
                seed = ROOT / "supabase/functions/tests/fixtures/postgres_auth_seed.sql"
                sql(b"BEGIN;\n" + seed.read_bytes() + b"\nCOMMIT;\n")
                if args.domain_sync:
                    sql(b"""UPDATE next_private.tasks SET status='completed',estimate_seconds=2700 WHERE id='task-a';
UPDATE next_private.tasks SET status='completed' WHERE id='task-b';""")
                upgrade_before = upgrade_snapshot()
            if migration.name == '20261214020000_project_planning.sql':
                planning_upgrade = True
            variant = ROOT / "supabase/hosted/migrations" / migration.name
            selected = variant if args.hosted_profile and not bundle and variant.exists() else migration
            data = selected.read_bytes()
            report["migrations"].append({"name": migration.name, "sha256": hashlib.sha256(data).hexdigest()})
            if not args.supabase_cli:
                (output / (migration.stem + ".log")).write_bytes(sql((b"SET ROLE postgres;\n" if args.hosted_profile else b"") + data))
        if args.forward_upgrade:
            if upgrade_before is None or upgrade_before != upgrade_snapshot():
                raise RuntimeError("Populated forward upgrade changed existing entities/tasks/connections")
            report['populated_forward_upgrade_preserved'] = True
            report['preupgrade_snapshot_sha256'] = hashlib.sha256(upgrade_before).hexdigest()
            if args.domain_sync and planning_upgrade:
                values = sql(b"""SELECT jsonb_object_agg(entity_id, next_private.planning_record(workspace_id,entity_id))
FROM next_private.project_planning WHERE entity_id IN ('task-a','task-b','task-inbox');""")
                if json.loads(values) != {
                    'task-a': {'version': 1, 'state': 'completed', 'remainingSeconds': 2700, 'creditSeconds': 2700, 'creditBasis': 'historical'},
                    'task-b': {'version': 1, 'state': 'completed', 'remainingSeconds': None, 'creditSeconds': None, 'creditBasis': 'unknown'},
                    'task-inbox': {'version': 1, 'state': 'todo', 'remainingSeconds': None, 'creditSeconds': None, 'creditBasis': 'none'},
                }:
                    raise RuntimeError("Project planning backfill changed historical credit")
                report['historical_completion_credit_verified'] = True
        if args.supabase_cli:
            if not bundle:
                raise RuntimeError("CLI rollout verification requires an exact hosted bundle")
            version = run([args.supabase_cli, '--version'], cwd=output).decode().strip()
            if version != '3.1.0':
                raise RuntimeError('Expected installed CLI 3.1.0, got ' + version)
            report['supabase_cli_version'] = version
            cli_root = output / 'cli-workdir'
            shutil.copytree(bundle / 'supabase/migrations', cli_root / 'supabase/migrations')
            shutil.copyfile(bundle / 'supabase/config.toml', cli_root / 'supabase/config.toml')
            # An explicit loopback database URL avoids Management API/JIT roles.
            command = [args.supabase_cli, 'db', 'push', '--remote=postgresql://postgres@' + port + '/postgres?sslmode=disable',
                       '--skip-vault', '--workdir', str(cli_root), '--yes']
            dry_run = run([*command, '--dry-run'], cwd=output, log_path=output / 'cli-db-push-dry-run.log')
            if any(m['name'].encode() not in dry_run for m in report['migrations']):
                raise RuntimeError('CLI dry-run did not list the exact expected migration set')
            run(command, cwd=output, log_path=output / 'cli-db-push.log')
            report['cli_rollout_target'] = 'disposable loopback URL only; no hosted db push/dry-run'
        sql(b"CREATE ROLE next_auth_test_login LOGIN NOSUPERUSER NOINHERIT NOBYPASSRLS; GRANT next_gateway TO next_auth_test_login;")
        if bundle:
            sql(b"SET ROLE postgres;\n" + (bundle / 'gateway-role.sql').read_bytes())
        env = os.environ.copy()
        env["NEXT_SYNC_CURSOR_SECRET"] = os.urandom(32).hex()
        env.pop("NEXT_SYNC_CURSOR_PREVIOUS_SECRET", None)
        env["NEXT_AUTH_DATABASE_URL"] = "postgres://" + administrator + "@" + port + "/postgres"
        deno = str(Path(args.deno).resolve()) if "/" in args.deno else args.deno
        functions = ROOT / "supabase/functions"
        report["deno_version"] = run([deno, "--version"], env=env).decode().strip()
        commands = {
            "check": [
                deno, "check", "--frozen",
                "v2/index.ts", "_shared/auth.ts", "_shared/postgres_auth.ts",
                "_shared/apple_auth.ts", "_shared/consent.ts", "_shared/endpoints.ts",
                "_shared/mcp.ts", "_shared/mcp_tools.ts", "_shared/schedule_policy.ts",
                "tests/auth_test.ts", "tests/postgres_auth_test.ts", "tests/apple_oauth_test.ts",
                "tests/mcp_test.ts", "tests/schedule_test.ts", "tests/oauth_connection_test.ts", "tests/browser_consent_test.ts",
            ],
            "lint": [deno, "lint", "_shared", "tests"],
            "unit": [deno, "test", "--frozen", "tests/auth_test.ts"],
            "postgres": [
                deno, "test", "--frozen",
                "--allow-env=NEXT_AUTH_DATABASE_URL,NEXT_SYNC_CURSOR_SECRET,NEXT_SYNC_CURSOR_PREVIOUS_SECRET",
                "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
                "--allow-net=127.0.0.1", "--allow-read=tests/fixtures",
                "tests/postgres_auth_test.ts",
            ],
            "schedule": [
                deno, "test", "--frozen",
                "--allow-env=NEXT_AUTH_DATABASE_URL,NEXT_SYNC_CURSOR_SECRET,NEXT_SYNC_CURSOR_PREVIOUS_SECRET",
                "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
                "--allow-net=127.0.0.1", "--allow-read=tests/fixtures",
                "tests/schedule_test.ts",
            ],
            "apple_oauth": [
                deno, "test", "--frozen",
                "--allow-env=NEXT_AUTH_DATABASE_URL,NEXT_SYNC_CURSOR_SECRET,NEXT_SYNC_CURSOR_PREVIOUS_SECRET",
                "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
                "--allow-net=127.0.0.1", "--allow-read=tests/fixtures",
                "tests/apple_oauth_test.ts",
            ],
            "mcp": [
                deno, "test", "--frozen",
                "--allow-env=NEXT_AUTH_DATABASE_URL,NEXT_SYNC_CURSOR_SECRET,NEXT_SYNC_CURSOR_PREVIOUS_SECRET",
                "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
                "--allow-net=127.0.0.1", "--allow-read=tests/fixtures",
                "tests/mcp_test.ts",
            ],
        }
        commands["oauth_connection"] = [*commands["postgres"][:-1], "tests/oauth_connection_test.ts"]
        commands["browser_consent"] = [deno, "test", "--frozen", "tests/browser_consent_test.ts"]
        if args.domain_sync:
            commands["domain_sync"] = [*commands["postgres"][:-1], "tests/postgres_domain_sync_test.ts"]
        if args.native_title_replay:
            env["NEXT_NATIVE_TITLE_REPLAY"] = "1"
            if args.domain_sync:
                commands["domain_sync"].insert(-1, "--allow-run=swift")
                commands["domain_sync"].insert(-1, "--allow-env=NEXT_NATIVE_TITLE_REPLAY")
            commands["mcp"].insert(-1, "--allow-run=swift")
            commands["mcp"].insert(-1, "--allow-env=NEXT_NATIVE_TITLE_REPLAY,NEXT_AUTH_DATABASE_URL")
        if args.mutations:
            commands["mutation_check"] = [deno, "check", "--frozen", "tests/mutation_json_test.ts", "tests/postgres_mutations_test.ts", "tests/postgres_sync_test.ts"]
            commands["mutation_unit"] = [deno, "test", "--frozen", "--allow-read=_shared/mutation_contract.json,../../planning/next-v2/contracts/openapi.draft.json", "tests/mutation_json_test.ts"]
            commands["mutation_postgres"] = [*commands["postgres"][:-1], "tests/postgres_mutations_test.ts"]
            commands["sync_postgres"] = [*commands["postgres"][:-1], "tests/postgres_sync_test.ts"]
        report["logs"] = {}
        for name, command in commands.items():
            log = run(command, cwd=functions, env=env, log_path=output / (name + ".log"),
                      timeout=600 if name in {"mcp", "domain_sync"} and args.native_title_replay else 120)
            (output / (name + ".log")).write_bytes(log)
            report["logs"][name] = hashlib.sha256(log).hexdigest()
            if name == "mcp" and args.mutations:
                feeds = [line.removeprefix(b"NX061_MIXED_FEED ") for line in log.splitlines()
                         if line.startswith(b"NX061_MIXED_FEED ")]
                if len(feeds) != 1:
                    raise RuntimeError("Expected one fresh mixed-adapter Inbox feed")
                (output / "mixed-inbox-feed.json").write_bytes(feeds[0])
                snapshots = [line.removeprefix(b"NX072_SNAPSHOT ") for line in log.splitlines()
                             if line.startswith(b"NX072_SNAPSHOT ")]
                if len(snapshots) != 1:
                    raise RuntimeError("Expected one fresh protected-title snapshot from the MCP database test")
                (output / "approved-inbox-snapshot.json").write_bytes(snapshots[0])


        # Zero-token log leak detection
        token_pattern = re.compile(r"Bearer\s+ey[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")
        jwt_pattern = re.compile(r"\bey[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b")
        key_pattern = re.compile(r"-----BEGIN\s+(?:RSA|EC|PRIVATE)\s+KEY-----")
        for log_file in output.glob("*.log"):
            content = log_file.read_text(errors="replace")
            if token_pattern.search(content) or jwt_pattern.search(content) or key_pattern.search(content):
                raise RuntimeError(f"Credential or token leak detected in {log_file.name}")
        report["zero_token_logs_verified"] = True
        report["local_auth_gateway_tested"] = True
        report["mutations_tested"] = args.mutations
        report["server_version"] = sql(b"SHOW server_version;").decode().strip()
        report["passed"] = True
    except Exception as error:
        report["error"] = str(error)
        raise
    finally:
        if started:
            report["container_removed"] = subprocess.run(["docker", "rm", "--force", container], capture_output=True, timeout=30).returncode == 0
        report["source_changed_during_run"] = source_sha != run(["git", "rev-parse", "HEAD"]).decode().strip() or initial_status != run(["git", "-c", "core.fsmonitor=false", "status", "--porcelain"])
        if report["source_changed_during_run"] or (started and not report.get("container_removed")):
            report["passed"] = False
            report["error"] = "Source changed or disposable container cleanup failed"
        (output / "report.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report, indent=2))
    if not report["passed"]:
        raise RuntimeError(report.get("error", "Authentication check failed"))


if __name__ == "__main__":
    main()
