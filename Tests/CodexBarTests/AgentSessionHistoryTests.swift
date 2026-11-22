import AppKit
import Foundation
import Observation
import SQLite3
import SwiftUI
import Testing
@testable import CodexBar
@testable import CodexBarCore

struct AgentSessionHistoryTests {
    @Test
    func `cached active orphan expires despite another app server and can resume from a new event`() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_795_311_000)
        let directory = root.appendingPathComponent("sessions/2026/11/22")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("rollout-orphan.jsonl")
        try Self.journal(id: "orphan", event: "task_started")
            .write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        let scanner = LocalAgentSessionScanner(
            processOutputProvider: { _ in
                "42 1 Sat Nov 21 17:00:00 2026 /Applications/ChatGPT.app/Contents/Resources/codex app-server"
            },
            cwdProvider: { _, _ in [:] },
            appServerTrustValidator: { _ in true })
        let environment = ["CODEX_HOME": root.path, "HOME": root.path]
        #expect(await scanner.scan(now: now, environment: environment).first?.state == .active)
        #expect(await scanner.scan(now: now.addingTimeInterval(121), environment: environment).first?.state == .idle)
        let later = now.addingTimeInterval(1801)
        #expect(await scanner.scan(now: later, environment: environment).first?.state != .active)
        let resumed = Self.event("task_started").replacingOccurrences(
            of: "2026-11-22T01:30:00Z", with: ISO8601DateFormatter().string(from: later))
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(resumed.utf8))
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
        #expect(await scanner.scan(now: later, environment: environment).first?.state == .active)
        let completed = resumed.replacingOccurrences(of: "task_started", with: "task_complete")
        try handle.write(contentsOf: Data(completed.utf8))
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
        #expect(await scanner.scan(now: later, environment: environment).first?.state == .completed)
    }

    @Test
    func `UTC rollover preserves two distinct threads sharing a project and app server`() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_795_311_000)
        let directory = root.appendingPathComponent("sessions/2026/11/22")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for id in ["thread-a", "thread-b"] {
            let file = directory.appendingPathComponent("rollout-\(id).jsonl")
            try Self.journal(id: id, event: "task_started").write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        }
        let scanner = LocalAgentSessionScanner(
            processOutputProvider: { _ in
                "42 1 Sat Nov 21 17:00:00 2026 /Applications/ChatGPT.app/Contents/Resources/codex app-server"
            },
            cwdProvider: { _, _ in [:] },
            appServerTrustValidator: { _ in true })
        let sessions = await scanner.scan(now: now, environment: ["CODEX_HOME": root.path, "HOME": root.path])
        #expect(Set(sessions.map(\.id)) == ["thread-a", "thread-b"])
        #expect(sessions.allSatisfy { $0.state == .active })
        #expect(sessions.allSatisfy { $0.startedAt != nil && $0.startedAt != $0.lastActivityAt })
    }

    @Test
    func `catalog finds an older session when directory budget is exhausted`() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rollout-old.jsonl")
        try Self.journal(id: "old-session", event: "task_complete")
            .write(to: file, atomically: true, encoding: .utf8)
        try Self.database(at: root.appendingPathComponent("state_5.sqlite"), rows: [
            ("old-session", file.path, "Старая сессия", 100),
        ])
        let scanner = LocalAgentSessionScanner(
            processOutputProvider: { _ in "" },
            cwdProvider: { _, _ in [:] },
            directoryScanStartedAt: { .distantPast })
        let sessions = await scanner.scan(environment: ["CODEX_HOME": root.path, "HOME": root.path])
        #expect(sessions.map(\.id) == ["old-session"])
        #expect(sessions.first?.state == .completed)
    }

    @Test
    func `forks sharing the parents first metadata keep distinct indexed identities`() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_795_311_000)
        let files = [
            root.appendingPathComponent("rollout-child-a.jsonl"),
            root.appendingPathComponent("rollout-child-b.jsonl"),
        ]
        for file in files {
            try Self.journal(id: "parent", event: "task_started")
                .replacingOccurrences(of: "\"source\":\"desktop\"", with: "\"source\":\"exec\"")
                .write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        }
        let databaseURL = root.appendingPathComponent("state_5.sqlite")
        try Self.database(at: databaseURL, rows: [
            ("child-a", files[0].path, "Первый чат", 1_795_311_000),
            ("child-b", files[1].path, "Второй чат", 1_795_311_000),
        ])
        var database: OpaquePointer?
        #expect(sqlite3_open(databaseURL.path, &database) == SQLITE_OK)
        #expect(sqlite3_exec(database, "UPDATE threads SET created_at=1795311100", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(database)
        let scanner = LocalAgentSessionScanner(
            processOutputProvider: { _ in
                "42 1 Sat Nov 21 17:00:00 2026 /Applications/ChatGPT.app/Contents/Resources/codex app-server"
            },
            cwdProvider: { _, _ in [:] },
            appServerTrustValidator: { _ in true })
        let sessions = await scanner.scan(now: now, environment: ["CODEX_HOME": root.path, "HOME": root.path])
        #expect(Set(sessions.map(\.id)) == ["child-a", "child-b"])
        #expect(sessions.allSatisfy { $0.state != .active })
        #expect(sessions.allSatisfy { $0.source == .desktopApp })
        #expect(sessions.allSatisfy { $0.startedAt == Date(timeIntervalSince1970: 1_795_311_100) })
    }

    @Test
    func `incremental lifecycle handles pause resume partial append and file replacement`() throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rollout.jsonl")
        try Self.journal(id: "one", event: "task_started").write(to: file, atomically: true, encoding: .utf8)
        let cache = CodexSessionObservationCache()
        var reads = 0
        let read: (URL) -> CodexRolloutMetadata? = { url in
            reads += 1
            return CodexRolloutFirstLineParser.read(from: url)
        }
        #expect(cache.read(url: file, metadataReader: read)?.state == .active)
        #expect(cache.read(url: file, metadataReader: read)?.state == .active)
        #expect(reads == 1)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let pause = Self.event("turn_aborted")
        try handle.write(contentsOf: Data(pause.dropLast(3).utf8))
        #expect(cache.read(url: file, metadataReader: read)?.state == .active)
        try handle.write(contentsOf: Data(pause.suffix(3).utf8))
        #expect(cache.read(url: file, metadataReader: read)?.state == .idle)
        try handle.write(contentsOf: Data(Self.event("task_started").utf8))
        #expect(cache.read(url: file, metadataReader: read)?.state == .active)
        try handle.write(contentsOf: Data(Self.event("task_complete").utf8))
        #expect(cache.read(url: file, metadataReader: read)?.state == .completed)
        #expect(reads == 1)
        try Self.journal(id: "replacement", event: "task_complete")
            .write(to: file, atomically: true, encoding: .utf8)
        #expect(cache.read(url: file, metadataReader: read)?.metadata.sessionID == "replacement")
        #expect(reads == 2)
    }

    @Test
    func `history paginates tied timestamps and searches Russian without interpreting SQL`() throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appendingPathComponent("state_5.sqlite")
        try Self.database(
            at: database,
            rows: (0..<85).map { ("session-\($0)", "/missing/\($0).jsonl", "ПРОВЕРКА \($0)", 100) })
        let reader = CodexSessionCatalog(databaseURL: database)
        let first = reader.page()
        let second = try reader.page(after: #require(first.nextCursor))
        let third = try reader.page(after: #require(second.nextCursor))
        #expect(first.sessions.count == 40 && second.sessions.count == 40 && third.sessions.count == 5)
        #expect(Set((first.sessions + second.sessions + third.sessions).map(\.id)).count == 85)
        #expect(third.nextCursor == nil)
        #expect(reader.page(search: "проверка", limit: 1).sessions.count == 1)
        #expect(reader.page(search: "' OR 1=1 --").sessions.isEmpty)
        #expect(first.sessions.allSatisfy { $0.state == .completed })
    }

    static func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("session-history-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func journal(id: String, event: String) -> String {
        "{\"timestamp\":\"2026-11-21T01:00:00Z\",\"type\":\"session_meta\",\"payload\":{" +
            "\"id\":\"\(id)\",\"cwd\":\"/fixture/project\",\"source\":\"desktop\"}}\n" + self.event(event)
    }

    static func event(_ type: String) -> String {
        "{\"timestamp\":\"2026-11-22T01:30:00Z\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(type)\"}}\n"
    }

    static func database(at url: URL, rows: [(String, String, String, Int)]) throws {
        var database: OpaquePointer?
        #expect(sqlite3_open(url.path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        #expect(sqlite3_exec(
            database,
            "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER," +
                " updated_at INTEGER, cwd TEXT, title TEXT, source TEXT)",
            nil,
            nil,
            nil) == SQLITE_OK)
        for (id, path, title, updated) in rows {
            let escape: (String) -> String = { $0.replacingOccurrences(of: "'", with: "''") }
            let sql = "INSERT INTO threads VALUES ('\(escape(id))','\(escape(path))',1,\(updated)," +
                "'/fixture/project','\(escape(title))','desktop')"
            #expect(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
        }
    }
}

