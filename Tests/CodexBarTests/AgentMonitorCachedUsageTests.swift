import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct AgentMonitorCachedUsageTests {
    private actor Cache {
        private var snapshot: CodexLocalProjectUsageSnapshot?
        private(set) var loads = 0

        init(snapshot: CodexLocalProjectUsageSnapshot?) {
            self.snapshot = snapshot
        }

        func setSnapshot(_ snapshot: CodexLocalProjectUsageSnapshot?) {
            self.snapshot = snapshot
        }

        func load() -> CodexLocalProjectUsageSnapshot? {
            self.loads += 1
            return self.snapshot
        }
    }

    private func agent(id: String = "thread-1") -> AgentSession {
        AgentSession(
            id: id,
            provider: .codex,
            source: .cli,
            state: .idle,
            pid: nil,
            cwd: nil,
            projectName: nil,
            startedAt: nil,
            lastActivityAt: nil,
            transcriptPath: nil,
            host: "localhost")
    }

    private func snapshot(tokens: Int) -> CodexLocalProjectUsageSnapshot {
        let usage = CodexLocalSessionUsage(
            id: "thread-1",
            projectId: "test-project",
            displayTitle: "Test",
            cwd: nil,
            startedAt: nil,
            latestActivity: nil,
            totals: CodexLocalUsageTotals(
                inputTokens: tokens,
                cachedInputTokens: 0,
                outputTokens: 0,
                totalTokens: tokens),
            costEstimate: CodexLocalCostEstimate(knownUSD: 1),
            topModel: "test-model")
        return CodexLocalProjectUsageSnapshot(
            updatedAt: Date(timeIntervalSince1970: Double(tokens)),
            historyDays: 30,
            scopeSignature: "test",
            rootsFingerprint: [:],
            indexedFileCount: 1,
            skippedFileCount: 0,
            total: .empty,
            projects: [],
            sessions: [usage],
            daily: [])
    }

    private func settle(_ model: AgentMonitorActivityModel) async {
        for _ in 0..<100 where model.isUsageLoading {
            await Task.yield()
        }
    }

    @Test
    func `cache refresh updates selected session without reloading tool operations`() async {
        let cache = Cache(snapshot: self.snapshot(tokens: 100))
        let model = AgentMonitorActivityModel(cachedUsageLoader: { await cache.load() })
        model.select(self.agent())
        await self.settle(model)
        #expect(model.sessionUsage?.totals.totalTokens == 100)
        #expect(await cache.loads == 1)

        await cache.setSnapshot(self.snapshot(tokens: 200))
        model.refreshCachedUsage()
        await self.settle(model)
        #expect(model.sessionUsage?.totals.totalTokens == 200)
        #expect(await cache.loads == 2)
        #expect(model.operations.isEmpty)
        #expect(model.lastLoadedAt == nil)
    }

    @Test
    func `privacy scope change hides stale totals before reading the new cache`() async throws {
        let cache = Cache(snapshot: self.snapshot(tokens: 400))
        let model = AgentMonitorActivityModel(cachedUsageLoader: { await cache.load() })
        model.select(self.agent())
        await self.settle(model)
        #expect(model.sessionUsage?.totals.totalTokens == 400)

        await cache.setSnapshot(nil)
        model.scheduleCachedUsageReload(clearStale: true)
        #expect(model.sessionUsage == nil)
        #expect(model.usageSnapshotAt == nil)
        try await Task.sleep(for: .milliseconds(350))
        await self.settle(model)
        #expect(model.sessionUsage == nil)
        #expect(await cache.loads == 2)
    }

    @Test
    func `duplicate commit notifications request one cache read and stop after clear`() async throws {
        let cache = Cache(snapshot: self.snapshot(tokens: 10))
        let model = AgentMonitorActivityModel(cachedUsageLoader: { await cache.load() })
        model.select(self.agent())
        await self.settle(model)
        #expect(await cache.loads == 1)

        await cache.setSnapshot(self.snapshot(tokens: 20))
        model.scheduleCachedUsageReload()
        model.scheduleCachedUsageReload()
        model.scheduleCachedUsageReload()
        try await Task.sleep(for: .milliseconds(350))
        await self.settle(model)
        #expect(model.sessionUsage?.totals.totalTokens == 20)
        #expect(await cache.loads == 2)

        model.clear()
        model.scheduleCachedUsageReload()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await cache.loads == 2)
    }
}
