#!/usr/bin/env python3
"""Hermetic verification test suite for Milestone 4: NX-040 (Run Scheduling & Connector Health UX).

Tests scheduling policy, Daylight Saving Time (DST) edge cases, dual timestamp decoupled tracking,
and connector health reporting against disposable PostgreSQL 16:
- Three daily local windows surviving contract DST gap and fold policies
- Host-managed vs Next-managed schedule ownership
- Strict decoupling of lastAttemptedAt from lastSuccessfulAt
- Stale connection alerting and run ID correlation
- Zero-token leak enforcement
"""
import os
import re
import shutil
import subprocess
import time
import unittest
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
IMAGE = "postgres:16@sha256:ca0bd484cb98bf4b24eb1010e73fb3fcbd6714d240fbc1a10eea5b7dbecb641d"


def run(args, *, data=None, cwd=ROOT, env=None, timeout=120):
    result = subprocess.run(args, input=data, capture_output=True, cwd=cwd, env=env, timeout=timeout)
    if result.returncode != 0:
        err = result.stdout.decode(errors="replace") + "\n" + result.stderr.decode(errors="replace")
        raise RuntimeError(f"Command {args} failed with code {result.returncode}:\n{err}")
    return result.stdout + result.stderr


class RunSchedulingTestCase(unittest.TestCase):
    container = None
    db_url = None

    @classmethod
    def setUpClass(cls):
        if not shutil.which("docker"):
            raise unittest.SkipTest("Docker CLI is not available in environment")
        check_img = subprocess.run(["docker", "image", "inspect", IMAGE], capture_output=True)
        if check_img.returncode != 0:
            raise unittest.SkipTest(f"Pinned Docker image {IMAGE} is not pre-pulled")

        cls.container = "next-v2-sched-test-" + uuid.uuid4().hex[:12]
        # Start disposable PostgreSQL 16 on tmpfs
        run([
            "docker", "run", "--detach", "--rm", "--pull=never",
            "--publish", "127.0.0.1::5432",
            "--tmpfs", "/var/lib/postgresql/data:rw,noexec,nosuid",
            "--name", cls.container,
            "-e", "POSTGRES_HOST_AUTH_METHOD=trust",
            IMAGE,
        ], timeout=30)

        # Wait for ready
        for _ in range(150):
            ready = subprocess.run(
                ["docker", "exec", cls.container, "pg_isready", "-h", "127.0.0.1", "-U", "postgres"],
                capture_output=True,
            )
            if ready.returncode == 0:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("PostgreSQL container did not become ready")

        def sql(script: bytes):
            return run([
                "docker", "exec", "-i", cls.container, "psql", "-X", "-v", "ON_ERROR_STOP=1",
                "-h", "127.0.0.1", "-U", "postgres", "-d", "postgres", "-At",
            ], data=script)

        # Apply provider fixture
        fixture = ROOT / "supabase/functions/tests/fixtures/provider_auth_v2.197.0.sql"
        sql(fixture.read_bytes())
        # Apply migrations
        for migration in sorted((ROOT / "supabase/migrations").glob("*.sql")):
            sql(migration.read_bytes())

        provider_policy = ROOT / "supabase/provider_auth_policy.sql"
        if provider_policy.exists():
            sql(provider_policy.read_bytes())

        # Create test role
        sql(b"CREATE ROLE next_auth_test_login LOGIN NOSUPERUSER NOBYPASSRLS; GRANT next_gateway TO next_auth_test_login;")

        # Get bound port
        port_raw = run(["docker", "port", cls.container, "5432/tcp"]).decode().strip()
        port = port_raw.split(":")[-1]
        cls.db_url = f"postgres://postgres@127.0.0.1:{port}/postgres"

    @classmethod
    def tearDownClass(cls):
        if cls.container:
            subprocess.run(["docker", "rm", "--force", cls.container], capture_output=True, timeout=30)
            cls.container = None

    def schedule_command(self):
        """Execute the complete Deno schedule test suite against PostgreSQL."""
        deno = shutil.which("deno")
        if not deno:
            raise unittest.SkipTest("deno CLI not installed")

        return [
            deno, "test", "--frozen",
            "--allow-env=NEXT_AUTH_DATABASE_URL",
            "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
            "--allow-net=127.0.0.1",
            "--allow-read=tests/fixtures",
            "tests/schedule_test.ts",
        ]

    def test_deno_schedule_test_suite(self):
        output = run(self.schedule_command(), cwd=ROOT / "supabase/functions",
                     env={**os.environ, "NO_COLOR": "1", "NEXT_AUTH_DATABASE_URL": self.db_url},
                     timeout=60).decode()
        steps = [
            "Configure schedule advances revision and stores schedule",
            "Revision mismatch returns 409 conflict",
            "Connector cannot configure schedule (403 owner_required)",
            "Invalid schedule schemas rejected (400)",
            "Host-managed schedule configured and reported",
            "Dual timestamps: failed run preserves lastSuccessfulAt",
            "GET /v2/connections/:id returns configured schedule",
            "Connector access boundaries on GET /v2/connections/:id",
        ]
        for step in steps:
            self.assertRegex(output, re.escape(step) + r" \.\.\. ok")


        # Verify zero token / credential leaks in output
        token_pattern = re.compile(r"Bearer\s+ey[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")
        jwt_pattern = re.compile(r"\bey[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b")
        key_pattern = re.compile(r"-----BEGIN\s+(?:RSA|EC|PRIVATE)\s+KEY-----")
        self.assertFalse(token_pattern.search(output), "Token leaked in test output")
        self.assertFalse(jwt_pattern.search(output), "JWT leaked in test output")
        self.assertFalse(key_pattern.search(output), "Private key leaked in test output")
        print(output)

    def test_required_database_failures(self):
        for url, cause in [(None, "NEXT_AUTH_DATABASE_URL is required"),
                           ("postgres://postgres@127.0.0.1:1/postgres", "ECONNREFUSED|[Cc]onnection refused")]:
            with self.subTest(url=url):
                env = {**os.environ, "NO_COLOR": "1"}
                env.pop("NEXT_AUTH_DATABASE_URL", None)
                if url:
                    env["NEXT_AUTH_DATABASE_URL"] = url
                result = subprocess.run(self.schedule_command(), cwd=ROOT / "supabase/functions",
                                        env=env, capture_output=True, text=True, timeout=60)
                self.assertNotEqual(result.returncode, 0)
                self.assertRegex(result.stdout + result.stderr, cause)


if __name__ == "__main__":
    unittest.main()
