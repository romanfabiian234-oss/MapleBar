import CoreServices
import Foundation

/// Watches a Git working tree recursively while the Agent Monitor window is open.
/// FSEvents coalesces bursts; a slower periodic refresh handles missed events.
@MainActor
final class AgentWorktreeEventWatcher {
    private let queue = DispatchQueue(label: "com.codexbar.agent-worktree-events", qos: .utility)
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

        let callback: FSEventStreamCallback = { _, info, eventCount, _, _, _ in
            guard eventCount > 0, let info else { return }
            let watcher = Unmanaged<AgentWorktreeEventWatcher>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor [weak watcher] in
                watcher?.onChange()
            }
        }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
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
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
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

    func stop() {
        guard let stream = self.stream else { return }
        self.stream = nil
        self.observedRoot = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
