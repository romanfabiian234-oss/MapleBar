import AppKit
import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct AgentSessionGitRepositoryTests {
    @Test
    func `repository association persists per session host and provider without changing cwd`() {
        let defaults = InMemoryUserDefaults()
        let repositories = AgentSessionGitRepositories(defaults: defaults)
        let session = self.session(id: "session", cwd: "/workspace")
        repositories.connect("/workspace/work/Project", to: session)
        let reloaded = AgentSessionGitRepositories(defaults: defaults)
        #expect(reloaded.directory(for: session) == "/workspace/work/Project")
        #expect(session.cwd == "/workspace")
        var other = session
        other.id = "other"
        #expect(reloaded.directory(for: other) == "/workspace")
        other = session
        other.host = "other-host"
        #expect(reloaded.directory(for: other) == "/workspace")
        other = session
        other.provider = .claude
        #expect(reloaded.directory(for: other) == "/workspace")
        repositories.connect("relative/project", to: session)
        #expect(repositories.directory(for: session) == "/workspace/work/Project")
    }

    @Test
    func `a fork inherits only an explicitly connected parent in the same working directory`() throws {
        let root = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let transcript = root.appendingPathComponent("fork.jsonl")
        let data = try JSONSerialization.data(withJSONObject: [
            "type": "session_meta", "payload": ["id": "parent", "cwd": root.path],
        ])
        try (data + Data([10])).write(to: transcript)
        let repositories = AgentSessionGitRepositories(defaults: InMemoryUserDefaults())
        let parent = self.session(id: "parent", cwd: root.path)
        repositories.connect(root.appendingPathComponent("Project").path, to: parent)
        var child = self.session(id: "child", cwd: root.path)
        child.transcriptPath = transcript.path
        #expect(repositories.directory(for: child) == root.appendingPathComponent("Project").path)
        var otherProject = child
        otherProject.cwd = "/unrelated-project"
        #expect(repositories.directory(for: otherProject) == "/unrelated-project")
        repositories.connect(root.appendingPathComponent("Other").path, to: child)
        #expect(repositories.directory(for: child) == root.appendingPathComponent("Other").path)
    }

    @Test
    func `hover reads changes from the connected repository rather than the chat container`() async throws {
        let root = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = root.appendingPathComponent("work/Project")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-C", repository.path, "init", "-q"]
        try git.run()
        git.waitUntilExit()
        try #require(git.terminationStatus == 0)
        try "new file".write(to: repository.appendingPathComponent("draft.txt"), atomically: true, encoding: .utf8)
        let session = self.session(id: "connected", cwd: root.path)
        let repositories = AgentSessionGitRepositories(defaults: InMemoryUserDefaults())
        repositories.connect(repository.path, to: session)
        let model = AgentSessionDetailsModel(
            session: session,
            isRemote: false,
            repositoryDirectory: { repositories.directory(for: session) },
            loader: { nil })
        model.start()
        defer { model.stop() }
        try await self.waitFor { model.gitRoot != nil }
        let connectedRoot = try URL(fileURLWithPath: #require(model.gitRoot))
        let connectedID = try connectedRoot.resourceValues(forKeys: [.fileResourceIdentifierKey])
            .fileResourceIdentifier as? NSObject
        let expectedID = try repository.resourceValues(forKeys: [.fileResourceIdentifierKey])
            .fileResourceIdentifier as? NSObject
        #expect(try #require(connectedID) == #require(expectedID))
        #expect(model.files.map(\.path) == ["draft.txt"])
        #expect(model.files.first?.isUntracked == true)
        #expect(model.session.cwd == root.path)
        model.stop()
        #expect(model.gitRoot == nil && model.files.isEmpty)
    }

    @Test
    func `missing Git repository has an actionable explanation instead of a generic failure`() async throws {
        let root = try self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AgentSessionDetailsModel(
            session: self.session(id: "no-git", cwd: root.path), isRemote: false, loader: { nil })
        model.start()
        defer { model.stop() }
        try await self.waitFor { model.gitMessage.contains("Выберите папку") }
        #expect(model.gitRoot == nil && model.files.isEmpty)
    }

    @Test
    func `full monitor resolves the same connected root when a session is selected`() {
        let settings = testSettingsStore(suiteName: "git-connection", userDefaults: InMemoryUserDefaults())
        let sessions = AgentSessionsStore(
            settings: settings,
            localScan: { _, _ in .init() },
            remoteHostDiscovery: { [] },
            remoteFetch: { _ in [] })
        let session = self.session(id: "monitor", cwd: "/workspace")
        sessions.gitRepositories.connect("/workspace/work/Project", to: session)
        let model = AgentMonitorModel(sessions: sessions, cachedUsageLoader: { nil }, usageRevision: { nil })
        model.selectSession(session)
        #expect(model.directory == "/workspace/work/Project")
        #expect(model.activity.selectedSession?.id == "monitor")
        model.stop()
    }

    private func session(id: String, cwd: String) -> AgentSession {
        AgentSession(
            id: id,
            provider: .codex,
            source: .desktopApp,
            state: .idle,
            pid: .max,
            cwd: cwd,
            projectName: "Chat",
            startedAt: nil,
            lastActivityAt: nil,
            transcriptPath: nil,
            host: "fixture-host")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("GitConnection-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func waitFor(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(predicate())
    }
}
