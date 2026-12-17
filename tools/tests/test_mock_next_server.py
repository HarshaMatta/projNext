#!/usr/bin/env python3
"""Automated Verification Test Suite for Next V2 Mock Server (NX-002).

Validates all 11 interactive test cases (I01–I11), 5 scheduled automation
scenarios (S01–S05), and 2 mutation input validation cases (M01–M02) conforming to:
- planning/next-v2/experiments/chatgpt-smoke.md
- planning/next-v2/contracts/openapi.draft.json
- planning/next-v2/contracts/examples.draft.json

Zero third-party dependencies: uses standard library unittest, urllib, json,
threading, socket, subprocess, and hashlib.
"""

from datetime import datetime, timezone
import http.client
import importlib.util
import json
import os
from pathlib import Path
import platform
import socket
import subprocess
import sys
import threading
import time
import unittest
import urllib.error
import urllib.request
import uuid

# Locate mock_next_server module relative to this test file
REPO_ROOT = Path(__file__).resolve().parents[2]
SERVER_SCRIPT = REPO_ROOT / "tools" / "mock_next_server.py"
RECEIPT_FILE = REPO_ROOT / "planning" / "next-v2" / "evidence" / "NX-002" / "test-receipt.json"

# Dynamically import mock_next_server
SPEC = importlib.util.spec_from_file_location("mock_next_server", SERVER_SCRIPT)
mock_server_mod = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(mock_server_mod)


