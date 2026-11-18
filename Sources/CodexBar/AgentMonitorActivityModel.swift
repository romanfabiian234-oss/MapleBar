import CodexBarCore
import Foundation
import Observation

/// On-demand Codex operation history; reuses the existing bounded native scanner.
@MainActor
@Observable
final class AgentMonitorActivityModel {
    var selectedSession: AgentSession?
    var operations: [SessionToolOperation] = []
    var isLoading = false
    var isPartial = false
    var lastLoadedAt: Date?
    var message: String?

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    func select(_ session: AgentSession) {
        self.clear()
        self.selectedSession = session
        guard session.provider == .codex, let transcript = session.transcriptPath else {
            self.message = "История инструментов доступна для локальной сессии Codex с журналом."
            return
        }
        let source = SessionToolActivitySource(fileURL: URL(fileURLWithPath: transcript), sessionID: session.id)
        let generation = self.generation
        self.isLoading = true
        self.loadTask = Task { [weak self] in
            do {
                let snapshot = try await SessionToolActivityStore.shared.load(source: source)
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

    func reload() {
        guard let selectedSession = self.selectedSession else { return }
        self.select(selectedSession)
    }

    func clear() {
        self.generation += 1
        self.loadTask?.cancel()
        self.loadTask = nil
        self.selectedSession = nil
        self.operations = []
        self.message = nil
        self.isPartial = false
        self.isLoading = false
        self.lastLoadedAt = nil
    }
}