@MainActor
struct AgentSessionHistoryModelTests {
    @MainActor @Observable
    final class Source {
        var home: String
        init(home: String) { self.home = home }
    }

    @Test
    func `profile change resets history pagination and reopening uses the current source`() async throws {
        let root = try AgentSessionHistoryTests.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let second = root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try AgentSessionHistoryTests.database(
            at: root.appendingPathComponent("state_5.sqlite"),
            rows: (0..<45).map { ("old-\($0)", "/missing/\($0)", "Old \($0)", 100) })
        try AgentSessionHistoryTests.database(
            at: second.appendingPathComponent("state_5.sqlite"),
            rows: [("new", "/missing/new", "New", 50)])
        let source = Source(home: root.path)
        let settings = testSettingsStore(suiteName: "history-switch", userDefaults: InMemoryUserDefaults())
        settings.agentSessionsEnabled = true
        let sessions = AgentSessionsStore(
            settings: settings,
            localScan: { _, _ in .init() },
            remoteHostDiscovery: { [] },
            remoteFetch: { _ in [] })
        let model = AgentMonitorModel(sessions: sessions, cachedUsageLoader: { nil }, usageRevision: {
            AgentMonitorUsageRevision(
                configuration: .init(
                    codexHomePath: source.home, scopeSignature: source.home, historyDays: 30, hidePersonalInfo: false),
                tokenPublicationRevision: 0)
        })
        model.start()
        defer { model.stop() }
        try await self.waitForHistory { !model.history.isLoading && model.history.sessions.count == 40 }
        #expect(model.history.hasMore)
        source.home = second.path
        try await self.waitForHistory { !model.history.isLoading && model.history.sessions.map(\.id) == ["new"] }
        #expect(!model.history.hasMore)
        model.history.search = "Old"
        model.history.load(reset: true)
        try await self.waitForHistory { !model.history.isLoading }
        #expect(model.history.sessions.isEmpty)
        model.stop()
        source.home = root.path
        model.start()
        try await self.waitForHistory { !model.history.isLoading && model.history.sessions.count == 40 }
        #expect(model.history.sessions.allSatisfy { $0.id.hasPrefix("old-") })
    }

