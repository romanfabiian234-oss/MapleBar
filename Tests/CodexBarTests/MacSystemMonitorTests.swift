import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct MacSystemMonitorTests {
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
