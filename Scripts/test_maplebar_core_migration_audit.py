"""Read-only regression tests for the core migration inventory."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from maplebar_core_migration_audit import inventory


class InventoryTests(unittest.TestCase):
    def test_classifies_references_without_editing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            subprocess.run(["git", "-C", tmp, "init", "-q"], check=True)
            content = {
                "Package.swift": 'let target = "CodexBarCore"\n',
                "Sources/A.swift": "@testable import CodexBarCore\n",
                "Sources/Mixed.swift": 'import CodexBarCore\nlet path = "Sources/CodexBarCore"\n',
                "Sources/B.swift": '#if canImport(CodexBarCore)\n#endif\n',
                "Scripts/build.sh": 'echo CodexBar_CodexBarCore.bundle\n',
                "Sources/C.swift": 'let value = CodexBarCoreResources.self\n',
                "docs/notes.md": "CodexBarCore compatibility is important.\n",
                "Sources/not-in-git.swift": "import CodexBarCore\n",
            }
            for name, text in content.items():
                file = root / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(text)
            subprocess.run(
                ["git", "-C", tmp, "add", "Package.swift", "Sources/A.swift", "Sources/B.swift", "Sources/Mixed.swift", "Scripts/build.sh", "Sources/C.swift", "docs/notes.md"],
                check=True,
            )
            before = {name: (root / name).read_bytes() for name in content}
            result = inventory(root)
            self.assertEqual(result["SwiftPM manifest"], ["Package.swift"])
            self.assertEqual(result["swift imports"], ["Sources/A.swift", "Sources/Mixed.swift"])
            self.assertEqual(result["conditional Swift imports"], ["Sources/B.swift"])
            self.assertEqual(result["resource bundle names"], ["Scripts/build.sh"])
            self.assertEqual(result["public symbols"], ["Sources/C.swift"])
            self.assertEqual(result["other references (manual review)"], ["Sources/Mixed.swift", "docs/notes.md"])
            self.assertEqual(before, {name: (root / name).read_bytes() for name in content})

    def test_core_source_path_is_explicit_in_manifest(self):
        root = Path(__file__).resolve().parent.parent
        manifest = (root / "Package.swift").read_text()
        self.assertIn('path: "Sources/CodexBarCore"', manifest)

    def test_rejects_non_swiftpm_repository(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaisesRegex(ValueError, "Not a SwiftPM repository"):
                inventory(Path(tmp))


if __name__ == "__main__":
    unittest.main()
