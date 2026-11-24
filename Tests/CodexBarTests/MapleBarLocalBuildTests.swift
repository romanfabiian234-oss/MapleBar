import Foundation
import Testing
@testable import CodexBar

struct MapleBarLocalBuildTests {
    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func write(_ value: [String: Any], name: String, root: URL) throws {
        let url = root.appendingPathComponent(name)
        try JSONSerialization.data(withJSONObject: value).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func configure(_ root: URL, key: String = "fixture-key") throws {
        try self.write([
            "source": "romanfabiian234-oss/mausebot-bar",
            "updates": "romanfabiian234-oss/maplebar-updates",
            "publicKey": key,
        ], name: "config.json", root: root)
    }

    @Test
    func `unconfigured or mismatched channel never starts a worker`() throws {
        try self.withRoot { root in
            for configured in [false, true] {
                if configured { try self.configure(root, key: "different-key") }
                let result = MapleBarLocalBuild.request(
                    root: root, publicKey: "fixture-key", installedBuild: 186,
                    running: { _ in false }, launch: { Issue.record("Unexpected launch"); return false })
                #expect(result == .finished(.checkPublished))
            }
        }
    }

    @Test
    func `already published newer build avoids recompilation`() throws {
        try self.withRoot { root in
            try self.configure(root)
            try self.write(["phase": "published", "updatedAt": 1.0, "publishedBuild": 187],
                           name: "status.json", root: root)
            let result = MapleBarLocalBuild.request(
                root: root, publicKey: "fixture-key", installedBuild: 186,
                running: { _ in false }, launch: { Issue.record("Unexpected launch"); return false })
            #expect(result == .finished(.checkPublished))
        }
    }

    @Test
    func `active worker is joined without restarting it`() throws {
        try self.withRoot { root in
            try self.configure(root)
            try self.write(["phase": "testing", "updatedAt": 2.0, "publishedBuild": 186],
                           name: "status.json", root: root)
            let result = MapleBarLocalBuild.request(
                root: root, publicKey: "fixture-key", installedBuild: 186,
                running: { _ in true }, launch: { Issue.record("Unexpected restart"); return false })
            #expect(result == .watching(MapleBarLocalBuild.snapshot(at: root)))
        }
    }

    @Test
    func `manual request starts one worker and retains stale baseline`() throws {
        try self.withRoot { root in
            try self.configure(root)
            try self.write(["phase": "up-to-date", "updatedAt": 3.0, "publishedBuild": 186],
                           name: "status.json", root: root)
            var calls = 0
            let result = MapleBarLocalBuild.request(
                root: root, publicKey: "fixture-key", installedBuild: 186,
                running: { _ in false }, launch: { calls += 1; return true })
            let baseline = MapleBarLocalBuild.snapshot(at: root)
            #expect(result == .watching(baseline))
            #expect(calls == 1)
            #expect(baseline?.isNewerThan(baseline) == false)
        }
    }

    @Test
    func `worker acquired lock during launch joins instead of failing`() throws {
        try self.withRoot { root in
            try self.configure(root)
            var probes = 0
            let result = MapleBarLocalBuild.request(
                root: root, publicKey: "fixture-key", installedBuild: 186,
                running: { _ in probes += 1; return probes == 2 }, launch: { false })
            #expect(result == .watching(nil))
        }
    }

    @Test
    func `disabled service reports failure rather than pretending up to date`() throws {
        try self.withRoot { root in
            try self.configure(root)
            let result = MapleBarLocalBuild.request(
                root: root, publicKey: "fixture-key", installedBuild: 186,
                running: { _ in false }, launch: { false })
            #expect(result == .finished(.stopped("launch-agent-unavailable")))
        }
    }

    @Test(arguments: ["failed", "retry-later", "deferred-power-or-heat", "deferred-storage", "superseded"])
    func `deferred or failed build does not request installation`(phase: String) throws {
        try self.withRoot { root in
            try self.write(["phase": phase, "updatedAt": 4.0], name: "status.json", root: root)
            let status = try #require(MapleBarLocalBuild.snapshot(at: root))
            #expect(status.outcome == .stopped(phase))
            #expect(status.isNewerThan(nil))
        }
    }

    @Test(arguments: ["published", "up-to-date", "testing", "building"])
    func `only fresh terminal success requests Sparkle`(phase: String) throws {
        try self.withRoot { root in
            try self.write(["phase": "up-to-date", "updatedAt": 1.0], name: "status.json", root: root)
            let baseline = try #require(MapleBarLocalBuild.snapshot(at: root))
            try self.write(["phase": phase, "updatedAt": 2.0], name: "status.json", root: root)
            let status = try #require(MapleBarLocalBuild.snapshot(at: root))
            #expect(status.isNewerThan(baseline))
            #expect(status.outcome == (status.isActive ? nil : .checkPublished))
        }
    }

    @Test
    func `status symlink and nonprivate state are ignored`() throws {
        try self.withRoot { root in
            try self.write(["phase": "published", "updatedAt": 1.0], name: "fixture.json", root: root)
            let status = root.appendingPathComponent("status.json")
            try FileManager.default.createSymbolicLink(
                at: status, withDestinationURL: root.appendingPathComponent("fixture.json"))
            #expect(MapleBarLocalBuild.snapshot(at: root) == nil)
            try FileManager.default.removeItem(at: status)
            try self.write(["phase": "published", "updatedAt": 1.0], name: "status.json", root: root)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: status.path)
            #expect(MapleBarLocalBuild.snapshot(at: root) == nil)
        }
    }
}
