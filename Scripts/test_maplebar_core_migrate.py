"""Synthetic, no-network tests for the guarded core SwiftPM rename."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from maplebar_core_migrate import (
    RESOURCE_CONSUMERS, RESOURCE_NEW, RESOURCE_OLD,
    SPECIAL_MANIFESTS, make_patch, planned_changes, rewrite,
)


class CoreMigrationTests(unittest.TestCase):
    def test_manifest_renames_target_but_keeps_source_path_and_api_symbols(self):
        original = (
            '.library(name: "CodexBarCore", targets: ["CodexBarCore"])\n'
            '.target(name: "CodexBarCore", path: "Sources/CodexBarCore")\n'
            '// CodexBarCoreResources is a public type\n'
        )
        new = rewrite("Package.swift", original)
        self.assertIn('.library(name: "MapleBarCore", targets: ["MapleBarCore"])', new)
        self.assertIn('path: "Sources/CodexBarCore"', new)
        self.assertIn("CodexBarCoreResources", new)
        self.assertNotIn('name: "CodexBarCore"', new)

    def test_swift_imports_qualified_modules_and_conditions(self):
        original = (
            '@testable import CodexBarCore\n'
            '@preconcurrency import CodexBarCore\n'
            '#if canImport(CodexBarCore)\n'
            'let x = CodexBarCore.Foo.self\n'
            'let y = CodexBarCoreResources.bundle\n'
            '// Sources/CodexBarCore remains on disk\n'
        )
        new = rewrite("Tests/Foo.swift", original)
        self.assertIn("@testable import MapleBarCore", new)
        self.assertIn("@preconcurrency import MapleBarCore", new)
        self.assertIn("canImport(MapleBarCore)", new)
        self.assertIn("MapleBarCore.Foo", new)
        self.assertIn("CodexBarCoreResources.bundle", new)
        self.assertIn("Sources/CodexBarCore", new)

    def test_resource_consumer_and_fallback(self):
        self.assertIn(RESOURCE_NEW, rewrite(
            "Scripts/package_app.sh", f'echo "{RESOURCE_OLD}.bundle"'
        ))
        original = f'let names = ["{RESOURCE_OLD}", "{RESOURCE_NEW}"]'
        updated = rewrite("Sources/CodexBarCore/CodexBarCoreResources.swift", original)
        self.assertEqual(updated, f'let names = ["{RESOURCE_NEW}", "{RESOURCE_OLD}"]')
        old_test = f'@Test(arguments: ["{RESOURCE_OLD}", "{RESOURCE_NEW}"])'
        self.assertEqual(
            rewrite("Tests/CodexBarTests/CodexBarCoreResourcesTests.swift", old_test),
            old_test,
        )

    def test_non_swift_test_fixtures_are_not_rewritten(self):
        fixture = '"@testable import CodexBarCore\\n"'
        self.assertEqual(rewrite("Scripts/test_maplebar_core_migration_audit.py", fixture), fixture)
        self.assertEqual(rewrite("Scripts/test_maplebar_core_migrate.py", fixture), fixture)

    def test_generated_manifest_and_upstream_cli_archive_contract(self):
        generator = "cat <<'SWIFT'\\nimport CodexBarCore\\nSWIFT\\n"
        self.assertIn("import MapleBarCore", rewrite(
            "Scripts/regenerate-provider-manifests.sh", generator
        ))
        workflow = (
            f'input="$BIN_DIR/{RESOURCE_OLD}.bundle"\\n'
            f'fallback="$BIN_DIR/{RESOURCE_OLD}.resources"\\n'
            f'output="$OUT_DIR/{RESOURCE_OLD}.bundle"\\n'
        )
        updated = rewrite(".github/workflows/release-cli.yml", workflow)
        self.assertIn(f'"$BIN_DIR/{RESOURCE_NEW}.bundle"', updated)
        self.assertIn(f'"$BIN_DIR/{RESOURCE_NEW}.resources"', updated)
        self.assertIn(f'"$OUT_DIR/{RESOURCE_OLD}.bundle"', updated)

    def test_git_patch_is_valid_and_only_changes_tracked_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            subprocess.run(["git", "-C", tmp, "init", "-q"], check=True)
            fixture = {
                path: f'echo "{RESOURCE_OLD}.bundle"\n'
                for path in RESOURCE_CONSUMERS
            }
            fixture.update({
                "Package.swift": (
                    'name: "CodexBarCore"\n'
                    'path: "Sources/CodexBarCore"\n'
                ),
                "Scripts/StoreStress/Package.swift": '.product(name: "CodexBarCore", package: "CodexBar")\n',
                "WidgetExtension/project.yml": 'product: CodexBarCore\n',
                "WidgetExtension/MapleBarWidgetExtension.xcodeproj/project.pbxproj": 'productName = CodexBarCore;\n',
                ".github/workflows/release-cli.yml": (
                    f'input="$BIN_DIR/{RESOURCE_OLD}.bundle"\\n'
                    f'fallback="$BIN_DIR/{RESOURCE_OLD}.resources"\\n'
                    f'output="$OUT_DIR/{RESOURCE_OLD}.bundle"\\n'
                ),
                "Scripts/regenerate-provider-manifests.sh": "cat <<'SWIFT'\\nimport CodexBarCore\\nSWIFT\\n",
                "Sources/CodexBarCore/CodexBarCoreResources.swift": (
                    f'let names = ["{RESOURCE_OLD}", "{RESOURCE_NEW}"]\n'
                ),
                "Sources/Source.swift": "import CodexBarCore\n",
                "docs/readme.md": "Historical Sources/CodexBarCore path\n",
            })
            for name, text in fixture.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            untracked = root / "Sources/untracked.swift"
            untracked.write_text("import CodexBarCore\n")
            subprocess.run(
                ["git", "-C", tmp, "add", *fixture.keys()], check=True
            )
            before = {name: (root / name).read_bytes() for name in fixture}
            edits = planned_changes(root)
            self.assertNotIn("Sources/untracked.swift", edits)
            self.assertNotIn("docs/readme.md", edits)
            self.assertEqual(
                before, {name: (root / name).read_bytes() for name in fixture},
                "Planning must never write files",
            )
            patch = make_patch(edits)
            subprocess.run(
                ["git", "-C", tmp, "apply", "--check", "-"],
                input=patch, text=True, check=True
            )
            subprocess.run(
                ["git", "-C", tmp, "apply", "-"],
                input=patch, text=True, check=True
            )
            self.assertIn("import MapleBarCore", (root / "Sources/Source.swift").read_text())
            self.assertIn('path: "Sources/CodexBarCore"', (root / "Package.swift").read_text())
            self.assertIn('import MapleBarCore', (
                root / "Scripts/regenerate-provider-manifests.sh"
            ).read_text())
            workflow = (root / ".github/workflows/release-cli.yml").read_text()
            self.assertIn(f'"$BIN_DIR/{RESOURCE_NEW}.bundle"', workflow)
            self.assertIn(f'"$OUT_DIR/{RESOURCE_OLD}.bundle"', workflow)
            self.assertIn("import CodexBarCore", untracked.read_text())
            self.assertEqual("Historical Sources/CodexBarCore path\n",
                             (root / "docs/readme.md").read_text())


if __name__ == "__main__":
    unittest.main()
