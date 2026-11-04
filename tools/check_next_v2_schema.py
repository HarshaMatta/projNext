#!/usr/bin/env python3
"""Run actual PostgreSQL migrations, synthetic assertions, and dump/restore offline.

Requires Docker and the pinned local image; never pulls images, exposes a port, mounts
a checkout/vault, or connects to Supabase. The auth.users table is an interface fixture.
"""
import argparse
import hashlib
import json
import subprocess
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IMAGE = "postgres:16@sha256:ca0bd484cb98bf4b24eb1010e73fb3fcbd6714d240fbc1a10eea5b7dbecb641d"


def run(args, *, data=None, timeout=120):
    p = subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    if p.returncode:
        raise RuntimeError(f"{args[0:4]} exited {p.returncode}: {p.stderr.decode(errors='replace')[-8000:]}")
    return p.stdout


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output-dir", type=Path, required=True)
    ap.add_argument("--allow-dirty", action="store_true", help="Development only; final evidence requires clean source")
    ap.add_argument("--image", default=IMAGE, help="Existing local PostgreSQL16 image; no network pull")
    args = ap.parse_args()
    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    container = "next-v2-schema-" + uuid.uuid4().hex[:12]
    source_sha = run(["git", "-c", "core.fsmonitor=false", "rev-parse", "HEAD"]).decode().strip()
    initial_status = run(["git", "-c", "core.fsmonitor=false", "status", "--porcelain"])
    source_dirty = bool(initial_status)
    report = {"source_sha": source_sha, "source_dirty": source_dirty, "image": args.image,
              "network": "none", "ports": [], "host_mounts": [], "data_storage": "container-only tmpfs", "auth_service_tested": False, "passed": False}
    started = False

    def sql(database, script):
        return run(["docker", "exec", "-i", container, "psql", "-X", "-v", "ON_ERROR_STOP=1",
                    "-h", "127.0.0.1", "-U", "postgres", "-d", database, "-At"], data=script.encode())

    def state(database):
        names = sql(database, "SELECT tablename FROM pg_tables WHERE schemaname='next_private' ORDER BY tablename;").decode().splitlines()
        # Fixed migration-created identifiers only. No user input is interpolated.
        parts = [f"SELECT '{n}' AS name,(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),'[]'::jsonb) FROM next_private.{n} t) AS rows" for n in names]
        return sql(database, "SELECT jsonb_object_agg(name,rows) FROM (" + " UNION ALL ".join(parts) + ") s;")

    migrations = [(p, p.read_bytes()) for p in sorted((ROOT / "supabase/migrations").glob("*.sql"))]
    report["migrations"] = [{"name": p.name, "sha256": hashlib.sha256(data).hexdigest()} for p, data in migrations]
    try:
        if source_dirty and not args.allow_dirty:
            raise RuntimeError("Final schema evidence requires a clean source commit")
        run(["docker", "run", "--detach", "--rm", "--pull=never", "--network", "none", "--tmpfs", "/var/lib/postgresql/data:rw,noexec,nosuid", "--name", container,
             "-e", "POSTGRES_HOST_AUTH_METHOD=trust", args.image], timeout=30)
        started = True
        # The entrypoint bootstrap server accepts Unix sockets before it restarts.
        # Only the final server listens on TCP; do not mistake bootstrap for readiness.
        for _ in range(100):
            ready = subprocess.run(["docker", "exec", container, "pg_isready", "-h", "127.0.0.1", "-U", "postgres"], capture_output=True)
            if ready.returncode == 0:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("Disposable PostgreSQL did not become ready")
        sql("postgres", "CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE DATABASE next_source; CREATE DATABASE next_restored;")
        sql("next_source", """CREATE SCHEMA auth; CREATE TABLE auth.users(id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
CREATE SCHEMA next_meta;
CREATE TABLE next_meta.migrations(name text PRIMARY KEY,sha256 text NOT NULL);""")
        def apply_migrations(items):
            applied = 0
            for p, data in items:
                existing = sql("next_source", f"SELECT sha256 FROM next_meta.migrations WHERE name='{p.name}';").decode().strip()
                digest = hashlib.sha256(data).hexdigest()
                if existing:
                    if existing != digest:
                        raise RuntimeError("Applied migration hash changed: " + p.name)
                    continue
                script = data.decode().rstrip()
                if not script.endswith("COMMIT;") or script.count("COMMIT;") != 1:
                    raise RuntimeError("Each forward migration must have one final COMMIT")
                ledger = f"INSERT INTO next_meta.migrations VALUES ('{p.name}','{digest}');"
                log = sql("next_source", script[:-len("COMMIT;")] + ledger + "\nCOMMIT;")
                (output / (p.stem + ".log")).write_bytes(log)
                applied += 1
            return applied
        report["migrations_applied"] = apply_migrations(migrations)
        report["migration_repeat_noop"] = apply_migrations(migrations) == 0
        if not report["migration_repeat_noop"]:
            raise RuntimeError("Re-running migrations was not a no-op")
        try:
            apply_migrations([(migrations[0][0],migrations[0][1] + b"\n-- altered migration")])
        except RuntimeError as exc:
            if "Applied migration hash changed" not in str(exc):
                raise
        else:
            raise RuntimeError("Changed applied migration hash was not rejected")
        report["migration_hash_drift_rejected"] = True
        fixture = (ROOT / "supabase/tests/fixtures.sql").read_text()
        assertions = (ROOT / "supabase/tests/assertions.sql").read_text()
        report["fixture_sha256"] = hashlib.sha256(fixture.encode()).hexdigest()
        report["assertions_sha256"] = hashlib.sha256(assertions.encode()).hexdigest()
        (output / "fixtures.log").write_bytes(sql("next_source", fixture))
        (output / "assertions.log").write_bytes(sql("next_source", assertions))
        report["assertion_calls"] = assertions.count("SELECT pg_temp.require(") + assertions.count("SELECT pg_temp.expect_error(")
        before = state("next_source")
        dump = run(["docker", "exec", container, "pg_dump", "-h", "127.0.0.1", "-U", "postgres", "-d", "next_source", "-Fc",
                    "-n", "auth", "-n", "next_private", "-n", "next_meta"])
        (output / "synthetic-backup.dump").write_bytes(dump)
        report["backup_sha256"] = hashlib.sha256(dump).hexdigest()
        run(["docker", "exec", "-i", container, "pg_restore", "-h", "127.0.0.1", "-U", "postgres", "-d", "next_restored",
             "--no-owner", "--exit-on-error"], data=dump)
        after = state("next_restored")
        if before != after:
            raise RuntimeError("Restored synthetic relational state differs from source")
        report["restored_state_sha256"] = hashlib.sha256(after).hexdigest()
        security = """SET ROLE next_gateway;
SELECT set_config('next.subject','11111111-1111-4111-8111-111111111111',false),
set_config('next.workspace','workspace-a',false);
SELECT count(*) FROM next_private.tasks;
SELECT count(*) FROM next_private.tasks WHERE id='task-b';"""
        if sql("next_source", security) != sql("next_restored", security):
            raise RuntimeError("Restored RLS behavior differs from source")
        report["server_version"] = sql("next_source", "SHOW server_version;").decode().strip()
        report["restore_exact"] = True
        report["passed"] = True
    except Exception as exc:
        if started:
            logs = subprocess.run(["docker", "logs", container], capture_output=True, timeout=15)
            (output / "container.log").write_bytes(logs.stdout + logs.stderr)
        report["error"] = str(exc)
        raise
    finally:
        if started:
            stopped = subprocess.run(["docker", "rm", "--force", container], capture_output=True, timeout=30)
            report["container_removed"] = stopped.returncode == 0
        report["source_changed_during_run"] = source_sha != run(["git", "rev-parse", "HEAD"]).decode().strip() or initial_status != run(["git", "-c", "core.fsmonitor=false", "status", "--porcelain"])
        if report["source_changed_during_run"] or (started and not report.get("container_removed")):
            report["passed"] = False
            report["error"] = "Source changed or disposable container cleanup failed"
        (output / "report.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report, indent=2))
    if not report["passed"]:
        raise RuntimeError(report.get("error","Schema check failed"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
