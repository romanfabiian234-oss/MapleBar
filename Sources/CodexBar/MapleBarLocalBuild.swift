import Darwin
import Foundation

/// Starts only the existing user-owned LaunchAgent. Sparkle remains the sole installer.
enum MapleBarLocalBuild {
    private static let label = "com.romanfabiian.maplebar.local-updates"
    private static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MapleBar/Updates", isDirectory: true)

    struct Snapshot: Decodable, Sendable, Equatable {
        let phase: String
        let updatedAt: Double
        let publishedBuild: Int?
        let step: String?
        let stepIndex: Int?
        let stepTotal: Int?

        var isActive: Bool {
            ["cloning", "checking", "testing", "building", "publishing"].contains(self.phase)
        }

        var outcome: Outcome? {
            switch self.phase {
            case "published", "up-to-date": .checkPublished
            case "failed", "retry-later", "deferred-power-or-heat", "deferred-storage", "superseded":
                .stopped(self.phase)
            default: nil
            }
        }

        func isNewerThan(_ previous: Self?) -> Bool {
            self.updatedAt != previous?.updatedAt
        }
    }

    enum Outcome: Equatable, Sendable {
        case checkPublished
        case stopped(String)
    }

    enum Request: Equatable, Sendable {
        case finished(Outcome)
        case watching(Snapshot?)
    }

    private struct Config: Decodable {
        let source: String
        let updates: String
        let publicKey: String
    }

    /// Read bounded, owner-only regular files, never the signing key or build log.
    private static func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_uid == getuid(), info.st_mode & 0o077 == 0,
              info.st_size > 0, info.st_size <= 1024 * 1024,
              let data = try? handle.read(upToCount: Int(info.st_size)),
              data.count == Int(info.st_size) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func snapshot(at root: URL) -> Snapshot? {
        self.read(Snapshot.self, at: root.appendingPathComponent("status.json"))
    }

    private static func workerRunning(at root: URL) -> Bool {
        let descriptor = open(root.appendingPathComponent("worker.lock").path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { return false }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK || errno == EAGAIN
    }

    private static func kickstart() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        // Never use -k: it would terminate an active build.
        process.arguments = ["kickstart", "gui/\(getuid())/\(self.label)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(15))
            while process.isRunning, clock.now < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            guard !process.isRunning else {
                // Stop only the launchctl request, never the worker it may have started.
                process.terminate()
                return false
            }
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    static func request(
        root: URL,
        publicKey: String,
        installedBuild: Int?,
        running: (URL) -> Bool,
        launch: () -> Bool) -> Request
    {
        // Other Macs, previews and unrelated channels remain download-only.
        guard let config = self.read(Config.self, at: root.appendingPathComponent("config.json")),
              config.publicKey == publicKey,
              config.source == "romanfabiian234-oss/mausebot-bar",
              config.updates == "romanfabiian234-oss/maplebar-updates" else { return .finished(.checkPublished) }
        let previous = self.snapshot(at: root)
        if let installedBuild, let publishedBuild = previous?.publishedBuild, publishedBuild > installedBuild {
            return .finished(.checkPublished)
        }
        if running(root) || launch() || running(root) {
            return .watching(previous)
        }
        return .finished(.stopped("launch-agent-unavailable"))
    }

    static func run(
        publicKey: String,
        installedBuild: Int?,
        progress: @escaping @MainActor @Sendable (Snapshot) -> Void) async -> Outcome
    {
        let root = self.root
        let request = await Task.detached(priority: .utility) {
            self.request(
                root: root,
                publicKey: publicKey,
                installedBuild: installedBuild,
                running: self.workerRunning,
                launch: self.kickstart)
        }.value
        let previous: Snapshot?
        switch request {
        case let .finished(outcome): return outcome
        case let .watching(snapshot): previous = snapshot
        }
        return await self.watch(
            previous: previous,
            sample: {
                await Task.detached(priority: .utility) {
                    (self.snapshot(at: root), self.workerRunning(at: root))
                }.value
            },
            progress: progress)
    }

    static func watch(
        previous: Snapshot?,
        sample: @Sendable () async -> (Snapshot?, Bool),
        progress: @MainActor @Sendable (Snapshot) -> Void,
        pollInterval: Duration = .seconds(2),
        discoveryTimeout: Duration = .seconds(180),
        timeout: Duration = .seconds(8 * 60 * 60)) async -> Outcome
    {
        let clock = ContinuousClock()
        let started = clock.now
        // A fetch can take two minutes; ignore the previous terminal status during discovery.
        let discoveryDeadline = started.advanced(by: discoveryTimeout)
        let deadline = started.advanced(by: timeout)
        var displayed: Snapshot?
        var sawFreshStatus = false
        while !Task.isCancelled, clock.now < deadline {
            let (snapshot, running) = await sample()
            guard !Task.isCancelled else { break }
            if let snapshot {
                let fresh = snapshot.isNewerThan(previous)
                sawFreshStatus = sawFreshStatus || fresh
                if fresh || (snapshot.isActive && running), snapshot != displayed {
                    displayed = snapshot
                    await progress(snapshot)
                }
                if fresh, let outcome = snapshot.outcome { return outcome }
            }
            if !running, sawFreshStatus || clock.now >= discoveryDeadline {
                // The worker writes terminal status before releasing its lock. Read again if the
                // first snapshot preceded that write. Never interpret a stale success as current.
                let (final, stillRunning) = await sample()
                guard !Task.isCancelled else { break }
                if let final, final.isNewerThan(previous), let outcome = final.outcome {
                    if final != displayed { await progress(final) }
                    return outcome
                }
                if !stillRunning { return .stopped("worker-stopped") }
            }
            do { try await Task.sleep(for: pollInterval) } catch { break }
        }
        // Monitoring expiry never kills a compiler or changes the release state.
        return .stopped("monitoring-ended")
    }
}
