import AppKit
import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct MapleBarUpdateTests {
    private func configuration() -> [String: Any] {
        [
            "CFBundleIdentifier": "com.romanfabiian.maplebar",
            "MapleBarLocalUpdates": true,
            "SUFeedURL": MapleBarUpdatePolicy.feedURL,
            "SUPublicEDKey": Data(0..<32).base64EncodedString(),
            "SUVerifyUpdateBeforeExtraction": true,
            "SURequireSignedFeed": true,
            "SUSignedFeedFailureExpirationInterval": 0,
        ]
    }

    @Test
    func `local channel requires a verified app and every signature safeguard`() {
        let valid = self.configuration()
        #expect(MapleBarUpdatePolicy.permitsLocalUpdates(info: valid, signatureIsValid: true))
        #expect(!MapleBarUpdatePolicy.permitsLocalUpdates(info: valid, signatureIsValid: false))
        for key in valid.keys {
            var missing = valid
            missing.removeValue(forKey: key)
            #expect(!MapleBarUpdatePolicy.permitsLocalUpdates(info: missing, signatureIsValid: true))
        }
    }

    @Test
    func `preview upstream identity invalid keys and changed feed cannot enable local updates`() {
        for (key, value) in [
            ("CFBundleIdentifier", "com.steipete.codexbar"),
            ("CFBundleIdentifier", "com.romanfabiian.maplebar.debug"),
            ("SUFeedURL", "http://raw.githubusercontent.com/romanfabiian234-oss/maplebar-updates/main/appcast.xml"),
            ("SUFeedURL", MapleBarUpdatePolicy.feedURL + "?redirect=elsewhere"),
            ("SUPublicEDKey", MapleBarUpdatePolicy.upstreamKey),
            ("SUPublicEDKey", "invalid"),
        ] {
            var invalid = self.configuration()
            invalid[key] = value
            #expect(!MapleBarUpdatePolicy.permitsLocalUpdates(info: invalid, signatureIsValid: true))
        }
    }

    @Test
    func `refresh requests checks or staged installation without changing saved preferences`() {
        let updater = CounterUpdater()
        updater.checkForUpdatesFromRefresh()
        #expect(updater.checks == 1 && updater.installs == 0)
        updater.updateStatus.isUpdateReady = true
        updater.checkForUpdatesFromRefresh()
        #expect(updater.checks == 1 && updater.installs == 1)
        updater.updateStatus.isInstalling = true
        updater.checkForUpdatesFromRefresh()
        #expect(updater.installs == 1)
        updater.updateStatus.isInstalling = false
        updater.isAvailable = false
        updater.checkForUpdatesFromRefresh()
        #expect(updater.installs == 1)
        #expect(!updater.automaticallyChecksForUpdates && !updater.automaticallyDownloadsUpdates)
    }

    @Test
    func `MapleBar refresh menu and shortcut preserve usage refresh and request application updates`() async throws {
        let previous = ProcessInfo.processInfo.environment["MAPLEBAR_APP_CONTEXT"]
        setenv("MAPLEBAR_APP_CONTEXT", "1", 1)
        defer {
            if let previous {
                setenv("MAPLEBAR_APP_CONTEXT", previous, 1)
            } else {
                unsetenv("MAPLEBAR_APP_CONTEXT")
            }
        }
        let updater = CounterUpdater()
        updater.updateStatus.isUpdateReady = true
        let settings = testSettingsStore(suiteName: "MapleBarRefresh", userDefaults: InMemoryUserDefaults())
        settings.refreshFrequency = .manual
        settings.statusChecksEnabled = false
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let environment = ["HOME": home.path, "CODEX_HOME": home.appendingPathComponent(".codex").path]
        let store = UsageStore(
            fetcher: UsageFetcher(environment: environment),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: environment)
        let controller = StatusItemController(
            store: store,
            settings: settings,
            account: AccountInfo(email: nil, plan: nil),
            updater: updater,
            preferencesSelection: PreferencesSelection(),
            statusBar: .system)
        defer {
            controller.prepareForAppShutdown()
            controller.releaseStatusItemsForTesting()
        }
        var usageRefreshes = 0
        controller._test_manualRefreshOperation = { usageRefreshes += 1 }
        controller.refreshMenuItem(NSMenuItem())
        let deadline = ContinuousClock.now + .seconds(5)
        while !controller.manualRefreshTasks.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(usageRefreshes == 1 && updater.installs == 1)
        updater.updateStatus.isUpdateReady = false
        controller.refreshNow()
        while !controller.manualRefreshTasks.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(usageRefreshes == 2 && updater.checks == 1)
        controller.prepareForAppShutdown()
        controller.refreshNow()
        #expect(usageRefreshes == 2 && updater.checks == 1)
    }

    private final class CounterUpdater: UpdaterProviding {
        var automaticallyChecksForUpdates = false
        var automaticallyDownloadsUpdates = false
        var isAvailable = true
        let unavailableReason: String? = nil
        let updateStatus = UpdateStatus()
        var checks = 0
        var installs = 0
        func checkForUpdates(_ sender: Any?) { self.checks += 1 }
        func installUpdate() { self.installs += 1 }
    }
}
