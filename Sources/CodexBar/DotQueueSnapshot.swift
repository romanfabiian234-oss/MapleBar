import Foundation

struct DotQueueSource: Codable, Equatable, Sendable {
    let repository: String
    let branch: String
    let path: String
    let hourlyMinute: Int?
    let scheduleLink: String?

    init?(repository: String, branch: String, path: String, hourlyMinute: Int?, scheduleLink: String?) {
        let repository = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let scheduleLink = scheduleLink?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard repository.split(separator: "/", omittingEmptySubsequences: false).count == 2,
              Self.validComponents(repository), Self.validComponents(branch), Self.validComponents(path),
              path.hasSuffix(".json"), hourlyMinute.map({ (0...59).contains($0) }) ?? true,
              scheduleLink.map({ Self.scheduleURL(for: $0) != nil }) ?? true
        else { return nil }
        self.repository = repository
        self.branch = branch
        self.path = path
        self.hourlyMinute = hourlyMinute
        self.scheduleLink = scheduleLink
    }

    static func saved(_ value: String) -> Self? {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: Data(value.utf8)) else { return nil }
        return Self(
            repository: decoded.repository,
            branch: decoded.branch,
            path: decoded.path,
            hourlyMinute: decoded.hourlyMinute,
            scheduleLink: decoded.scheduleLink)
    }

    private static func validComponents(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 180
            && value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
                !part.isEmpty && part != "." && part != ".."
                    && part.utf8.allSatisfy { n in
                        (48...57).contains(n) || (65...90).contains(n) || (97...122).contains(n)
                            || n == 45 || n == 46 || n == 95
                    }
            }
    }

    static func scheduleURL(for value: String) -> URL? {
        guard let c = URLComponents(string: value), c.scheme == "https", c.host == "chatgpt.com",
              c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil,
              c.percentEncodedPath.range(
                  of: #"^/scheduled/automation/[a-fA-F0-9-]{16,64}$"#,
                  options: .regularExpression) != nil
        else { return nil }
        return c.url
    }

    func scheduleURL() -> URL? { self.scheduleLink.flatMap(Self.scheduleURL(for:)) }

    func nextScheduledEstimate(after now: Date, calendar: Calendar = .current) -> Date? {
        guard let hourlyMinute else { return nil }
        return calendar.nextDate(
            after: now,
            matching: DateComponents(minute: hourlyMinute, second: 0),
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward)
    }

    var endpoint: String {
        // Path and query separately encoded; ref slashes are encoded for GitHub.
        let ref = self.branch.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return "repos/\(self.repository)/contents/\(self.path)?ref=\(ref)"
    }

    var queueURL: URL? {
        URL(string: "https://github.com/\(self.repository)/blob/\(self.branch)/\(self.path)")
    }

    func commitURL(_ digest: String?) -> URL? {
        guard let digest, digest.range(of: #"^[a-f0-9]{40,64}$"#, options: .regularExpression) != nil
        else { return nil }
        return URL(string: "https://github.com/\(self.repository)/commit/\(digest)")
    }
}

struct DotQueueSnapshot: Decodable, Sendable {
    enum SnapshotError: Error { case invalid }
    enum Status: Equatable { case reserved, ready, waiting, idle, paused, stale, reconcile }

    struct QueueTask: Decodable, Identifiable, Sendable {
        let id: String
        let state: String
        let route: String
        let execution: String?
        let deps: [String]
        let scope: String?
    }

    struct Lease: Decodable, Sendable {
        let id: String
        let until: Date
    }

    struct Outcome: Decodable, Sendable {
        let id: String
        let at: Date
        let result: String
    }

    let version: Int
    let paused: Bool
    let lease: Lease?
    let checkpoint: String?
    let updatedAt: Date
    let last: Outcome?
    let tasks: [QueueTask]

    enum CodingKeys: String, CodingKey {
        case version, paused, lease, checkpoint, last, tasks
        case updatedAt = "updated_at"
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 262_144 else { throw SnapshotError.invalid }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: value) else { throw SnapshotError.invalid }
            return date
        }
        let snapshot = try decoder.decode(Self.self, from: data)
        let ids = Set(snapshot.tasks.map(\.id))
        guard snapshot.version == 2, ids.count == snapshot.tasks.count, ids.count <= 400,
              snapshot.tasks.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 140 }),
              snapshot.lease.map({ ids.contains($0.id) }) ?? true
        else { throw SnapshotError.invalid }
        return snapshot
    }

    var unfinished: [QueueTask] {
        self.tasks.filter { $0.state != "done" }
    }

    func isReady(_ task: QueueTask) -> Bool {
        let done = Set(self.tasks.filter { $0.state == "done" }.map(\.id))
        return task.state == "queued" && task.deps.allSatisfy(done.contains)
    }

    func status(now: Date, fetchedAt: Date, lastRequestFailed: Bool) -> Status {
        if lastRequestFailed || now.timeIntervalSince(fetchedAt) > 90 { return .stale }
        if self.paused { return .paused }
        if let lease {
            return lease.until > now ? .reserved : .reconcile
        }
        if self.unfinished.isEmpty { return .idle }
        if self.unfinished.contains(where: { self.isReady($0) }) { return .ready }
        return .waiting
    }
}