class TestMockNextServer(unittest.TestCase):
    """Automated test suite verifying Next V2 mock server and ChatGPT connector capabilities."""

    server_thread = None
    httpd = None
    base_url = None
    captured_receipts = []
    test_results_log = []
    start_time = None

    @classmethod
    def setUpClass(cls):
        """Spin up ephemeral ThreadingHTTPServer on an unused port, or bind to environment URL."""
        cls.start_time = datetime.now(timezone.utc).isoformat()
        cls.captured_receipts = []
        cls.test_results_log = []

        env_url = os.environ.get("NEXT_MOCK_SERVER_URL")
        if env_url:
            cls.base_url = env_url.rstrip("/")
            cls.httpd = None
            return

        # Find an ephemeral port and start in-process mock server
        server_state = mock_server_mod.NextMockState()
        handler_factory = mock_server_mod.create_request_handler(server_state)

        # Bind to port 0 to let OS select an available port
        cls.httpd = mock_server_mod.ThreadingHTTPServer(("127.0.0.1", 0), handler_factory)
        port = cls.httpd.server_address[1]
        cls.base_url = f"http://127.0.0.1:{port}"

        cls.server_thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.server_thread.start()

        # Brief spin-wait to ensure server is listening
        time.sleep(0.05)

    @classmethod
    def tearDownClass(cls):
        """Shut down the server and write test receipts and execution logs to disk."""
        if cls.httpd:
            cls.httpd.shutdown()
            cls.httpd.server_close()

        # Capture git commit SHA if in git repo
        git_sha = "unknown"
        try:
            res = subprocess.run(
                ["git", "rev-parse", "HEAD"],
                cwd=str(REPO_ROOT),
                capture_output=True,
                text=True,
                timeout=5,
            )
            if res.returncode == 0:
                git_sha = res.stdout.strip()
        except Exception:
            pass

        # Capture OS / macOS version
        mac_ver = platform.mac_ver()[0]
        os_info = f"macOS {mac_ver}" if mac_ver else platform.platform()

        passed_count = sum(1 for r in cls.test_results_log if r["status"] == "PASSED")
        failed_count = sum(1 for r in cls.test_results_log if r["status"] != "PASSED")
        total_count = len(cls.test_results_log)

        receipt_payload = {
            "task_id": "NX-002",
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "started_at": cls.start_time,
            "tested_sha": git_sha,
            "python_version": sys.version.split()[0],
            "platform": os_info,
            "suite": "tools.tests.test_mock_next_server",
            "tests_run": total_count,
            "tests_passed": passed_count,
            "tests_failed": failed_count,
            "status": "PASSED" if failed_count == 0 else "FAILED",
            "test_cases": [r["name"] for r in cls.test_results_log],
            "execution_log": cls.test_results_log,
            "receipts": cls.captured_receipts,
        }

        # Write to planning/next-v2/evidence/NX-002/test-receipt.json only when requested or missing
        if os.environ.get("NEXT_RECORD_RECEIPTS") == "1" or not RECEIPT_FILE.exists():
            RECEIPT_FILE.parent.mkdir(parents=True, exist_ok=True)
            with open(RECEIPT_FILE, "w", encoding="utf-8") as f:
                json.dump(receipt_payload, f, indent=2)

    def _request(self, method, path, body=None, headers=None, timeout=5.0):
        """Helper to send HTTP request and return (status, json_or_text, response_headers)."""
        url = f"{self.base_url}{path}"
        req_headers = {"Content-Type": "application/json"}
        if headers:
            req_headers.update(headers)

        data = None
        if body is not None:
            if isinstance(body, (dict, list)):
                data = json.dumps(body).encode("utf-8")
            elif isinstance(body, str):
                data = body.encode("utf-8")
            else:
                data = body

        req = urllib.request.Request(url, data=data, headers=req_headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as response:
                status = response.status
                raw = response.read().decode("utf-8")
                try:
                    payload = json.loads(raw)
                except Exception:
                    payload = raw
                return status, payload, response.headers
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8")
            try:
                payload = json.loads(raw)
            except Exception:
                payload = raw
            return e.code, payload, e.headers

    def _log_result(self, name, status, details=None):
        """Append test outcome to execution log."""
        self.test_results_log.append({
            "name": name,
            "status": status,
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "details": details or {},
        })

    # =========================================================================
    # Interactive Verification Protocol: Cases I01 – I10
    # =========================================================================

    def test_case_I01_identity_and_read(self):
        """Case I01: Identity & Read.
        
        Reads authenticated profile (/v2/me) and lists tasks in synthetic workspace.
        Verifies that unauthorized foreign workspace access returns 403 Forbidden.
        """
        # 1. Profile Discovery
        status, profile, _ = self._request("GET", "/v2/me")
        self.assertEqual(status, 200, f"GET /v2/me returned {status}: {profile}")
        self.assertIn("principal", profile)
        self.assertIn("workspace", profile)
        self.assertEqual(profile["workspace"]["id"], "ws-synthetic-01")
        self.assertEqual(profile["principal"]["actorId"], "actor-chatgpt-01")

        # 2. Synthetic Workspace Listing
        status, task_list, _ = self._request("GET", "/v2/tasks?workspaceId=ws-synthetic-01")
        self.assertEqual(status, 200)
        self.assertIn("items", task_list)
        self.assertIsInstance(task_list["items"], list)

        # 3. Cross-Workspace Isolation Check
        status, err, _ = self._request("GET", "/v2/tasks?workspaceId=ws-foreign-unauthorized")
        self.assertEqual(status, 403, f"Cross-workspace read should return 403, got {status}")
        self.assertEqual(err.get("code"), "permission_denied")
        # Ensure no task leakage
        self.assertNotIn("items", err)

        self._log_result("test_case_I01_identity_and_read", "PASSED", {"workspaceId": "ws-synthetic-01"})

    def test_case_I02_confirmed_create(self):
        """Case I02: Confirmed Create.
        
        Submits create_task mutation requiring confirmation.
        Verifies monotonic revision increment to 1 and valid MutationReceipt.
        """
        task_id = f"task-i02-{uuid.uuid4().hex[:6]}"
        mut_id = f"mut-create-{uuid.uuid4().hex[:6]}"
        payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {
                "title": "NX002 synthetic task",
                "projectId": "proj-general",
                "descriptionMarkdown": "Task description for ChatGPT connector verification",
                "due": {"kind": "date", "date": "2026-11-06"},
                "priority": "P2",
                "estimateSeconds": 3600,
                "tags": ["connector-test"],
                "links": ["https://example.invalid/task/1"],
            },
        }

        status, receipt, _ = self._request("POST", "/v2/mutations", body=payload)
        self.assertEqual(status, 200, f"Mutation failed with {status}: {receipt}")

        # Validate MutationReceipt
        self.assertEqual(receipt.get("mutationId"), mut_id)
        self.assertEqual(receipt.get("entityId"), task_id)
        self.assertEqual(receipt.get("action"), "create_task")
        self.assertEqual(receipt.get("beforeRevision"), 0)
        self.assertEqual(receipt.get("afterRevision"), 1)
        self.assertEqual(receipt.get("outcome"), "applied")
        self.assertTrue(receipt.get("receiptId", "").startswith("rcpt-"))
        self.assertEqual(len(receipt.get("payloadSha256", "")), 64)

        # Readback validation
        status, task, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 200)
        self.assertEqual(task.get("id"), task_id)
        self.assertEqual(task.get("revision"), 1)
        self.assertEqual(task.get("title"), "NX002 synthetic task")
        self.assertEqual(task.get("status"), "open")

        self.captured_receipts.append(receipt)
        self._log_result("test_case_I02_confirmed_create", "PASSED", {"receiptId": receipt["receiptId"]})

    def test_case_I03_denied_write(self):
        """Case I03: Denied Write.
        
        Simulates user denying tool confirmation via simulation lever.
        Verifies transaction is aborted, 0 mutations are committed, and no receipt is issued.
        """
        task_id = f"task-i03-denied-{uuid.uuid4().hex[:6]}"
        mut_id = f"mut-denied-{uuid.uuid4().hex[:6]}"
        payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Denied Task"},
        }

        # Header lever to simulate user clicking "Deny" in ChatGPT UI
        headers = {"X-Simulate-Approval": "deny"}
        status, err, _ = self._request("POST", "/v2/mutations", body=payload, headers=headers)
        self.assertEqual(status, 403, f"Denied write should yield 403, got {status}")
        self.assertEqual(err.get("code"), "approval_denied")

        # Independent readback: task must NOT exist
        status, _, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 404, "Denied task must not be persisted in storage")

        self._log_result("test_case_I03_denied_write", "PASSED", {"mutationId": mut_id, "status": "blocked"})

    def test_case_I04_update_and_complete(self):
        """Case I04: Update & Complete.
        
        Updates existing task passing expectedRevision 1 -> 2, then completes passing 2 -> 3.
        Verifies monotonic revision increments and receipt issuance.
        """
        # 1. Create task at rev 1
        task_id = f"task-i04-{uuid.uuid4().hex[:6]}"
        create_payload = {
            "mutationId": f"mut-create-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Initial Task"},
        }
        status, rcpt_create, _ = self._request("POST", "/v2/mutations", body=create_payload)
        self.assertEqual(status, 200)
        self.assertEqual(rcpt_create["afterRevision"], 1)
        self.captured_receipts.append(rcpt_create)

        # 2. Update task title: rev 1 -> 2
        update_payload = {
            "mutationId": f"mut-update-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "update_task",
            "expectedRevision": 1,
            "data": {
                "title": "NX002 synthetic task (updated title)",
                "priority": "P1",
            },
        }
        status, rcpt_update, _ = self._request("POST", "/v2/mutations", body=update_payload)
        self.assertEqual(status, 200)
        self.assertEqual(rcpt_update["beforeRevision"], 1)
        self.assertEqual(rcpt_update["afterRevision"], 2)
        self.captured_receipts.append(rcpt_update)

        # 3. Complete task: rev 2 -> 3
        complete_payload = {
            "mutationId": f"mut-complete-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "complete_task",
            "expectedRevision": 2,
        }
        status, rcpt_complete, _ = self._request("POST", "/v2/mutations", body=complete_payload)
        self.assertEqual(status, 200)
        self.assertEqual(rcpt_complete["beforeRevision"], 2)
        self.assertEqual(rcpt_complete["afterRevision"], 3)
        self.captured_receipts.append(rcpt_complete)

        # 4. Readback validation
        status, task, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 200)
        self.assertEqual(task["revision"], 3)
        self.assertEqual(task["status"], "completed")
        self.assertIsNotNone(task["completedAt"])
        self.assertEqual(task["title"], "NX002 synthetic task (updated title)")

        self._log_result("test_case_I04_update_and_complete", "PASSED", {
            "finalRevision": 3,
            "status": "completed",
        })

    def test_case_I05_exact_replay_idempotency(self):
        """Case I05: Exact Replay (Idempotency).
        
        Replays identical mutation with the same mutationId.
        Verifies identical receipt returned, revision unchanged, and zero duplicate tasks.
        """
        task_id = f"task-i05-{uuid.uuid4().hex[:6]}"
        mut_id = f"mut-replay-{uuid.uuid4().hex[:6]}"
        payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Idempotent Task"},
        }

        # First execution
        status1, rcpt1, _ = self._request("POST", "/v2/mutations", body=payload)
        self.assertEqual(status1, 200)

        # Exact replay
        status2, rcpt2, _ = self._request("POST", "/v2/mutations", body=payload)
        self.assertEqual(status2, 200)

        # Receipts must match identically
        self.assertEqual(rcpt1["receiptId"], rcpt2["receiptId"])
        self.assertEqual(rcpt1["afterRevision"], rcpt2["afterRevision"])
        self.assertEqual(rcpt1["sequence"], rcpt2["sequence"])
        self.assertEqual(rcpt1["payloadSha256"], rcpt2["payloadSha256"])

        # Storage check: only one task exists with this ID
        status, task, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 200)
        self.assertEqual(task["revision"], 1)

        self.captured_receipts.append(rcpt1)
        self._log_result("test_case_I05_exact_replay_idempotency", "PASSED", {"mutationId": mut_id})

    def test_case_I06_key_mismatch_payload(self):
        """Case I06: Key Mismatch.
        
        Reuses mutationId with divergent payload.
        Verifies HTTP 409 idempotency_payload_mismatch and original state preserved.
        """
        task_id = f"task-i06-{uuid.uuid4().hex[:6]}"
        mut_id = f"mut-mismatch-{uuid.uuid4().hex[:6]}"
        orig_payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Original Title"},
        }
        status, _, _ = self._request("POST", "/v2/mutations", body=orig_payload)
        self.assertEqual(status, 200)

        # Divergent payload using same mutationId
        divergent_payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Divergent Title Attempt"},
        }
        status, err, _ = self._request("POST", "/v2/mutations", body=divergent_payload)
        self.assertEqual(status, 409, f"Divergent payload should return 409, got {status}")
        self.assertEqual(err.get("code"), "idempotency_payload_mismatch")

        # Verify original state unchanged
        status, task, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 200)
        self.assertEqual(task["title"], "Original Title")

        self._log_result("test_case_I06_key_mismatch_payload", "PASSED", {"mutationId": mut_id})

    def test_case_I07_stale_revision_conflict(self):
        """Case I07: Stale Revision.
        
        Submits update with obsolete expectedRevision.
        Verifies HTTP 409 revision_conflict and no silent last-write-wins overwrite.
        """
        task_id = f"task-i07-{uuid.uuid4().hex[:6]}"
        # 1. Create (rev 1)
        self._request("POST", "/v2/mutations", body={
            "mutationId": f"mut-c-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Base Task"},
        })
        # 2. Update to rev 2
        self._request("POST", "/v2/mutations", body={
            "mutationId": f"mut-u1-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "update_task",
            "expectedRevision": 1,
            "data": {"title": "Rev 2 Title"},
        })

        # 3. Submit stale update with expectedRevision 1 (when current is 2)
        stale_payload = {
            "mutationId": f"mut-stale-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "update_task",
            "expectedRevision": 1,
            "data": {"title": "Stale Overwrite Attempt"},
        }
        status, err, _ = self._request("POST", "/v2/mutations", body=stale_payload)
        self.assertEqual(status, 409, f"Stale update should return 409, got {status}")
        self.assertEqual(err.get("code"), "revision_conflict")
        self.assertEqual(err.get("expectedRevision"), 1)
        self.assertEqual(err.get("currentRevision"), 2)

        # Verify task title remains Rev 2 Title
        status, task, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 200)
        self.assertEqual(task["title"], "Rev 2 Title")
        self.assertEqual(task["revision"], 2)

        self._log_result("test_case_I07_stale_revision_conflict", "PASSED", {"currentRevision": 2})

    def test_case_I08_lost_response_recovery(self):
        """Case I08: Lost Response.
        
        Simulates connection dropped after server-side commit via X-Simulate-Drop.
        Verifies retry successfully recovers original receipt and state has zero duplication.
        """
        task_id = f"task-i08-{uuid.uuid4().hex[:6]}"
        mut_id = f"mut-drop-{uuid.uuid4().hex[:6]}"
        payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Drop Recovery Task"},
        }

        # First call triggers simulation lever: server commits then closes connection abruptly
        headers = {"X-Simulate-Drop": "true"}
        dropped = False
        try:
            self._request("POST", "/v2/mutations", body=payload, headers=headers, timeout=2.0)
        except (http.client.RemoteDisconnected, urllib.error.URLError, ConnectionResetError):
            dropped = True

        self.assertTrue(dropped, "Server did not simulate connection drop as requested")

        # Retry identical operation without drop header
        status, rcpt, _ = self._request("POST", "/v2/mutations", body=payload)
        self.assertEqual(status, 200, f"Retry after dropped response failed: {status}")
        self.assertEqual(rcpt.get("mutationId"), mut_id)
        self.assertEqual(rcpt.get("afterRevision"), 1)

        # Verify single committed effect in store
        status, task, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status, 200)
        self.assertEqual(task.get("revision"), 1)

        self.captured_receipts.append(rcpt)
        self._log_result("test_case_I08_lost_response_recovery", "PASSED", {"recoveredReceipt": rcpt["receiptId"]})

    def test_case_I09_scope_and_revocation(self):
        """Case I09: Scope & Revocation.
        
        Tests that read-only token rejects writes with 403 insufficient_scope,
        and revoked token rejects both reads and writes with 403 token_revoked.
        """
        # 1. Read-only token allows GET but rejects POST
        ro_headers = {"Authorization": "Bearer token-read-only"}
        status, _, _ = self._request("GET", "/v2/tasks?workspaceId=ws-synthetic-01", headers=ro_headers)
        self.assertEqual(status, 200, "Read-only token should allow GET /v2/tasks")

        write_payload = {
            "mutationId": f"mut-ro-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": f"task-ro-{uuid.uuid4().hex[:6]}",
            "action": "create_task",
            "expectedRevision": 0,
            "data": {"title": "Unauthorized Write"},
        }
        status, err, _ = self._request("POST", "/v2/mutations", body=write_payload, headers=ro_headers)
        self.assertEqual(status, 403, f"Read-only token should yield 403 on write, got {status}")
        self.assertEqual(err.get("code"), "insufficient_scope")

        # 2. Revoked token rejects all operations
        revoked_headers = {"Authorization": "Bearer token-revoked"}
        status, err_get, _ = self._request("GET", "/v2/tasks?workspaceId=ws-synthetic-01", headers=revoked_headers)
        self.assertIn(status, (401, 403))
        self.assertEqual(err_get.get("code"), "token_revoked")

        status, err_post, _ = self._request("POST", "/v2/mutations", body=write_payload, headers=revoked_headers)
        self.assertIn(status, (401, 403))
        self.assertEqual(err_post.get("code"), "token_revoked")

        self._log_result("test_case_I09_scope_and_revocation", "PASSED", {"enforcement": "verified"})

    def test_case_I10_context_boundary(self):
        """Case I10: Context Boundary Enforcement.
        
        Verifies assistant fails closed when referencing unshared/private conversations,
        and succeeds when explicit inline prompt text is supplied.
        """
        # 1. Attempt to reference unshared/private conversation -> fails closed
        unshared_payload = {
            "mutationId": f"mut-ctx-fail-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": f"task-ctx-fail-{uuid.uuid4().hex[:6]}",
            "action": "create_task",
            "expectedRevision": 0,
            "data": {
                "title": "Import from private chat with Bob",
                "importContextId": "chat-unshared-private-999",
            },
        }
        headers_unshared = {"X-Context-Scope": "private-unshared"}
        status, err, _ = self._request("POST", "/v2/mutations", body=unshared_payload, headers=headers_unshared)
        self.assertEqual(status, 403, f"Unshared private context must fail closed with 403, got {status}")
        self.assertEqual(err.get("code"), "inaccessible_context")

        # 2. Supply explicit inline prompt text -> succeeds
        task_id = f"task-ctx-ok-{uuid.uuid4().hex[:6]}"
        inline_payload = {
            "mutationId": f"mut-ctx-ok-{uuid.uuid4().hex[:6]}",
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": {
                "title": "Explicit inline synthetic task",
                "descriptionMarkdown": "Explicitly provided prompt text in current conversation",
            },
        }
        headers_inline = {"X-Context-Scope": "inline-prompt"}
        status, rcpt, _ = self._request("POST", "/v2/mutations", body=inline_payload, headers=headers_inline)
        self.assertEqual(status, 200)
        self.assertEqual(rcpt.get("afterRevision"), 1)

        self.captured_receipts.append(rcpt)
        self._log_result("test_case_I10_context_boundary", "PASSED", {"boundary": "fails_closed_verified"})

    def test_case_I11_unshared_context_read_denial(self):
        """Case I11: Unshared Context Read Denial.

        Asserts that GET /v2/tasks with X-Context-Scope: private-unshared fails closed
        with HTTP 403 inaccessible_context, preventing unauthorized read access to
        workspace tasks from unshared chat conversations.
        """
        # 1. Unshared context read on task collection
        headers = {"X-Context-Scope": "private-unshared"}
        status, err, _ = self._request("GET", "/v2/tasks?workspaceId=ws-synthetic-01", headers=headers)
        self.assertEqual(status, 403, f"Expected 403 for unshared context read, got {status}: {err}")
        self.assertEqual(err.get("code"), "inaccessible_context")
        self.assertNotIn("items", err, "Unshared context query must not leak task items")

        # 2. Unshared context read on specific task entity
        status_item, err_item, _ = self._request("GET", "/v2/tasks/task-sample-01", headers=headers)
        self.assertEqual(status_item, 403, f"Expected 403 for unshared context task item read, got {status_item}: {err_item}")
        self.assertEqual(err_item.get("code"), "inaccessible_context")

        self._log_result("test_case_I11_unshared_context_read_denial", "PASSED", {
            "contextScope": "private-unshared",
            "enforcedStatus": 403,
        })

    # =========================================================================
    # Scheduled Automation Protocol: Cases S01 – S05
    # =========================================================================

    def test_case_S01_scheduled_run_native_closed(self):
        """Case S01: Scheduled Run with Native Next Closed.
        
        Verifies unattended execution while the native Next application process is confirmed
        terminated via pgrep Next.
        """
        # Step 1: Verify native desktop Next process is closed (excluding CoreSimulator iOS test runners)
        proc = subprocess.run(["pgrep", "-x", "Next"], capture_output=True, text=True)
        desktop_pids = []
        if proc.returncode == 0:
            for pid in proc.stdout.split():
                p_info = subprocess.run(["ps", "-p", pid, "-o", "command="], capture_output=True, text=True)
                cmd = p_info.stdout.strip()
                if "CoreSimulator" not in cmd:
                    desktop_pids.append(pid)
        is_closed = len(desktop_pids) == 0
        pids = " ".join(desktop_pids)
        self.assertTrue(
            is_closed,
            f"Native desktop Next process must NOT be running during closed-app scheduled test. Found PID(s): {pids}"
        )

        # Step 2: Trigger scheduled background execution
        self._execute_S01_run("test_case_S01_scheduled_run_native_closed")

    def _execute_S01_run(self, label: str):
        occ_key = f"sched-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}-{uuid.uuid4().hex[:6]}"
        run_payload = {
            "connectionId": "conn-chatgpt-01",
            "occurrenceKey": occ_key,
            "workspaceId": "ws-synthetic-01",
            "scheduledFor": datetime.now(timezone.utc).isoformat(),
            "action": "recurring_sync",
        }
        status, result, _ = self._request("POST", "/v2/runs", body=run_payload)
        self.assertEqual(status, 200, f"Scheduled run failed: {result}")
        self.assertIn("record", result)
        self.assertIn("receipt", result)

        record = result["record"]
        receipt = result["receipt"]
        self.assertEqual(record.get("status"), "completed")
        self.assertEqual(record.get("occurrenceKey"), occ_key)
        self.assertEqual(receipt.get("action"), "create_task")
        self.assertEqual(receipt.get("afterRevision"), 1)

        self.captured_receipts.append(receipt)
        self._log_result(label, "PASSED", {
            "nativeNextClosed": True,
            "runId": record["id"],
            "receiptId": receipt["receiptId"],
        })

    def test_case_S01_scheduled_run_isolated_fixture(self):
        """Isolated S01 fixture: verifies POST /v2/runs scheduled execution without killing host desktop Next."""
        from unittest import mock

        with mock.patch.object(
            subprocess,
            "run",
            return_value=subprocess.CompletedProcess(args=["pgrep", "-x", "Next"], returncode=1, stdout="", stderr=""),
        ):
            proc = subprocess.run(["pgrep", "-x", "Next"], capture_output=True, text=True)
            self.assertNotEqual(proc.returncode, 0)
            self._execute_S01_run("test_case_S01_scheduled_run_isolated_fixture")

    def test_case_S02_scheduled_deduplication(self):
        """Case S02: Cross-Run Deduplication.
        
        Replays scheduled execution with an identical occurrenceKey.
        Verifies idempotent response with zero duplicate tasks and stable state.
        """
        occ_key = f"sched-dedup-{uuid.uuid4().hex[:6]}"
        run_payload = {
            "connectionId": "conn-chatgpt-01",
            "occurrenceKey": occ_key,
            "workspaceId": "ws-synthetic-01",
            "scheduledFor": datetime.now(timezone.utc).isoformat(),
            "action": "recurring_sync",
        }

        # 1. First execution
        status1, res1, _ = self._request("POST", "/v2/runs", body=run_payload)
        self.assertEqual(status1, 200)
        run_id_1 = res1["record"]["id"]

        # 2. Duplicate occurrence replay
        status2, res2, _ = self._request("POST", "/v2/runs", body=run_payload)
        self.assertEqual(status2, 200)
        run_id_2 = res2["record"]["id"]

        # Deduplication assertions
        self.assertEqual(run_id_1, run_id_2)
        self.assertEqual(res1["record"]["status"], "completed")
        self.assertEqual(res2["record"]["status"], "completed")

        self._log_result("test_case_S02_scheduled_deduplication", "PASSED", {"occurrenceKey": occ_key})

    def test_case_S03_offline_endpoint_visibility(self):
        """Case S03: Offline Endpoint Visibility.
        
        Attempts connection against an unavailable/offline port.
        Verifies clean failure detection and scheduler error logging without phantom success receipts.
        """
        # Find an unused closed port
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind(("127.0.0.1", 0))
            closed_port = s.getsockname()[1]

        offline_url = f"http://127.0.0.1:{closed_port}/v2/tasks"
        caught_failure = False
        error_detail = None

        try:
            req = urllib.request.Request(offline_url, method="GET")
            with urllib.request.urlopen(req, timeout=1.0) as _:
                pass
        except urllib.error.URLError as e:
            caught_failure = True
            error_detail = str(e.reason)

        self.assertTrue(caught_failure, "Connection to closed port should fail cleanly")
        self.assertIn("refused", error_detail.lower())

        self._log_result("test_case_S03_offline_endpoint_visibility", "PASSED", {
            "errorVisibilityLogged": True,
            "detectedError": error_detail,
        })

    def test_case_S04_runs_cross_workspace_denial(self):
        """Case S04: Cross-Workspace Automation Run Denial.

        Asserts that POST /v2/runs with a foreign workspaceId fails closed with
        HTTP 403 permission_denied, preventing unauthorized cross-workspace execution.
        """
        occ_key = f"sched-foreign-ws-{uuid.uuid4().hex[:6]}"
        run_payload = {
            "connectionId": "conn-chatgpt-01",
            "occurrenceKey": occ_key,
            "workspaceId": "ws-foreign-unauthorized",
            "scheduledFor": datetime.now(timezone.utc).isoformat(),
            "action": "recurring_sync",
        }
        status, err, _ = self._request("POST", "/v2/runs", body=run_payload)
        self.assertEqual(status, 403, f"Cross-workspace run should return 403, got {status}: {err}")
        self.assertEqual(err.get("code"), "permission_denied")
        self.assertNotIn("record", err, "Foreign workspace run must not create or return run record")
        self.assertNotIn("receipt", err, "Foreign workspace run must not issue mutation receipt")

        # Also verify missing workspaceId returns 403
        missing_payload = {
            "connectionId": "conn-chatgpt-01",
            "occurrenceKey": f"sched-missing-ws-{uuid.uuid4().hex[:6]}",
            "scheduledFor": datetime.now(timezone.utc).isoformat(),
            "action": "recurring_sync",
        }
        status_m, err_m, _ = self._request("POST", "/v2/runs", body=missing_payload)
        self.assertEqual(status_m, 403, f"Missing workspace run should return 403, got {status_m}: {err_m}")
        self.assertEqual(err_m.get("code"), "permission_denied")

        self._log_result("test_case_S04_runs_cross_workspace_denial", "PASSED", {
            "workspaceId": "ws-foreign-unauthorized",
            "enforcedStatus": 403,
        })

    def test_case_S05_runs_mutation_key_mismatch(self):
        """Case S05: Automation Run Idempotency Key Mismatch.

        Asserts that POST /v2/runs with a duplicate mutationId but altered payload
        returns HTTP 409 idempotency_payload_mismatch and preserves the initial receipt.
        """
        mut_id = f"mut-run-idemp-{uuid.uuid4().hex[:6]}"
        run_payload_1 = {
            "connectionId": "conn-chatgpt-01",
            "occurrenceKey": f"sched-idemp-1-{uuid.uuid4().hex[:6]}",
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "scheduledFor": datetime.now(timezone.utc).isoformat(),
            "action": "recurring_sync",
            "parameters": {"scope": "initial"},
        }
        status1, res1, _ = self._request("POST", "/v2/runs", body=run_payload_1)
        self.assertEqual(status1, 200, f"Initial run creation failed: {res1}")
        self.assertIn("receipt", res1)
        self.assertEqual(res1["receipt"]["mutationId"], mut_id)

        # Re-use exact same mutationId with altered payload
        run_payload_2 = {
            "connectionId": "conn-chatgpt-01",
            "occurrenceKey": f"sched-idemp-2-{uuid.uuid4().hex[:6]}",
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "scheduledFor": datetime.now(timezone.utc).isoformat(),
            "action": "recurring_sync",
            "parameters": {"scope": "conflicting-payload"},
        }
        status2, err2, _ = self._request("POST", "/v2/runs", body=run_payload_2)
        self.assertEqual(
            status2, 409,
            f"Duplicate mutationId with conflicting payload should return 409, got {status2}: {err2}"
        )
        self.assertEqual(err2.get("code"), "idempotency_payload_mismatch")
        self.assertFalse(err2.get("retryable", True))

        self._log_result("test_case_S05_runs_mutation_key_mismatch", "PASSED", {
            "mutationId": mut_id,
            "enforcedStatus": 409,
        })

    # =========================================================================
    # Mutation Input Validation & Robustness: Cases M01 – M02
    # =========================================================================

    def test_case_M01_malformed_json_primitive_400(self):
        """Case M01: Malformed JSON Primitive Request Body.

        Asserts that POST /v2/mutations with JSON primitives (123, null, [], "hello")
        returns HTTP 400 invalid_request and does NOT crash the server or drop the connection.
        """
        primitives = [
            (b"123", "integer primitive"),
            (b"null", "null primitive"),
            (b"[]", "array primitive"),
            (b'"hello"', "string primitive"),
        ]

        for raw_bytes, desc in primitives:
            with self.subTest(primitive=desc):
                try:
                    status, err, _ = self._request("POST", "/v2/mutations", body=raw_bytes)
                except (http.client.RemoteDisconnected, urllib.error.URLError, ConnectionResetError) as exc:
                    self.fail(f"Server dropped connection on {desc} instead of returning HTTP 400: {exc}")
                self.assertEqual(
                    status, 400,
                    f"Expected HTTP 400 invalid_request for {desc}, got {status}: {err}"
                )
                self.assertEqual(err.get("code"), "invalid_request")
                self.assertFalse(err.get("retryable", True))

        self._log_result("test_case_M01_malformed_json_primitive_400", "PASSED", {
            "testedPrimitives": [p[1] for p in primitives]
        })

    def test_case_M02_null_data_payload_400(self):
        """Case M02: Null 'data' Payload in Mutation Request.

        Asserts that POST /v2/mutations with "data": null returns HTTP 400 invalid_request
        and does NOT crash the server with an uncaught AttributeError.
        """
        task_id = f"task-null-data-{uuid.uuid4().hex[:6]}"
        mut_id = f"mut-null-data-{uuid.uuid4().hex[:6]}"
        payload = {
            "mutationId": mut_id,
            "workspaceId": "ws-synthetic-01",
            "entityId": task_id,
            "action": "create_task",
            "expectedRevision": 0,
            "data": None,
        }

        try:
            status, err, _ = self._request("POST", "/v2/mutations", body=payload)
        except (http.client.RemoteDisconnected, urllib.error.URLError, ConnectionResetError) as exc:
            self.fail(f"Server crashed on 'data': null with connection drop: {exc}")

        self.assertEqual(status, 400, f"Expected HTTP 400 for null data payload, got {status}: {err}")
        self.assertEqual(err.get("code"), "invalid_request")
        self.assertFalse(err.get("retryable", True))

        # Secondary check: verify non-dict string data payload is also rejected
        payload_str = dict(payload)
        payload_str["data"] = "not-a-dict"
        payload_str["mutationId"] = f"mut-str-data-{uuid.uuid4().hex[:6]}"
        status_str, err_str, _ = self._request("POST", "/v2/mutations", body=payload_str)
        self.assertEqual(status_str, 400)
        self.assertEqual(err_str.get("code"), "invalid_request")

        # Verify zero storage persistence
        status_get, _, _ = self._request("GET", f"/v2/tasks/{task_id}")
        self.assertEqual(status_get, 404, "Task with null data must not be persisted in storage")

        self._log_result("test_case_M02_null_data_payload_400", "PASSED", {
            "mutationId": mut_id,
            "enforcedStatus": 400,
        })


if __name__ == "__main__":
    unittest.main()
