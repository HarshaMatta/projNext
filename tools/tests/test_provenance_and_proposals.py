#!/usr/bin/env python3
"""Hermetic verification test suite for Milestone 2: NX-014 (Provenance, Proposals & Sync-Run Receipts).

Tests all 4 acceptance criteria against PostgreSQL 16 container:
1. Sources never grant authority outside connection scope
2. Absence from summary never means delete
3. Undo uses version checks and preserves later edits
4. Last successful run distinguished from last attempt
"""
import hashlib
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


class ProvenanceAndProposalsTestCase(unittest.TestCase):
    container = None
    db_url = None

    @classmethod
    def setUpClass(cls):
        if not shutil.which("docker"):
            raise unittest.SkipTest("Docker CLI is not available in environment")
        check_img = subprocess.run(["docker", "image", "inspect", IMAGE], capture_output=True)
        if check_img.returncode != 0:
            raise unittest.SkipTest(f"Pinned Docker image {IMAGE} is not pre-pulled")

        cls.container = "next-v2-m2-test-" + uuid.uuid4().hex[:12]
        # Start disposable PostgreSQL 16 on tmpfs
        run([
            "docker", "run", "--detach", "--rm", "--pull=never",
            "--publish", "127.0.0.1::5432",
            "--tmpfs", "/var/lib/postgresql/data:rw,noexec,nosuid",
            "--name", cls.container,
            "-e", "POSTGRES_HOST_AUTH_METHOD=trust",
            IMAGE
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
                "-h", "127.0.0.1", "-U", "postgres", "-d", "postgres", "-At"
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

    def test_deno_provenance_and_proposals_test_suite(self):
        """Execute the comprehensive Deno test suite covering AC1 - AC4 against real PostgreSQL."""
        functions_dir = ROOT / "supabase/functions"
        env = os.environ.copy()
        env["NEXT_AUTH_DATABASE_URL"] = self.db_url
        env["NO_COLOR"] = "1"

        deno = "deno"
        if Path("/opt/homebrew/bin/deno").exists():
            deno = "/opt/homebrew/bin/deno"

        # 1. Typecheck
        run([
            deno, "check", "--frozen",
            "tests/postgres_provenance_and_proposals_test.ts"
        ], cwd=functions_dir, env=env)

        # 2. Test Execution
        test_out = run([
            deno, "test", "--frozen",
            "--allow-env=NEXT_AUTH_DATABASE_URL",
            "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
            "--allow-net=127.0.0.1",
            "--allow-read=tests/fixtures",
            "tests/postgres_provenance_and_proposals_test.ts"
        ], cwd=functions_dir, env=env)

        test_text = test_out.decode()
        self.assertIn("AC1: Sources never grant authority outside connection scope", test_text)
        self.assertIn("AC2: Absence from summary never means delete", test_text)
        self.assertIn("AC3: Undo uses version checks and preserves later edits", test_text)
        self.assertIn("AC4: Last successful run distinguished from last attempt", test_text)
        self.assertIn("ok | 1 passed (4 steps)", test_text)

        # 3. Zero-token leak detection
        token_pattern = re.compile(r"Bearer\s+ey[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")
        jwt_pattern = re.compile(r"\bey[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b")
        key_pattern = re.compile(r"-----BEGIN\s+(?:RSA|EC|PRIVATE)\s+KEY-----")

        self.assertFalse(token_pattern.search(test_text), "Bearer token leak detected in test logs")
        self.assertFalse(jwt_pattern.search(test_text), "Raw JWT leak detected in test logs")
        self.assertFalse(key_pattern.search(test_text), "Private key leak detected in test logs")


if __name__ == "__main__":
    unittest.main()
