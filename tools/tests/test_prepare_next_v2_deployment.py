import importlib.util
import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "prepare_next_v2_deployment.py"
spec = importlib.util.spec_from_file_location("prepare_deployment", SCRIPT)
deployment = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deployment)


class DeploymentTargetTests(unittest.TestCase):
    def test_target_rejects_credentials_paths_and_other_hosts(self):
        for url in ("http://abcdefghijklmnopqrst.supabase.co", "https://user:pass@abcdefghijklmnopqrst.supabase.co",
                    "https://abcdefghijklmnopqrst.supabase.co/other", "https://example.com",
                    "https://abcdefghijklmnopqrst.supabase.co?key=secret", "https://abcdefghijklmnopqrst.supabase.co:443"):
            with self.subTest(url=url), self.assertRaises(ValueError):
                deployment.project_reference(url)

    def test_target_accepts_only_bare_project_origin(self):
        self.assertEqual(deployment.project_reference("https://abcdefghijklmnopqrst.supabase.co/"),
                         "abcdefghijklmnopqrst")

    def test_bundle_copies_committed_bytes_and_refuses_dirty_source(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "source"
            root.mkdir()
            paths = ["supabase/migrations/20261115010000_example.sql", "supabase/functions/_shared/auth.ts",
                     "supabase/functions/_shared/mutation_contract.json",
                     "supabase/functions/v2/index.ts", "supabase/functions/deno.json",
                     "supabase/functions/deno.lock", "supabase/provider_auth_policy.sql",
                     "tools/rehearse_next_v2_backup.py",
                     "supabase/migrations/20261105011000_auth_store_boundary.sql",
                     "supabase/hosted/migrations/20261105011000_auth_store_boundary.sql"]
            for name in paths:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("committed fixture\n")
            (root / paths[-1]).write_text("reviewed hosted variant\n")
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                            "commit", "-qm", "Fixture"], cwd=root, check=True)
            output = Path(directory) / "bundle"
            manifest = deployment.prepare("https://abcdefghijklmnopqrst.supabase.co", output, root)
            self.assertFalse(manifest["hosted_changes_executed"])
            self.assertTrue(manifest["approval_required"])
            for name, digest in manifest["sha256"].items():
                self.assertEqual(hashlib.sha256((output / name).read_bytes()).hexdigest(), digest)
            self.assertEqual((output / paths[0]).read_bytes(), (root / paths[0]).read_bytes())
            self.assertEqual((output / paths[2]).read_bytes(), (root / paths[2]).read_bytes())
            self.assertIn("verify_jwt = false", (output / "supabase/config.toml").read_text())
            self.assertEqual((output / paths[-2]).read_text(), "reviewed hosted variant\n")
            self.assertEqual(manifest["migration_sources"][Path(paths[-1]).name]["source"], paths[-1])
            self.assertEqual(manifest["profile"], "hosted-fresh-install")
            self.assertFalse((output / "supabase/provider_auth_policy.sql").exists())
            commands = (output / "deployment-commands.txt").read_text()
            self.assertIn("--remote=abcdefghijklmnopqrst --skip-vault", commands)
            self.assertNotIn("--linked", commands)
            self.assertNotIn("--project-ref", commands)
            (root / paths[0]).write_text("uncommitted mutation")
            with self.assertRaisesRegex(ValueError, "clean source commit"):
                deployment.prepare("https://abcdefghijklmnopqrst.supabase.co", Path(directory) / "dirty", root)
            self.assertFalse((Path(directory) / "dirty").exists())


if __name__ == "__main__":
    unittest.main()
