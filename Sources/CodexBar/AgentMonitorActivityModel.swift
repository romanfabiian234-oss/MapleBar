import CodexBarCore
import Foundation
import Observation

/// On-demand Codex operation history; reuses the existing bounded native scanner.
@MainActor
@Observable
final class AgentMonitorActivityModel {
    typealias CachedUsageLoader = @MainActor () async -> CodexLocalProjectUsageSnapshot?

    var selectedSession: AgentSession?
    var operations: [SessionToolOperation] = []
    var sessionUsage: CodexLocalSessionUsage?
    var usageSnapshotAt: Date?
    var usageHistoryDays: Int?
    var usageIsPartial = false
    var isUsageLoading = false
    var isLoading = false
    var isPartial = false
    var lastLoadedAt: Date?
    var message: String?

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var usageTask: Task<Void, Never>?
    @ObservationIgnored private var usageReloadTask: Task<Void, Never>?
    @ObservationIgnored private let cachedUsageLoader: CachedUsageLoader
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var usageGeneration = 0

    init(cachedUsageLoader: @escaping CachedUsageLoader) {
        self.cachedUsageLoader = cachedUsageLoader
    }

    func select(_ session: AgentSession) {
        self.clear()
        self.selectedSession = session
        // Provider-specific by design: the operation index reads the local Codex transcript schema.
        guard session.provider == .codex else {
            self.message = "История инструментов доступна только для локальных сессий Codex."
            return
        }
        let generation = self.generation
        self.loadCachedUsage(sessionID: session.id, generation: generation)
        guard let transcript = session.transcriptPath else {
            self.message = "Для этой сессии нет доступного журнала действий."
            return
        }
        let source = SessionToolActivitySource(fileURL: URL(fileURLWithPath: transcript), sessionID: session.id)
        self.isLoading = true
        self.loadTask = Task { [weak self] in
            do {
                let snapshot = try await SessionToolActivityStore.shared.loadPreview(source: source)
                guard let self, !Task.isCancelled, self.generation == generation else { return }
                self.operations = Array(snapshot.operations.prefix(60))
                self.isPartial = snapshot.isPartial || snapshot.operations.count > 60
                self.lastLoadedAt = Date()
                self.message = self.operations.isEmpty ? "Завершённых действий пока нет." : nil
                self.isLoading = false
            } catch {
                guard let self, !Task.isCancelled, self.generation == generation else { return }
                self.message = "Не удалось прочитать журнал сессии. Повторите обновление."
                self.isLoading = false
            }
        }
    }

    private func loadCachedUsage(sessionID: String, generation: Int) {
        self.usageGeneration &+= 1
        let usageGeneration = self.usageGeneration
        self.usageTask?.cancel()
        self.isUsageLoading = true
        self.usageTask = Task { [weak self] in
            guard let self else { return }
            let snapshot = await self.cachedUsageLoader()
            guard !Task.isCancelled, self.generation == generation, self.usageGeneration == usageGeneration
            else { return }
            self.sessionUsage = snapshot?.session(matchingID: sessionID)
            self.usageSnapshotAt = snapshot?.updatedAt
            self.usageHistoryDays = snapshot?.historyDays
            self.usageIsPartial = snapshot?.sourceStatus.isPartial ?? false
            self.isUsageLoading = false
            self.usageTask = nil
        }
    }

    /// Re-reads only the existing Workspaces cache after an index publication.
    /// Rapid notifications are coalesced; changing account scope clears stale values immediately.
    func scheduleCachedUsageReload(clearStale: Bool = false) {
        // Provider-specific by design: only Codex sessions are represented in the Workspaces usage cache.
        guard let session = self.selectedSession, session.provider == .codex else { return }
        self.usageReloadTask?.cancel()
        if clearStale {
            self.usageGeneration &+= 1
            self.usageTask?.cancel()
            self.usageTask = nil
            self.sessionUsage = nil
            self.usageSnapshotAt = nil
            self.usageHistoryDays = nil
            self.usageIsPartial = false
            self.isUsageLoading = true
        }
        self.usageReloadTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.usageReloadTask = nil
            self.refreshCachedUsage()
        }
    }

    func refreshCachedUsage() {
        // Provider-specific by design: the cache lookup requires a local Codex session ID.
        guard let session = self.selectedSession, session.provider == .codex else { return }
        self.usageReloadTask?.cancel()
        self.usageReloadTask = nil
        self.loadCachedUsage(sessionID: session.id, generation: self.generation)
    }

    func reload() {
        guard let selectedSession = self.selectedSession else { return }
        self.select(selectedSession)
    }

    func clear() {
        self.generation += 1
        self.loadTask?.cancel()
        self.loadTask = nil
        self.usageTask?.cancel()
        self.usageTask = nil
        self.usageReloadTask?.cancel()
        self.usageReloadTask = nil
        self.usageGeneration &+= 1
        self.sessionUsage = nil
        self.usageSnapshotAt = nil
        self.usageHistoryDays = nil
        self.usageIsPartial = false
        self.isUsageLoading = false
        self.selectedSession = nil
        self.operations = []
        self.message = nil
        self.isPartial = false
        self.isLoading = false
        self.lastLoadedAt = nil
    }
}
