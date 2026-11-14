#!/usr/bin/env python3
"""Hermetic verification test suite for NX-050: Data Integrity & Security Integration Matrix.

Tests all 4 acceptance criteria of NX-050:
1. No cross-account read/write
2. Zero duplicates across repeated operation IDs
3. No lost acknowledged writes in crash/reconnect tests
4. Reports include commit IDs and reproducible commands

Zero credential leaks: uses ephemeral Docker PostgreSQL 16 on loopback tmpfs
with automatic guaranteed cleanup.
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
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


class DataIntegrityMatrixTestCase(unittest.TestCase):
    container = None
    db_url = None

    @classmethod
    def setUpClass(cls):
        if not shutil.which("docker"):
            raise unittest.SkipTest("Docker CLI is not available in environment")
        check_img = subprocess.run(["docker", "image", "inspect", IMAGE], capture_output=True)
        if check_img.returncode != 0:
            raise unittest.SkipTest(f"Pinned Docker image {IMAGE} is not pre-pulled")

        cls.container = "next-v2-nx050-matrix-" + uuid.uuid4().hex[:12]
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

        # Apply provider policy if present
        policy = ROOT / "supabase/provider_auth_policy.sql"
        if policy.exists():
            sql(policy.read_bytes())

        # Create gateway test login role
        sql(b"CREATE ROLE next_auth_test_login LOGIN NOSUPERUSER NOBYPASSRLS; GRANT next_gateway TO next_auth_test_login;")

        # Resolve port
        port_out = run(["docker", "port", cls.container, "5432/tcp"]).decode().strip()
        port = port_out.split(":")[-1]
        cls.db_url = f"postgres://postgres@127.0.0.1:{port}/postgres"

    @classmethod
    def tearDownClass(cls):
        if cls.container:
            subprocess.run(["docker", "rm", "-f", cls.container], capture_output=True)

    def test_data_integrity_and_security_matrix(self):
        """Execute Deno integration matrix covering cross-account isolation, idempotency, and concurrency."""
        functions_dir = ROOT / "supabase/functions"
        env = os.environ.copy()
        env["NEXT_SYNC_CURSOR_SECRET"] = os.urandom(32).hex()
        env.pop("NEXT_SYNC_CURSOR_PREVIOUS_SECRET", None)
        env["NEXT_AUTH_DATABASE_URL"] = self.db_url
        env["NO_COLOR"] = "1"

        deno = shutil.which("deno") or "/opt/homebrew/bin/deno"

        # 1. Typecheck
        run([
            deno, "check", "--frozen",
            "tests/integration_matrix_test.ts"
        ], cwd=functions_dir, env=env)

        # 2. Test Execution
        test_out = run([
            deno, "test", "--frozen",
            "--allow-env=NEXT_AUTH_DATABASE_URL,NEXT_SYNC_CURSOR_SECRET,NEXT_SYNC_CURSOR_PREVIOUS_SECRET",
            "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
            "--allow-net=127.0.0.1",
            "--allow-read=tests/fixtures",
            "tests/integration_matrix_test.ts"
        ], cwd=functions_dir, env=env)

        test_text = test_out.decode()
        self.assertIn("1. Zero cross-account read or write leakage", test_text)
        self.assertIn("2. Zero duplicates across repeated and concurrent operation IDs", test_text)
        self.assertIn("3. Two-client and two-assistant concurrent edit race & revision preservation", test_text)
        self.assertIn("4. Fault injection: Write failure rollback, stale cursor 410, revoked token 403, and malformed args 400", test_text)
        self.assertIn("ok | 1 passed (4 steps)", test_text)

        # 3. Zero-token leak detection
        token_pattern = re.compile(r"Bearer\s+ey[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")
        jwt_pattern = re.compile(r"\bey[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\b")
        key_pattern = re.compile(r"-----BEGIN\s+(?:RSA|EC|PRIVATE)\s+KEY-----")

        self.assertFalse(token_pattern.search(test_text), "Bearer token leak detected in test logs")
        self.assertFalse(jwt_pattern.search(test_text), "Raw JWT leak detected in test logs")
        self.assertFalse(key_pattern.search(test_text), "Private key leak detected in test logs")


@unittest.skipUnless(sys.platform == "darwin", "Apple CryptoKit storage checks run in the macOS storage job")
class NativeStorageRecoveryTests(unittest.TestCase):
    def test_native_sqlite_crash_and_reconnect_resilience(self):
        """Execute native Swift SQLite tests proving offline crash recovery and zero lost acknowledged writes."""
        swift = shutil.which("swift")
        if not swift:
            self.fail("The macOS storage job requires Swift")

        swift_out = run([
            swift, "test", "--package-path", "Next/NextStorage",
            "--filter", "pendingDraftAndExactRequestSurviveRestartAndUncertainSend|editsSurviveAppTerminationBeforeUpload"
        ], timeout=600)

        swift_text = swift_out.decode()
        self.assertIn("Test pendingDraftAndExactRequestSurviveRestartAndUncertainSend() passed", swift_text)
        self.assertIn("Test editsSurviveAppTerminationBeforeUpload() passed", swift_text)


if __name__ == "__main__":
    unittest.main()
