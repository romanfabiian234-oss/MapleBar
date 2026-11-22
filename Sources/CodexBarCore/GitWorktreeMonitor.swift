import Foundation

/// Read-only, bounded Git observations for a user-selected directory.
/// Git changes describe the working tree, not which agent made each edit.
public struct GitChangedFile: Identifiable, Sendable, Equatable {
    public let path: String
    public let status: String
    public let additions: Int?
    public let deletions: Int?

    public var id: String {
        self.path
    }

    public var isUntracked: Bool {
        self.status == "??"
    }
}

public struct GitWorktreeSnapshot: Sendable, Equatable {
    public let root: String
    public let files: [GitChangedFile]
    public let isTruncated: Bool

    public var additions: Int {
        self.files.reduce(0) { $0 + ($1.additions ?? 0) }
    }

    public var deletions: Int {
        self.files.reduce(0) { $0 + ($1.deletions ?? 0) }
    }
}

public enum GitWorktreeError: Error, LocalizedError {
    case unavailable
    case notRepository
    case tooMuchOutput
    case invalidPath
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .unavailable: "Git is unavailable or could not inspect this directory."
        case .notRepository: "Choose a directory inside a Git repository."
        case .tooMuchOutput: "Git output exceeded the safe preview limit."
        case .invalidPath: "The selected file path is invalid."
        case .timedOut: "Git took too long to inspect this worktree."
        }
    }
}

public final class GitWorktreeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        self.lock.withLock { self.cancelled = true }
    }

    func check() throws {
        if self.lock.withLock({ self.cancelled }) { throw CancellationError() }
    }
}

public struct GitWorktreeReader: Sendable {
    public static let maxFiles = 300
    private static let maxGitOutput = 1024 * 1024
    private static let maxDiffOutput = 8 * 1024 * 1024
    private typealias LineCounts = (Int, Int)

    private let cancellation: GitWorktreeCancellation
    private let executableURL: URL

    public init(cancellation: GitWorktreeCancellation = GitWorktreeCancellation()) {
        self.init(cancellation: cancellation, executableURL: URL(fileURLWithPath: "/usr/bin/git"))
    }

    init(cancellation: GitWorktreeCancellation, executableURL: URL) {
        self.cancellation = cancellation
        self.executableURL = executableURL
    }

