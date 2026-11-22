import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CodexBar
@testable import CodexBarCore

@MainActor
struct MacSystemMonitorTests {
    @Test
    func `system card renders critical heat and session hover content in native views`() throws {
        let monitor = MacSystemMonitor()
        monitor.cpuPercent = 35
        monitor.sample = MacResourceSample(
            cpuTicks: nil,
            memoryUsed: 9_878_424_781,
            memoryTotal: 17_179_869_184,
            memoryPressure: "Повышенная",
            thermalState: .critical,
            sampledAt: Date())
        let content = MacSystemMonitorView(monitor: monitor, width: 310)
            .environment(\.colorScheme, .dark)
            .background(Color(red: 0.12, green: 0.12, blue: 0.13))
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = try CodexBarLocalizationOverride.$appLanguage.withValue("ru") {
            try #require(renderer.nsImage)
        }
        #expect(image.size.width == 310)
        #expect(image.size.height == 200)
        if let directory = ProcessInfo.processInfo.environment["MAPLEBAR_UI_PROOF_DIR"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("MapleBar-system-preview.png")
            let data = try #require(image.tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
        }
        let session = AgentSession(
            id: "preview",
            provider: .codex,
            source: .desktopApp,
            state: .active,
            pid: nil,
            cwd: nil,
            projectName: "Проверка интерфейса",
            startedAt: nil,
            lastActivityAt: nil,
            transcriptPath: nil,
            host: "local")
        let model = AgentSessionDetailsModel(session: session, isRemote: false, loader: { nil })
        let menu = AgentSessionDetailsMenu(model: model)
        let view = try #require(menu.items.first?.view)
        #expect(view.frame.width == 360)
        #expect(view.frame.height == 480)
        menu.menuWillOpen(menu)
        menu.menuDidClose(menu)
        #expect(model.activity.selectedSession == nil)
    }

    @Test
    func `menu monitor samples while open and drops readings on stop`() async throws {
        let monitor = MacSystemMonitor()
        #expect(monitor.sample == nil)
        monitor.start()
        let deadline = ContinuousClock.now + .seconds(3)
        while monitor.sample == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(monitor.sample?.memoryTotal == ProcessInfo.processInfo.physicalMemory)
        monitor.stop()
        try await Task.sleep(for: .milliseconds(40))
        #expect(monitor.sample == nil)
        #expect(monitor.cpuPercent == nil)
    }
}
