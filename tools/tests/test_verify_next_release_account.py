import base64
import json
import os
import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "verify_next_release_account.py"


class ReleaseAccountConfigurationTests(unittest.TestCase):
    def check(self, action="install", configuration="Release", url="", key=""):
        return subprocess.run([sys.executable, SCRIPT], text=True, capture_output=True,
                              env={**os.environ, "ACTION": action, "CONFIGURATION": configuration,
                                   "NEXT_SUPABASE_URL": url, "NEXT_SUPABASE_PUBLISHABLE_KEY": key})

    def test_only_release_archives_require_configuration(self):
        self.assertEqual(self.check(action="build").returncode, 0)
        self.assertEqual(self.check(configuration="Debug").returncode, 0)
        self.assertEqual(self.check().returncode, 1)

    def test_public_origin_and_keys(self):
        origin = "https://synthetic-project.example.invalid/"
        public = "sb_publishable_synthetic"
        self.assertEqual(self.check(url=origin, key=public).returncode, 0)
        for url in ("http://example.invalid", "https://example.invalid/path", "https://user@host.invalid",
                    "https://example.invalid/?x=y", "https://[broken"):
            self.assertNotEqual(self.check(url=url, key=public).returncode, 0)
        for role in ("anon", "service_role", "authenticated"):
            segment = base64.urlsafe_b64encode(json.dumps({"role": role}).encode()).decode().rstrip("=")
            key = f"fixture.{segment}.signature"
            result = self.check(url=origin, key=key)
            self.assertEqual(result.returncode, 0 if role == "anon" else 1)
            self.assertNotIn(key, result.stdout + result.stderr)
        self.assertEqual(self.check(url=origin, key="sb_secret_synthetic").returncode, 1)


if __name__ == "__main__":
    unittest.main()
