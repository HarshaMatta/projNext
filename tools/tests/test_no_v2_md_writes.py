#!/usr/bin/env python3
"""
Static scan test verifying that no Next V2 runtime paths write to Markdown files
or depend on legacy vault write engines (AC1 & AC2 of NX-026).
"""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]

V2_RUNTIME_PATHS = [
    ROOT / "Next" / "Next" / "RepositoryWorkspace",
    ROOT / "Next" / "Next" / "Core" / "Intents",
    ROOT / "Next" / "Next" / "Core" / "Widget",
    ROOT / "Next" / "Next" / "RepositoryWorkspace" / "AppRepositoryWorkspaceRoot.swift",
    ROOT / "Next" / "NextStorage" / "Sources",
]

LEGACY_WRITE_ENGINES = [
    "TaskMutationService",
    "VaultWriter",
    "TaskCheckOffEngine",
    "TaskTextEditorEngine",
    "VaultTaskLedgerAdapter",
]


class NoV2MarkdownWritesStaticScan(unittest.TestCase):
    def test_no_legacy_write_engines_in_v2_runtime(self):
        """Verify zero references to legacy Markdown write engines in V2 runtime code."""
        violations = []
        for base in V2_RUNTIME_PATHS:
            files = [base] if base.is_file() else list(base.rglob("*.swift"))
            for file_path in files:
                content = file_path.read_text(encoding="utf-8")
                for engine in LEGACY_WRITE_ENGINES:
                    if engine in content:
                        violations.append(f"{file_path.relative_to(ROOT)} references {engine}")
        self.assertEqual(violations, [], f"Legacy write engines found in V2 runtime:\n" + "\n".join(violations))

    def test_no_direct_file_writes_to_markdown_in_v2_runtime(self):
        """Verify zero direct disk write calls (.write(to: or createFile) to .md/.tasks.md in V2 runtime."""
        violations = []
        for base in V2_RUNTIME_PATHS:
            files = [base] if base.is_file() else list(base.rglob("*.swift"))
            for file_path in files:
                content = file_path.read_text(encoding="utf-8")
                # Look for writes to .md or .tasks.md
                if re.search(r'\.write\(to:\s*.*(?:\.md|\.tasks\.md)', content):
                    violations.append(f"{file_path.relative_to(ROOT)} performs direct .write(to:) on markdown")
                if re.search(r'createFile\(atPath:\s*.*(?:\.md|\.tasks\.md)', content):
                    violations.append(f"{file_path.relative_to(ROOT)} performs createFile on markdown")
        self.assertEqual(violations, [], f"Direct markdown writes found in V2 runtime:\n" + "\n".join(violations))

    def test_legacy_vault_import_adapter_is_strictly_read_only(self):
        """Verify LegacyVaultImportAdapter performs zero write operations."""
        adapter = ROOT / "Next" / "Next" / "RepositoryWorkspace" / "LegacyVaultImportAdapter.swift"
        self.assertTrue(adapter.exists(), "LegacyVaultImportAdapter.swift must exist")
        content = adapter.read_text(encoding="utf-8")
        self.assertNotIn(".write(to:", content)
        self.assertNotIn("createFile(", content)
        self.assertNotIn("removeItem(", content)
        self.assertNotIn("moveItem(", content)
        self.assertNotIn("copyItem(", content)

    def test_normal_route_mounts_repository_workspace(self):
        """Verify NextApp.swift mounts AppRepositoryWorkspaceRoot for .normal route."""
        app_file = ROOT / "Next" / "Next" / "NextApp.swift"
        content = app_file.read_text(encoding="utf-8")
        self.assertIn("case .normal: AppRepositoryWorkspaceRoot()", content,
                      "NextApp.swift must route .normal to AppRepositoryWorkspaceRoot")

    def test_legacy_engines_marked_deprecated(self):
        """Verify legacy mutation engines are formally marked deprecated."""
        files_to_check = [
            ROOT / "Next" / "Next" / "Core" / "Workspace" / "TaskMutationService.swift",
            ROOT / "Next" / "Next" / "Core" / "Vault" / "VaultWriter.swift",
            ROOT / "Next" / "Next" / "Core" / "Vault" / "TaskCheckOffEngine.swift",
            ROOT / "Next" / "Next" / "Core" / "Vault" / "TaskTextEditorEngine.swift",
            ROOT / "Next" / "Next" / "Core" / "Vault" / "VaultTaskLedgerAdapter.swift",
        ]
        for f in files_to_check:
            self.assertTrue(f.exists(), f"{f.name} must exist")
            content = f.read_text(encoding="utf-8")
            self.assertIn("@available(*, deprecated", content, f"{f.name} must be marked @available(*, deprecated)")


if __name__ == "__main__":
    unittest.main()
