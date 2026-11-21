import CodexBarCore
import Foundation
import Testing

struct GitWorktreeMonitorTests {
    @Test
    func `large diff retains lines beyond the initial page`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = (0..<1500).map { "line \($0)" }.joined(separator: "\n") + "\nLAST-LINE\n"
        try content.write(to: root.appendingPathComponent("large.txt"), atomically: true, encoding: .utf8)
        let diff = try GitWorktreeReader().diff(at: root.path, path: "large.txt", isUntracked: true)
        #expect(diff.contains("+LAST-LINE"))
        #expect(diff.split(separator: "\n").count > 1200)
    }

    @Test
    func `tracked staged and untracked paths remain separate and counts stay correct`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("src/hello world.swift")
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8)
        try self.git(["add", "."], at: root)
        try self.git(["commit", "-qm", "baseline"], at: root)

        try "one\ntwo\nthree\n".write(to: file, atomically: true, encoding: .utf8)
        try self.git(["add", "."], at: root)
        try "one\ntwo\nthree\nfour\n".write(to: file, atomically: true, encoding: .utf8)
        try "local".write(
            to: root.appendingPathComponent("new untracked.txt"), atomically: true, encoding: .utf8)

        let snapshot = try GitWorktreeReader().snapshot(at: root.path)
        #expect(snapshot.files.count == 2)
        let tracked = try #require(snapshot.files.first { $0.path == "src/hello world.swift" })
        #expect(tracked.additions == 2)
        #expect(tracked.deletions == 0)
        let untracked = try #require(snapshot.files.first { $0.path == "new untracked.txt" })
        #expect(untracked.isUntracked)
        #expect(untracked.additions == nil)
        let diff = try GitWorktreeReader().diff(
            at: root.path, path: tracked.path, isUntracked: tracked.isUntracked)
        #expect(diff.contains("+three"))
        #expect(diff.contains("+four"))
        #expect(!diff.contains("new untracked.txt"))
    }

    @Test
    func `selected tracked filenames are literal in staged and unstaged diffs`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let selected = root.appendingPathComponent("report[1].txt")
        let other = root.appendingPathComponent("report1.txt")
        for file in [selected, other] {
            try "original\n".write(to: file, atomically: true, encoding: .utf8)
        }
        try self.git(["add", "."], at: root)
        try self.git(["commit", "-qm", "baseline"], at: root)

        try "selected staged\n".write(to: selected, atomically: true, encoding: .utf8)
        try "other staged\n".write(to: other, atomically: true, encoding: .utf8)
        try self.git(["add", "."], at: root)
        try "selected unstaged\n".write(to: selected, atomically: true, encoding: .utf8)
        try "other unstaged\n".write(to: other, atomically: true, encoding: .utf8)

        let diff = try GitWorktreeReader().diff(at: root.path, path: selected.lastPathComponent, isUntracked: false)
        #expect(diff.contains("+selected staged"))
        #expect(diff.contains("+selected unstaged"))
        #expect(!diff.contains("other staged"))
        #expect(!diff.contains("other unstaged"))
    }

    @Test
    func `empty Git repository does not require HEAD`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        try "pending".write(to: root.appendingPathComponent("pending.txt"), atomically: true, encoding: .utf8)
        let snapshot = try GitWorktreeReader().snapshot(at: root.path)
        #expect(snapshot.files.map(\.path) == ["pending.txt"])
        #expect(snapshot.files[0].isUntracked)
    }

    @Test
    func `nested untracked paths are shown as files instead of directory placeholders`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("new/deep/draft.swift")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "draft".write(to: file, atomically: true, encoding: .utf8)

        let snapshot = try GitWorktreeReader().snapshot(at: root.path)
        #expect(snapshot.files.map(\.path) == ["new/deep/draft.swift"])
        #expect(snapshot.files[0].isUntracked)
    }

    @Test
    func `untracked files have bounded on demand previews`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("draft note.swift")
        try "alpha\nbeta\n".write(to: file, atomically: true, encoding: .utf8)
        let diff = try GitWorktreeReader().diff(
            at: root.path, path: "draft note.swift", isUntracked: true)
        #expect(diff.contains("+alpha"))
        #expect(diff.contains("+beta"))
        #expect(diff.contains("new file mode"))
    }

    @Test
    func `untracked preview does not follow symbolic links outside repository`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        #expect(throws: GitWorktreeError.self) {
            try GitWorktreeReader().diff(at: root.path, path: "link", isUntracked: true)
        }
    }

    @Test
    func `diff rejects paths that escape the selected worktree`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: GitWorktreeError.self) {
            try GitWorktreeReader().diff(at: root.path, path: "../outside", isUntracked: false)
        }
        #expect(throws: GitWorktreeError.self) {
            try GitWorktreeReader().diff(at: root.path, path: "/etc/passwd", isUntracked: false)
        }
        #expect(throws: GitWorktreeError.invalidPath) {
            try GitWorktreeReader().diff(at: root.path, path: ".git/config", isUntracked: true)
        }
    }

    @Test
    func `oversized untracked files are rejected before preview`() throws {
        let root = try self.makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("large.txt")
        try Data(repeating: 65, count: 100 * 1024).write(to: file)
        #expect(throws: GitWorktreeError.tooMuchOutput) {
            try GitWorktreeReader().diff(at: root.path, path: "large.txt", isUntracked: true)
        }
    }

    private func makeRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codexbar-git-monitor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try self.git(["init", "-q"], at: root)
        try self.git(["config", "user.name", "Test"], at: root)
        try self.git(["config", "user.email", "test@example.invalid"], at: root)
        return root
    }

    private func git(_ arguments: [String], at directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
