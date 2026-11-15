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
    parser.add_argument("--native-title-replay", action="store_true", help="Exercise the Swift engine against the local PostgreSQL-backed router (macOS)")
    args = parser.parse_args()
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    source_sha = run(["git", "rev-parse", "HEAD"]).decode().strip()
    initial_status = run(["git", "-c", "core.fsmonitor=false", "status", "--porcelain"])
    container = "next-v2-auth-" + uuid.uuid4().hex[:12]
    report = {"source_sha": source_sha, "source_dirty": bool(initial_status),
              "image": IMAGE, "bind": "127.0.0.1 ephemeral", "host_mounts": [],
              "data_storage": "container-only tmpfs", "provider_baseline": "supabase/auth v2.197.0 metadata fixture",
              "live_auth_tested": False, "passed": False}
    started = False

    def sql(script):
        return run(["docker", "exec", "-i", container, "psql", "-X", "-v", "ON_ERROR_STOP=1",
                    "-h", "127.0.0.1", "-U", "postgres", "-d", "postgres", "-At"], data=script)

    try:
        if initial_status and not args.allow_dirty:
            raise RuntimeError("Final authentication evidence requires a clean source commit")
        run(["docker", "run", "--detach", "--rm", "--pull=never", "--publish", "127.0.0.1::5432",
             "--tmpfs", "/var/lib/postgresql/data:rw,noexec,nosuid", "--name", container,
             "-e", "POSTGRES_HOST_AUTH_METHOD=trust", IMAGE], timeout=30)
        started = True
        for _ in range(150):
            ready = subprocess.run(["docker", "exec", container, "pg_isready", "-h", "127.0.0.1", "-U", "postgres"], capture_output=True)
            if ready.returncode == 0:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("Disposable PostgreSQL did not become ready")
        fixture = ROOT / "supabase/functions/tests/fixtures/provider_auth_v2.197.0.sql"
        sql(fixture.read_bytes())
        report["provider_fixture_sha256"] = hashlib.sha256(fixture.read_bytes()).hexdigest()
        provider_policy = ROOT / "supabase/provider_auth_policy.sql"
        if provider_policy.exists():
            report["provider_policy_sha256"] = hashlib.sha256(provider_policy.read_bytes()).hexdigest()
        report["migrations"] = []
        for migration in sorted((ROOT / "supabase/migrations").glob("*.sql")):
            data = migration.read_bytes()
            report["migrations"].append({"name": migration.name, "sha256": hashlib.sha256(data).hexdigest()})
            (output / (migration.stem + ".log")).write_bytes(sql(data))
        sql(b"CREATE ROLE next_auth_test_login LOGIN NOSUPERUSER NOBYPASSRLS; GRANT next_gateway TO next_auth_test_login;")
        port = run(["docker", "port", container, "5432/tcp"]).decode().strip()
        if not port.startswith("127.0.0.1:") or not port.split(":")[-1].isdigit():
            raise RuntimeError("Expected loopback-only ephemeral database binding")
        env = os.environ.copy()
        env["NEXT_SYNC_CURSOR_SECRET"] = os.urandom(32).hex()
        env.pop("NEXT_SYNC_CURSOR_PREVIOUS_SECRET", None)
        env["NEXT_AUTH_DATABASE_URL"] = "postgres://postgres@" + port + "/postgres"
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
                "tests/mcp_test.ts", "tests/schedule_test.ts",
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
        if args.native_title_replay:
            env["NEXT_NATIVE_TITLE_REPLAY"] = "1"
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
                      timeout=600 if name == "mcp" and args.native_title_replay else 120)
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