    public func snapshot(at directory: String) throws -> GitWorktreeSnapshot {
        let root = try self.repositoryRoot(at: directory)
        let raw = try self.git(
            ["status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all"],
            at: root)
        let entries = raw.split(separator: 0)
        // Keep both stages separate: HEAD may not exist in a newly initialized repository.
        let unstaged = try self.git(
            ["diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--numstat", "-z"],
            at: root)
        let staged = try self.git(
            ["diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-renames", "--numstat", "-z"],
            at: root)
        let numstat = Self.combine(Self.parseNumstat(unstaged), Self.parseNumstat(staged))
        let files = entries.prefix(Self.maxFiles).compactMap { entry -> GitChangedFile? in
            guard entry.count >= 4, entry[entry.startIndex + 2] == 32,
                  let status = String(data: Data(entry.prefix(2)), encoding: .utf8),
                  let path = String(data: Data(entry.dropFirst(3)), encoding: .utf8),
                  !path.isEmpty
            else { return nil }
            let pair = numstat[path]
            return GitChangedFile(
                path: path, status: status, additions: pair?.0, deletions: pair?.1)
        }
        return GitWorktreeSnapshot(
            root: root,
            files: files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending },
            isTruncated: entries.count > Self.maxFiles)
    }

    public func diff(at directory: String, path: String, isUntracked: Bool) throws -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\0"),
              !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.lowercased() == ".git" })
        else { throw GitWorktreeError.invalidPath }
        let root = try self.repositoryRoot(at: directory)
        if isUntracked {
            // Preview untracked files only after a direct user selection.
            // Reject symlinks/escapes and large files before invoking Git.
            let repository = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath()
            let file = repository.appendingPathComponent(path)
            let resolved = file.resolvingSymlinksInPath()
            let prefix = repository.path == "/" ? "/" : repository.path + "/"
            guard resolved.path.hasPrefix(prefix),
                  (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                  attributes[.type] as? FileAttributeType == .typeRegular
            else { throw GitWorktreeError.invalidPath }
            let size = (attributes[.size] as? NSNumber)?.uint64Value ?? .max
            guard size <= UInt64(80 * 1024) else {
                throw GitWorktreeError.tooMuchOutput
            }
            let content = try self.git(
                ["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--", "/dev/null", path],
                at: root,
                limit: Self.maxDiffOutput,
                allowDifferenceExit: true)
            return String(data: content, encoding: .utf8) ?? "Binary or non-UTF-8 file."
        }
        let unstaged = try self.git(
            ["diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--", path],
            at: root,
            limit: Self.maxDiffOutput)
        let staged = try self.git(
            ["diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-renames", "--", path],
            at: root,
            limit: Self.maxDiffOutput)
        guard unstaged.count + staged.count <= Self.maxDiffOutput else {
            throw GitWorktreeError.tooMuchOutput
        }
        let output = staged + unstaged
        return String(data: output, encoding: .utf8) ?? "Binary or non-UTF-8 diff."
    }

    private func repositoryRoot(at directory: String) throws -> String {
        guard !directory.isEmpty else { throw GitWorktreeError.invalidPath }
        let raw = try self.git(["rev-parse", "--show-toplevel"], at: directory, limit: 4096)
        guard let root = String(data: raw, encoding: .utf8)?
            .trimmingCharacters(in: .newlines), !root.isEmpty
        else { throw GitWorktreeError.notRepository }
        return root
    }

    private static func combine(_ first: [String: LineCounts], _ second: [String: LineCounts]) -> [String: LineCounts] {
        var result = first
        for (path, count) in second {
            let previous = result[path] ?? (0, 0)
            result[path] = (previous.0 + count.0, previous.1 + count.1)
        }
        return result
    }

    private static func parseNumstat(_ data: Data) -> [String: LineCounts] {
        var result: [String: LineCounts] = [:]
        for row in data.split(separator: 0) {
            guard let text = String(data: Data(row), encoding: .utf8) else { continue }
            let parts = text.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let additions = Int(parts[0]), let deletions = Int(parts[1])
            else { continue } // Binary changes have '-' instead of line counts.
            result[String(parts[2])] = (additions, deletions)
        }
        return result
    }

    private func git(
        _ arguments: [String],
        at directory: String,
        limit: Int = Self.maxGitOutput,
        allowDifferenceExit: Bool = false) throws -> Data
    {
        try self.cancellation.check()
        let process = Process()
        process.executableURL = self.executableURL
        process.arguments = [
            "--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false", "-C", directory,
        ] + arguments
        process.environment = [
            "HOME": NSHomeDirectory(),
            "PATH": "/usr/bin:/bin",
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_NO_LAZY_FETCH": "1",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let capture = ProcessPipeCapture(pipe: output, maxBytes: limit + 1)
        let completed = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completed.signal() }
        do {
            try process.run()
        } catch {
            throw GitWorktreeError.unavailable
        }
        defer { ProcessExitRelease.afterExit(process) }
        capture.start()
        let deadline = ContinuousClock.now + .seconds(5)
        do {
            while completed.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
                try self.cancellation.check()
                if ContinuousClock.now >= deadline { throw GitWorktreeError.timedOut }
            }
            try self.cancellation.check()
        } catch {
            SubprocessRunner.terminateProcess(process, processGroup: nil)
            capture.stop()
            throw error
        }
        let data = capture.finishSynchronously(timeout: 0.5)
        guard data.count <= limit else { throw GitWorktreeError.tooMuchOutput }
        guard capture.reachedEOF else { throw GitWorktreeError.timedOut }
        guard process.terminationStatus == 0 ||
            (allowDifferenceExit && process.terminationStatus == 1)
        else { throw GitWorktreeError.notRepository }
        return data
    }
}
