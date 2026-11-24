import unittest
from migrate_maplebar_identity import renamed_path, transform


class IdentityMigrationTests(unittest.TestCase):
    def test_manifest(self):
        source = 'name: "CodexBar"\n.library(name: "CodexBarCore", targets: ["CodexBarCore"])\npath: "Sources/CodexBarCLI"\n'
        out = transform('Package.swift', source, {})
        self.assertEqual(out, 'name: "MapleBar"\n.library(name: "MapleBarCore", targets: ["MapleBarCore"])\npath: "Sources/MapleBarCLI"\n')

    def test_imports_symbols_and_bundle(self):
        source = '@testable import CodexBar\nimport CodexBarCore\n@testable import CodexBarCLI\nlet x = CodexBarCLI.run()\nlet y = CodexBarLog.logger("test")\nlet resource = "CodexBar_CodexBarCore.bundle"\n'
        out = transform('Tests/CodexBarTests/X.swift', source, {})
        self.assertEqual(out, '@testable import MapleBar\nimport MapleBarCore\n@testable import MapleBarCLI\nlet x = MapleBarCLI.run()\nlet y = MapleBarLog.logger("test")\nlet resource = "MapleBar_MapleBarCore.bundle"\n')

    def test_legacy_contracts(self):
        source = 'let old = "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI"\nlet key = "com.steipete.CodexBar"\nlet command = "CodexBarCLI"\nlet widget = "CodexBarWidget.appex"\nlet path = "install/bin/CodexBarCLI"\nlet team = "CodexBarTeamID"\nlet own = "com.romanfabiian.maplebar"\n'
        self.assertEqual(transform('Sources/CodexBarCore/RemoteCLICommand.swift', source, {}), source)

    def test_built_cli_fixture(self):
        self.assertEqual(transform('Tests/CodexBarTests/CLIEntryTests.swift', 'TestBuildProducts.executableURL(named: "CodexBarCLI")', {}), 'TestBuildProducts.executableURL(named: "MapleBarCLI")')

    def test_packager_and_safety_sentinel(self):
        source = 'install_binary "CodexBar" "$APP/Contents/MacOS/$APP_EXECUTABLE"\ninstall_binary "CodexBarCLI" "$APP/Contents/Helpers/MapleBarCLI"\nfor name in CodexBar CodexBarCLI CodexBarClaudeWatchdog; do\nassert \'pkill -x "CodexBar"\' not in runner\n'
        out = transform('Scripts/package_app.sh', source, {})
        self.assertIn('install_binary "MapleBar"', out)
        self.assertIn('install_binary "MapleBarCLI"', out)
        self.assertIn('for name in MapleBar MapleBarCLI MapleBarClaudeWatchdog;', out)
        self.assertIn('pkill -x "CodexBar"', out)

    def test_path_moves(self):
        for old, new in [('Sources/CodexBarCore/CodexBarCoreResources.swift', 'Sources/MapleBarCore/MapleBarCoreResources.swift'), ('Tests/CodexBarTests/Fixtures/CodexBar.swift', 'Tests/MapleBarTests/Fixtures/CodexBar.swift'), ('WidgetExtension/CodexBarWidgetExtension.xcodeproj/project.pbxproj', 'WidgetExtension/MapleBarWidgetExtension.xcodeproj/project.pbxproj'), ('Sources/CodexBar/CodexbarApp.swift', 'Sources/MapleBar/MapleBarApp.swift')]:
            self.assertEqual(renamed_path(old), new)

    def test_release_cli_keeps_legacy_archive_name(self):
        source = '--product CodexBarCLI\ninstall -m 0755 "$BIN_DIR/CodexBarCLI" "$OUT_DIR/CodexBarCLI"\n'
        self.assertEqual(transform('.github/workflows/release-cli.yml', source, {}), '--product MapleBarCLI\ninstall -m 0755 "$BIN_DIR/MapleBarCLI" "$OUT_DIR/CodexBarCLI"\n')


if __name__ == '__main__':
    unittest.main()
