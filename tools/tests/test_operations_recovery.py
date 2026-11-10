#!/usr/bin/env python3
"""Hermetic verification test suite for NX-051: Prepare Operations and Incident Recovery.

Tests all 4 acceptance criteria of NX-051:
1. Restore rehearsal records actual recovery time/data gap
2. No credentials or full chat transcripts in logs
3. Alert and owner routing documented
4. API model usage distinguished from host subscription usage
"""
import json
import os
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def run(args, *, data=None, cwd=ROOT, env=None, timeout=120):
    result = subprocess.run(args, input=data, capture_output=True, cwd=cwd, env=env, timeout=timeout)
    if result.returncode != 0:
        err = result.stdout.decode(errors="replace") + "\n" + result.stderr.decode(errors="replace")
        raise RuntimeError(f"Command {args} failed with code {result.returncode}:\n{err}")
    return result.stdout + result.stderr


class OperationsRecoveryTestCase(unittest.TestCase):

    def test_log_redaction_and_model_usage_distinction(self):
        """Verify structured log redaction scrubs tokens, keys, and chat transcripts, and isolates model usage."""
        deno = shutil.which("deno") or "/opt/homebrew/bin/deno"
        functions_dir = ROOT / "supabase/functions"

        # Execute inline Deno test script verifying logging.ts invariants
        script = """
        import { formatStructuredLog, sanitizeLogValue } from "./_shared/logging.ts";

        function assert(cond: boolean, msg: string) {
          if (!cond) throw new Error(msg);
        }

        // Test 1: Credential redaction
        const sensitiveData = {
          authorization: "Bearer eyJhbGciOiJIUzI1NiJ9.synthetic_secret_token",
          cookie: "session_id=12345; auth=secret_cookie_value",
          token: "super-secret-api-token",
          normalField: "visible_value"
        };
        const sanitized = sanitizeLogValue(sensitiveData) as Record<string, unknown>;
        assert(sanitized.authorization === "[REDACTED]", "Auth header must be redacted");
        assert(sanitized.cookie === "[REDACTED]", "Cookie must be redacted");
        assert(sanitized.token === "[REDACTED]", "Token must be redacted");
        assert(sanitized.normalField === "visible_value", "Non-sensitive field preserved");

        // Test 2: Transcript and long prompt redaction
        const longPrompt = "A".repeat(150);
        const transcriptObj = {
          userMessage: longPrompt,
          taskTitle: "Ordinary Task"
        };
        const sanitizedPrompt = sanitizeLogValue(transcriptObj) as Record<string, unknown>;
        assert(typeof sanitizedPrompt.userMessage === "string" && sanitizedPrompt.userMessage.startsWith("[TEXT_REDACTED len=150]"), "Long prompt text must be redacted");
        assert(sanitizedPrompt.taskTitle === "Ordinary Task", "Short title preserved");

        // Test 3: Model usage vs host subscription accounting
        const hostLog = JSON.parse(formatStructuredLog("INFO", "Scheduled sync complete", {
          provider: "chatgpt",
          isHostManaged: true
        }));
        assert(hostLog.usage.billingType === "host_subscription", "ChatGPT runs must be host_subscription");
        assert(hostLog.usage.isHostManaged === true, "Must flag host managed");

        const directApiLog = JSON.parse(formatStructuredLog("INFO", "Direct inference complete", {
          provider: "gemini",
          isHostManaged: false,
          modelTokens: { totalTokens: 450, costUsd: 0.002 }
        }));
        assert(directApiLog.usage.billingType === "direct_api_metered", "Direct calls must be direct_api_metered");
        assert(directApiLog.usage.modelTokens.totalTokens === 450, "Tokens must be accounted");
        console.log("LOGGING_TESTS_PASSED");
        """

        out = run([deno, "eval", script], cwd=functions_dir)
        self.assertIn("LOGGING_TESTS_PASSED", out.decode())

    def test_disaster_recovery_rehearsal_records_rto_and_gap(self):
        """Execute disaster recovery rehearsal script and verify RTO and data gap measurements."""
        if not shutil.which("docker"):
            raise unittest.SkipTest("Docker CLI is required for disaster recovery rehearsal")

        from tools.rehearse_incident_recovery import run_rehearsal
        report = run_rehearsal()

        self.assertEqual(report["disaster_rehearsal_status"], "succeeded")
        self.assertGreater(report["recovery_time_seconds"], 0.0)
        self.assertEqual(report["data_gap_records"], 2)
        self.assertTrue(report["zero_lost_acknowledged_writes"])
        self.assertTrue(report["rto_target_met"])
        self.assertTrue(report["model_usage_isolated"])

    def test_runbook_documentation_and_alert_routing(self):
        """Verify that operations runbook exists and documents alert routing, D-011 retention, and cost ceilings."""
        runbook_path = ROOT / "planning/next-v2/operations/RUNBOOK.md"
        self.assertTrue(runbook_path.exists(), "RUNBOOK.md must exist in planning/next-v2/operations")

        text = runbook_path.read_text()
        self.assertIn("P1 — Critical", text)
        self.assertIn("P2 — Degraded", text)
        self.assertIn("P3 — Warning", text)
        self.assertIn("HarshaMatta", text)
        self.assertIn("30 days (720 hours)", text)
        self.assertIn("90 days", text)
        self.assertIn("Host Subscription Usage", text)
        self.assertIn("Pilot Cost Ceiling", text)


if __name__ == "__main__":
    unittest.main()
