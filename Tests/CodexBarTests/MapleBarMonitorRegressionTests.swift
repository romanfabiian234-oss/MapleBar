import Foundation
import Testing
@testable import CodexBarCore

struct MapleBarMonitorRegressionTests {
    private func record(_ id: Int) -> Data {
        let line = """
        {"timestamp":"2026-11-21T18:20:00Z","type":"event_msg","payload":{"type":"item_completed",
        "thread_id":"owned","turn_id":"turn","item":{"id":"\(id)","type":"CommandExecution","exit_code":0}}}
        """
        return Data((line.replacingOccurrences(of: "\n", with: "") + "\n").utf8)
    }

    @Test
    func `preview keeps newest operations beyond cap and resumes an incomplete append`() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var data = Data()
        for id in 0...20000 {
            data.append(self.record(id))
        }
        try data.write(to: file)
        let source = SessionToolActivitySource(fileURL: file, sessionID: "owned")
        let store = SessionToolActivityStore()
        let initial = try await store.loadPreview(source: source)
        #expect(initial.operations.first?.id.itemID == "20000")
        #expect(initial.operations.count == 20000)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let next = self.record(20001)
        try handle.write(contentsOf: next.prefix(next.count / 2))
        let incomplete = try await store.loadPreview(source: source)
        #expect(incomplete.operations.first?.id.itemID == "20000")
        try handle.write(contentsOf: next.suffix(next.count - next.count / 2))
        let appended = try await store.loadPreview(source: source)
        #expect(appended.operations.first?.id.itemID == "20001")
        #expect(appended.operations.count == 20000)
        #expect(try await store.loadPreview(source: source) == appended)
    }

    @Test
    func `preview reaches latest operation beyond 256 megabytes and resets after replacement`() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 300 * 1024 * 1024)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([10]) + self.record(1))
        try handle.close()
        let source = SessionToolActivitySource(fileURL: file, sessionID: "owned")
        let store = SessionToolActivityStore()
        let latest = try await store.loadPreview(source: source)
        #expect(latest.operations.map(\.id.itemID) == ["1"])
        #expect(latest.isPartial)
        try self.record(2).write(to: file, options: .atomic)
        let replaced = try await store.loadPreview(source: source)
        #expect(replaced.operations.map(\.id.itemID) == ["2"])
        #expect(!replaced.isPartial)
    }

    @Test
    func `cancelling Git terminates its running subprocess promptly`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("slow-git")
        let ready = root.appendingPathComponent("ready")
        try "#!/bin/sh\necho $$ > '\(ready.path)'\nsleep 30\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let cancellation = GitWorktreeCancellation()
        let task = Task.detached {
            try GitWorktreeReader(cancellation: cancellation, executableURL: executable).snapshot(at: root.path)
        }
        defer { cancellation.cancel() }
        let deadline = ContinuousClock.now + .seconds(5)
        while !FileManager.default.fileExists(atPath: ready.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(FileManager.default.fileExists(atPath: ready.path))
        let start = ContinuousClock.now
        cancellation.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(start.duration(to: .now) < .seconds(2))
    }

    @Test
    func `CPU uses deltas and never invents an initial reading`() {
        #expect(MacResourceSample.cpuPercent(previous: nil, current: [1, 2, 3, 4]) == nil)
        #expect(abs((MacResourceSample.cpuPercent(previous: [0, 0, 0, 0], current: [20, 10, 70, 0]) ?? -1) - 30) <
            0.001)
        #expect(MacResourceSample.cpuPercent(previous: [1, 2, 3, 4], current: [1, 2, 3, 4]) == nil)
    }
}
