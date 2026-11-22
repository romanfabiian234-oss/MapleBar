import Foundation

/// Shared by scanner copies; unchanged journals are not decoded again.
final class CodexSessionObservationCache: @unchecked Sendable {
    private struct Entry {
        var identity: UInt64
        var size: UInt64
        var modifiedAt: Date
        var metadata: CodexRolloutMetadata
        var notBefore: Date?
        var state: AgentSession.State?
        var activityAt: Date?
        var pending = Data()
        var anchor = Data()
    }

    struct Observation {
        let metadata: CodexRolloutMetadata
        let state: AgentSession.State?
        let activityAt: Date?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func read(
        url: URL,
        notBefore: Date? = nil,
        inspectActivity: Bool = true,
        metadataReader: (URL) -> CodexRolloutMetadata?) -> Observation?
    {
        self.lock.withLock {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? UInt64,
                  let identity = attributes[.systemFileNumber] as? UInt64,
                  let modifiedAt = attributes[.modificationDate] as? Date else { return nil }
            let old = self.entries[url.path]
            if let old, old.identity == identity, old.size == size, old.modifiedAt == modifiedAt,
               old.notBefore == notBefore
            {
                return Observation(metadata: old.metadata, state: old.state, activityAt: old.activityAt)
            }
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            var canAppend = old
                .map {
                    $0.identity == identity && $0.notBefore == notBefore && $0.size < size && size - $0
                        .size <= 1024 * 1024
                }
                ?? false
            if canAppend, let old {
                try? handle.seek(toOffset: old.size - UInt64(old.anchor.count))
                canAppend = (try? handle.read(upToCount: old.anchor.count)) == old.anchor
            }
            var entry: Entry
            let start: UInt64
            if canAppend, let old { entry = old; start = old.size } else {
                guard let metadata = metadataReader(url) else { return nil }
                entry = Entry(
                    identity: identity,
                    size: size,
                    modifiedAt: modifiedAt,
                    metadata: metadata,
                    notBefore: notBefore)
                if !inspectActivity {
                    entry.anchor = Self.anchor(handle: handle, endingAt: size)
                    self.insert(entry, path: url.path)
                    return Observation(metadata: entry.metadata, state: nil, activityAt: nil)
                }
                start = size > 512 * 1024 ? size - 512 * 1024 : 0
            }
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: 1024 * 1024) else { return nil }
            var bytes = entry.pending
            bytes.append(data)
            if !canAppend, start > 0, let newline = bytes.firstIndex(of: 10) { bytes.removeSubrange(...newline) }
            var lineStart = bytes.startIndex
            while let newline = bytes[lineStart...].firstIndex(of: 10) {
                Self.observe(bytes[lineStart..<newline], entry: &entry)
                lineStart = bytes.index(after: newline)
            }
            let remainder = bytes[lineStart...]
            entry.pending = remainder.count <= 256 * 1024 ? Data(remainder) : Data()
            entry.size = start + UInt64(data.count)
            entry.modifiedAt = modifiedAt
            entry.anchor = Self.anchor(handle: handle, endingAt: entry.size)
            self.insert(entry, path: url.path)
            return Observation(metadata: entry.metadata, state: entry.state, activityAt: entry.activityAt)
        }
    }

    private static func anchor(handle: FileHandle, endingAt size: UInt64) -> Data {
        let start = size > 128 ? size - 128 : 0
        try? handle.seek(toOffset: start)
        return (try? handle.read(upToCount: Int(size - start))) ?? Data()
    }

    private func insert(_ entry: Entry, path: String) {
        if self.entries.count >= 512, self.entries[path] == nil {
            self.entries.removeValue(forKey: self.entries.keys.min() ?? "")
        }
        self.entries[path] = entry
    }

    private static func observe(_ line: Data, entry: inout Entry) {
        guard line.count <= 256 * 1024,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        let date = (object["timestamp"] as? String).flatMap { CostUsageScanner.dateFromTimestamp($0) }
        if let notBefore = entry.notBefore, date.map({ $0 < notBefore }) ?? true { return }
        if object["type"] as? String != "session_meta", let date { entry.activityAt = date }
        if object["type"] as? String == "event_msg" {
            switch payload["type"] as? String {
            case "task_started", "turn_started": entry.state = .active
            case "task_complete", "task_completed", "turn_completed": entry.state = .completed
            case "turn_aborted", "task_failed": entry.state = .idle
            default: break
            }
        } else if object["type"] as? String == "response_item" {
            if payload["phase"] as? String == "final_answer" { entry.state = .completed }
            if payload["type"] as? String == "function_call" {
                entry.state = payload["name"] as? String == "request_user_input" ? .idle : .active
            }
            if payload["type"] as? String == "reasoning" { entry.state = .active }
        }
    }
}
