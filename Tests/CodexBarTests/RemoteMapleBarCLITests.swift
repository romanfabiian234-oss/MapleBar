import Foundation
import Testing
@testable import CodexBarCore

struct RemoteMapleBarCLITests {
    @Test
    func `MapleBar remote sessions negotiate legacy JSON without starting upstream CLI`() throws {
        let result = try self.run(
            command: RemoteSessionFetcher.remoteSessionsCommand(),
            mapleScript: "[ \"$2\" = --json-v2 ] && exit 2\nprintf '[]'\n")
        #expect(result.status == 0)
        #expect(result.output == "[]")
        #expect(result.calls == "maplebar:sessions --json-v2\nmaplebar:sessions --json\n")
    }

    @Test
    func `focus preserves a quoted session ID as a single literal argument`() throws {
        let id = "thread' with spaces; exit 99"
        let result = try self.run(
            command: RemoteSessionFetcher.remoteFocusCommand(sessionID: id),
            mapleScript: "printf '%s\\n' \"$#\" \"$3\"\n")
        #expect(result.status == 0)
        #expect(result.output == "3\n\(id)\n")
        #expect(!result.calls.contains("codexbar:"))
    }

    @Test
    func `cost selects MapleBar once and never retries a failed scan through another executable`() throws {
        let arguments = try RemoteCodexCostFetcher.arguments(host: "fixture-host", historyDays: 30, force: true)
        // Exercise SSH's single-quoted payload without login profiles that could replace the isolated PATH.
        let remote = try "sh -c \(#require(arguments.last))"
        #expect(remote.contains("MapleBar.app/Contents/Helpers/MapleBarCLI"))
        #expect(remote.contains("CodexBar.app/Contents/Helpers/CodexBarCLI"))
        let result = try self.run(command: remote, mapleScript: "exit 42\n")
        #expect(result.status == 42)
        #expect(result.calls.split(separator: "\n").count == 1)
        #expect(result.calls.hasPrefix("maplebar:cost --provider codex"))
        #expect(result.calls.contains("--refresh"))
    }

    private func run(command: String, mapleScript: String) throws -> (status: Int32, output: String, calls: String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("remote-cli-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appendingPathComponent("calls")
        for executable in ["maplebar", "codexbar"] {
            let file = root.appendingPathComponent(executable)
            let script = "#!/bin/sh\nprintf '%s:%s\\n' '\(executable)' \"$*\" >> \"$CALL_LOG\"\n" +
                (executable == "maplebar" ? mapleScript : "exit 88\n")
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["PATH": root.path + ":/usr/bin:/bin", "CALL_LOG": log.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return try (
            process.terminationStatus,
            #require(String(bytes: output, encoding: .utf8)),
            String(contentsOf: log, encoding: .utf8))
    }
}