    private func waitForHistory(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }

    @Test
    func `duration and activity remain distinct and unknown start stays unknown`() {
        var session = Self.session(id: "one")
        let now = Date(timeIntervalSince1970: 10000)
        session.startedAt = now.addingTimeInterval(-5100)
        session.lastActivityAt = now.addingTimeInterval(-17)
        let subtitle = AgentSessionPresentation.subtitle(session, now: now)
        #expect(subtitle.contains("с начала 1 ч 25 мин"))
        #expect(subtitle.contains("активность 17 с назад"))
        session.startedAt = nil
        #expect(AgentSessionPresentation.subtitle(session, now: now).contains("с начала —"))
    }

    @Test
    func `menu keeps every running thread but only three recent sessions`() {
        let active = (0..<7).map { Self.session(id: "active-\($0)") }
        let recent = (0..<8).map { index in
            var session = Self.session(id: "recent-\(index)")
            session.state = .completed
            return session
        }
        var waiting = Self.session(id: "waiting-without-pid")
        waiting.state = .idle
        let section = MenuDescriptor.agentSessionsSection(localSessions: active + [waiting] + recent, remoteHosts: [])
        let rows = section.entries.compactMap { entry -> AgentSession? in
            if case let .action(_, .focusAgentSession(session, _)) = entry { return session }
            return nil
        }
        #expect(rows.filter { $0.state == .active }.count == 7)
        #expect(rows.filter { $0.state == .completed }.count == 3)
        #expect(rows.contains { $0.id == "waiting-without-pid" })
        #expect(section.entries.contains { if case .action(_, .openAgentMonitor) = $0 { return true }; return false })
    }

    @Test
    func `search cancels an older request and live state overrides history`() async throws {
        let model = AgentSessionHistoryModel { _, query in
            AgentSessionHistoryPage(sessions: [Self.session(id: query)])
        }
        model.search = "old"
        model.load(reset: true)
        model.search = "new"
        model.load(reset: true)
        for _ in 0..<100 where model.isLoading {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.sessions.map(\.id) == ["new"])
        var current = Self.session(id: "new")
        current.state = .idle
        let merged = model.displayedSessions(live: [current])
        #expect(merged.count == 1 && merged.first?.state == .idle)
        model.stop()
    }

    @Test
    func `native session row separates both clocks and hover reads the latest state`() throws {
        var latest = Self.session(id: "native-preview")
        latest.sessionName = "MapleBar — проверка сессий"
        latest.startedAt = Date().addingTimeInterval(-5100)
        latest.lastActivityAt = Date().addingTimeInterval(-17)
        let details = AgentSessionDetailsModel(
            session: latest, isRemote: false, latestSession: { latest }, loader: { nil })
        #expect(details.session.state == .active)
        let row = AgentSessionMenuRowView(
            title: "● ⌘ MapleBar — проверка сессий", width: 310, session: latest)
            .environment(\.colorScheme, .dark)
            .background(Color(red: 0.12, green: 0.12, blue: 0.13))
        let renderer = ImageRenderer(content: row)
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        #expect(image.size.width == 310)
        #expect(image.size.height >= 48 && image.size.height <= 74)
        latest.state = .completed
        #expect(details.session.state == .completed)
        if let directory = ProcessInfo.processInfo.environment["MAPLEBAR_UI_PROOF_DIR"] {
            let data = try #require(image.tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            try #require(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("MapleBar-session-preview.png"))
        }
    }

    nonisolated static func session(id: String) -> AgentSession {
        AgentSession(
            id: id,
            provider: .codex,
            source: .desktopApp,
            state: .active,
            pid: nil,
            cwd: "/fixture/project",
            projectName: "project",
            startedAt: nil,
            lastActivityAt: Date(timeIntervalSince1970: 100),
            transcriptPath: nil,
            host: "test")
    }
}
