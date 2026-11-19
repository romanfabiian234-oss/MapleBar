import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
@Suite(.serialized)
struct AgentMonitorWindowSmokeTests {
    @Test
    func `native monitor window creates closes and reopens without replacing its controller`() throws {
        _ = NSApplication.shared
        let settings = testSettingsStore(
            suiteName: "AgentMonitorWindowSmokeTests",
            userDefaults: InMemoryUserDefaults())
        let sessions = AgentSessionsStore(
            settings: settings,
            localScan: { _, _ in .init() },
            remoteHostDiscovery: { [] },
            remoteFetch: { _ in [] })
        let controller = AgentMonitorWindowController(
            sessions: sessions,
            cachedUsageLoader: { nil },
            usageRevision: { nil },
            openCosts: {})
        let window = try #require(controller.window)
        defer { controller.close() }

        #expect(window.identifier?.rawValue == "com.romanfabiian.maplebar.agent-monitor")
        #expect(window.contentViewController != nil)
        #expect(!window.isReleasedWhenClosed)

        controller.present()
        controller.close()
        controller.present()
        #expect(controller.window === window)
        #expect(window.contentViewController != nil)
    }
}
