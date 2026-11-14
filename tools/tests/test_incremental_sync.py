#!/usr/bin/env python3
"""Automated Acceptance Verification Suite for NX-013 (Incremental Sync & Offline Protocol).

Verifies the 4 acceptance criteria for NX-013 in Next V2:
1. Pagination loses no changes during concurrent writes.
2. Offline creates retain identity after acknowledgment.
3. Delete-versus-update conflict defined and tested.
4. Resync cannot resurrect deleted tasks.

Zero credential leaks: uses ephemeral Docker PostgreSQL 16 on loopback tmpfs
with automatic guaranteed cleanup.
"""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import time
import unittest

REPO_ROOT = Path(__file__).resolve().parents[2]
IMAGE = "postgres:16@sha256:ca0bd484cb98bf4b24eb1010e73fb3fcbd6714d240fbc1a10eea5b7dbecb641d"


class TestIncrementalSync(unittest.TestCase):
    """E2E and contract verification for NX-013 Incremental Sync & Offline Protocol."""

    container_name = None
    db_url = None
    managed_container = False

    @classmethod
    def setUpClass(cls):
        """Provision ephemeral PostgreSQL 16 container and apply migrations."""
        existing_url = os.environ.get("NEXT_AUTH_DATABASE_URL")
        if existing_url:
            cls.db_url = existing_url
            return

        if not shutil.which("docker"):
            raise unittest.SkipTest("Docker CLI is not available in environment")
        check_img = subprocess.run(["docker", "image", "inspect", IMAGE], capture_output=True)
        if check_img.returncode != 0:
            raise unittest.SkipTest(f"Pinned Docker image {IMAGE} is not pre-pulled")

        cls.container_name = f"next-sync-test-{os.getpid()}-{int(time.time())}"
        run_cmd = [
            "docker", "run", "--detach", "--rm", "--pull=never",
            "--publish", "127.0.0.1::5432",
            "--tmpfs", "/var/lib/postgresql/data:rw,noexec,nosuid",
            "--name", cls.container_name,
            "-e", "POSTGRES_HOST_AUTH_METHOD=trust",
            IMAGE,
        ]
        res = subprocess.run(run_cmd, capture_output=True, text=True, check=True)
        cls.managed_container = True

        # Wait for database readiness
        for _ in range(150):
            ready = subprocess.run(
                ["docker", "exec", cls.container_name, "pg_isready", "-h", "127.0.0.1", "-U", "postgres"],
                capture_output=True,
            )
            if ready.returncode == 0:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("Disposable PostgreSQL failed to become ready")

        # Apply fixtures and migrations
        def exec_sql(data: bytes):
            p = subprocess.Popen(
                ["docker", "exec", "-i", cls.container_name, "psql", "-v", "ON_ERROR_STOP=1",
                 "-h", "127.0.0.1", "-U", "postgres", "-d", "postgres", "-At"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            out, err = p.communicate(input=data)
            if p.returncode != 0:
                raise RuntimeError(f"psql failed: {err.decode('utf-8', errors='replace')}")
            return out

        fixture = REPO_ROOT / "supabase/functions/tests/fixtures/provider_auth_v2.197.0.sql"
        exec_sql(fixture.read_bytes())

        for migration in sorted((REPO_ROOT / "supabase/migrations").glob("*.sql")):
            exec_sql(migration.read_bytes())

        policy = REPO_ROOT / "supabase/provider_auth_policy.sql"
        if policy.exists():
            exec_sql(policy.read_bytes())

        exec_sql(b"CREATE ROLE next_auth_test_login LOGIN NOSUPERUSER NOBYPASSRLS; GRANT next_gateway TO next_auth_test_login;")

        port_out = subprocess.check_output(["docker", "port", cls.container_name, "5432/tcp"], text=True).strip()
        port = port_out.split(":")[-1]
        cls.db_url = f"postgres://postgres@127.0.0.1:{port}/postgres"

        # Run the full Deno sync test suite against the disposable database
        deno_bin = shutil.which("deno") or "/opt/homebrew/bin/deno"
        cmd = [
            deno_bin, "test", "--frozen",
            "--allow-env=NEXT_AUTH_DATABASE_URL,NEXT_SYNC_CURSOR_SECRET,NEXT_SYNC_CURSOR_PREVIOUS_SECRET",
            "--ignore-env=PGPASSWORD,PGMAX,PGSSL,PGSSLNEGOTIATION,PGIDLE_TIMEOUT,PGCONNECT_TIMEOUT,PGMAX_LIFETIME,PGMAX_PIPELINE,PGBACKOFF,PGKEEP_ALIVE,PGPREPARE,PGDEBUG,PGFETCH_TYPES,PGPUBLICATIONS,PGTARGET_SESSION_ATTRS,PGAPPNAME,PGTARGETSESSIONATTRS",
            "--allow-net=127.0.0.1",
            "--allow-read=tests/fixtures",
            "tests/postgres_sync_test.ts",
        ]
        env = os.environ.copy()
        env["NEXT_SYNC_CURSOR_SECRET"] = os.urandom(32).hex()
        env.pop("NEXT_SYNC_CURSOR_PREVIOUS_SECRET", None)
        env["NEXT_AUTH_DATABASE_URL"] = cls.db_url
        env["NO_COLOR"] = "1"
        functions_dir = REPO_ROOT / "supabase/functions"
        res = subprocess.run(cmd, cwd=functions_dir, env=env, capture_output=True, text=True)
        cls.deno_result = res
        cls.clean_output = re.sub(r"\x1b\[[0-9;]*[a-zA-Z]", "", res.stdout + res.stderr)

    @classmethod
    def tearDownClass(cls):
        """Tear down disposable PostgreSQL container."""
        if cls.managed_container and cls.container_name:
            subprocess.run(["docker", "rm", "--force", cls.container_name], capture_output=True)

    def test_pagination_loses_no_changes_during_concurrent_writes(self):
        """Acceptance Criterion 1: Pagination loses no changes during concurrent writes."""
        self.assertEqual(self.deno_result.returncode, 0, f"Suite failed: {self.clean_output}")
        self.assertIn("AC1: pagination loses no changes during concurrent writes ... ok", self.clean_output)

    def test_offline_creates_retain_identity_after_acknowledgment(self):
        """Acceptance Criterion 2: Offline creates retain identity after acknowledgment."""
        self.assertEqual(self.deno_result.returncode, 0, f"Suite failed: {self.clean_output}")
        self.assertIn("AC2: offline creates retain identity after acknowledgment ... ok", self.clean_output)

    def test_delete_versus_update_conflict_defined(self):
        """Acceptance Criterion 3: Delete-versus-update conflict defined and tested."""
        self.assertEqual(self.deno_result.returncode, 0, f"Suite failed: {self.clean_output}")
        self.assertIn("AC3: delete-versus-update conflict defined and tested ... ok", self.clean_output)

    def test_resync_cannot_resurrect_deleted_tasks(self):
        """Acceptance Criterion 4: Resync cannot resurrect deleted tasks."""
        self.assertEqual(self.deno_result.returncode, 0, f"Suite failed: {self.clean_output}")
        self.assertIn("AC4: resync cannot resurrect deleted tasks ... ok", self.clean_output)

    def test_cursor_expiration_and_security(self):
        """Verify cursor 90-day expiration, sequence floor check, and security checks."""
        self.assertEqual(self.deno_result.returncode, 0, f"Suite failed: {self.clean_output}")
        self.assertIn("cursor expiration: 90-day time boundary and sequence floor trigger HTTP 410 ... ok", self.clean_output)
        self.assertIn("security: HMAC signature forgery and cross-workspace access rejected ... ok", self.clean_output)

    def test_snapshot_leases_and_pagination(self):
        """Verify 24h lease creation, pagination, and expiration on GET /v2/snapshot."""
        self.assertEqual(self.deno_result.returncode, 0, f"Suite failed: {self.clean_output}")
        self.assertIn("snapshot leases: 24h lease creation, pagination, and expiration ... ok", self.clean_output)


if __name__ == "__main__":
    unittest.main()
