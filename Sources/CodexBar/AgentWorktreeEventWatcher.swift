import CodexBarCore
import CoreServices
import Foundation

/// Watches a Git working tree recursively while the Agent Monitor window is open.
/// FSEvents coalesces bursts; a slower periodic refresh handles missed events.
@MainActor
final class AgentWorktreeEventWatcher {
    private let queue = DispatchQueue(
        label: "\(MapleBarIdentity.historyStorageName).agent-worktree-events",
        qos: .utility)
    private let onChange: @MainActor () -> Void
    private var stream: FSEventStreamRef?
    private var observedRoot: String?

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    @discardableResult
    func observe(root: String) -> Bool {
        if self.observedRoot == root, self.stream != nil { return true }
        self.stop()

        var context = Self.streamContext(for: self)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.streamCallback,
            &context,
            [root] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags)
        else { return false }

        FSEventStreamSetDispatchQueue(stream, self.queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        self.observedRoot = root
        return true
    }

    /// Core Services calls the C callbacks on its own queue, including during stream teardown.
    /// Construct them outside the main actor; only the UI notification crosses back.
    private nonisolated static let streamCallback: FSEventStreamCallback = { _, info, eventCount, _, _, _ in
        guard eventCount > 0, let info else { return }
        let watcher = Unmanaged<AgentWorktreeEventWatcher>.fromOpaque(info).takeUnretainedValue()
        Task { @MainActor [weak watcher] in
            watcher?.onChange()
        }
    }

    private nonisolated static func streamContext(for watcher: AgentWorktreeEventWatcher) -> FSEventStreamContext {
        FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(watcher).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<AgentWorktreeEventWatcher>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<AgentWorktreeEventWatcher>.fromOpaque(info).release()
            },
            copyDescription: nil)
    }

    func stop() {
        guard let stream = self.stream else { return }
        self.stream = nil
        self.observedRoot = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
