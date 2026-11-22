import CodexBarCore
import Foundation
import Observation

@MainActor
@Observable
final class AgentSessionHistoryModel {
    typealias Loader = @Sendable (AgentSessionHistoryCursor?, String) async -> AgentSessionHistoryPage
    private(set) var sessions: [AgentSession] = []
    private(set) var isLoading = false
    private(set) var hasMore = false
    private(set) var error: String?
    var search = ""
    @ObservationIgnored private var cursor: AgentSessionHistoryCursor?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let loader: Loader

    init(loader: @escaping Loader) { self.loader = loader }

    func load(reset: Bool = false) {
        guard reset || !self.isLoading else { return }
        if reset {
            self.task?.cancel()
            self.generation += 1
            self.sessions = []
            self.cursor = nil
            self.hasMore = false
        }
        self.isLoading = true
        self.error = nil
        let generation = self.generation
        let cursor = self.cursor
        let query = self.search
        let loader = self.loader
        self.task = Task { [weak self] in
            if reset { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let page = await loader(cursor, query)
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            var known = Set(self.sessions.map(\.id))
            self.sessions += page.sessions.filter { known.insert($0.id).inserted }
            self.cursor = page.nextCursor
            self.hasMore = page.nextCursor != nil
            self.error = page.error
            self.isLoading = false
            self.task = nil
        }
    }

    func clear() {
        self.stop()
        self.sessions = []
        self.cursor = nil
        self.hasMore = false
        self.error = nil
    }

    func stop() {
        self.task?.cancel()
        self.task = nil
        self.generation += 1
        self.isLoading = false
    }

    func displayedSessions(live: [AgentSession]) -> [AgentSession] {
        let current = live.filter { session in
            self.search.isEmpty || [session.sessionName, session.projectName, session.cwd, session.id]
                .compactMap(\.self).contains { $0.localizedStandardContains(self.search) }
        }
        let keys = Set(current.map(\.id))
        return AgentSessionPresentation.sorted(current + self.sessions.filter { !keys.contains($0.id) })
    }
}
