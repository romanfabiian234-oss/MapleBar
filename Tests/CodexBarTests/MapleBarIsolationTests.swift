import Foundation
import Testing
@testable import CodexBarCore

struct MapleBarIsolationTests {
    @Test
    func `MapleBar matches only its own application identity`() {
        #expect(MapleBarIdentity.matches("com.romanfabiian.maplebar"))
        #expect(MapleBarIdentity.matches("com.romanfabiian.maplebar.debug.widget"))
        #expect(!MapleBarIdentity.matches("com.romanfabiian.maplebar.unrelated"))
        #expect(!MapleBarIdentity.matches("com.steipete.codexbar"))
        #expect(!MapleBarIdentity.matches("com.steipete.codexbar.debug"))
        #expect(!MapleBarIdentity.matches(nil))
        #expect(MapleBarIdentity.matches("com.romanfabiian.maplebar.debug"))
        #expect(MapleBarIdentity.storageName(for: MapleBarIdentity.bundleID) == "MapleBar")
        #expect(MapleBarIdentity.storageName(for: "com.steipete.codexbar") == "CodexBar")
    }

    @Test
    func `MapleBar config ignores upstream paths and inherited overrides`() {
        let home = URL(fileURLWithPath: "/tmp/maplebar-test-home", isDirectory: true)
        let old = home.appendingPathComponent(".config/codexbar/config.json")
        let config = CodexBarConfigStore.defaultURL(
            home: home,
            environment: [
                "CODEXBAR_CONFIG": old.path,
                "XDG_CONFIG_HOME": home.appendingPathComponent(".config").path,
            ],
            isMapleBar: true)
        #expect(config == home.appendingPathComponent(".config/maplebar/config.json"))
        #expect(config != old)
    }

    @Test
    func `upstream config selection is unchanged outside MapleBar`() {
        let home = URL(fileURLWithPath: "/tmp/maplebar-test-home", isDirectory: true)
        let selected = home.appendingPathComponent("custom.json")
        let resolved = CodexBarConfigStore.defaultURL(
            home: home,
            environment: ["CODEXBAR_CONFIG": selected.path],
            isMapleBar: false)
        #expect(resolved == selected)
    }

    @Test
    func `token account directories remain independent`() {
        let maple = FileTokenAccountStore.defaultURL(appName: "MapleBar")
        let upstream = FileTokenAccountStore.defaultURL(appName: "CodexBar")
        #expect(maple != upstream)
        #expect(maple.lastPathComponent == "token-accounts.json")
        #expect(maple.deletingLastPathComponent().lastPathComponent == "MapleBar")
    }

    @Test
    func `app groups do not collide with upstream`() {
        let maple = AppGroupSupport.currentGroupID(
            teamID: "TESTTEAM01", bundleID: MapleBarIdentity.bundleID)
        let legacy = AppGroupSupport.currentGroupID(
            teamID: "TESTTEAM01", bundleID: "com.steipete.codexbar")
        #expect(maple == "TESTTEAM01.com.romanfabiian.maplebar")
        #expect(maple != legacy)
    }

    @Test
    func `widgets share their own host app group including the debug group`() {
        let team = "TESTTEAM01"
        for bundleID in [MapleBarIdentity.bundleID, "\(MapleBarIdentity.bundleID).debug"] {
            #expect(AppGroupSupport.currentGroupID(teamID: team, bundleID: "\(bundleID).widget") ==
                AppGroupSupport.currentGroupID(teamID: team, bundleID: bundleID))
        }
    }

    @Test
    func `Claude prompt preferences resolve the MapleBar host domain`() {
        let domain = ClaudeOAuthKeychainPromptPreference.resolveApplicationDefaultsDomain(
            bundleIdentifier: "com.romanfabiian.maplebar.debug.widget",
            bundleURL: nil,
            executableURL: nil,
            invocationURL: nil)
        #expect(domain == "com.romanfabiian.maplebar.debug")
    }
}
