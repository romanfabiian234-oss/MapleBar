import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
@Suite(.serialized)
struct AgentMonitorWindowSmokeTests {
    @Test
    func `selected diff follows file events even when Git status and counts are unchanged`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-C", root.path, "init", "-q"]
        try git.run()
        git.waitUntilExit()
        try #require(git.terminationStatus == 0)

        let file = root.appendingPathComponent("draft.txt")
        try "before\n".write(to: file, atomically: true, encoding: .utf8)
        let settings = testSettingsStore(
            suiteName: "AgentMonitorWindowSmokeTests",
            userDefaults: InMemoryUserDefaults())
        let sessions = AgentSessionsStore(
            settings: settings,
            localScan: { _, _ in .init() },
            remoteHostDiscovery: { [] },
            remoteFetch: { _ in [] })
        let model = AgentMonitorModel(sessions: sessions, cachedUsageLoader: { nil }, usageRevision: { nil })
        model.selectDirectory(root.path)
        model.start()
        defer { model.stop() }

        try await self.waitFor { model.snapshot != nil }
        let snapshot = try #require(model.snapshot)
        let selected = try #require(snapshot.files.first(where: { $0.path == "draft.txt" }))
        model.selectFile(selected)
        try await self.waitFor { model.diffText.contains("+before") }

        try "after!\n".write(to: file, atomically: true, encoding: .utf8)
        try await self.waitFor { model.diffText.contains("+after!") }
        #expect(model.snapshot == snapshot)
        #expect(model.selectedFile == selected.path)
    }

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

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }
}
