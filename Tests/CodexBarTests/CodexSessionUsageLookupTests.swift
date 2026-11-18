import CodexBarCore
import Foundation
import Testing

struct CodexSessionUsageLookupTests {
    private func usage(id: String, tokens: Int) -> CodexLocalSessionUsage {
        CodexLocalSessionUsage(
            id: id,
            projectId: "project",
            displayTitle: "Test session",
            cwd: "/tmp/identical-project",
            startedAt: nil,
            latestActivity: nil,
            totals: CodexLocalUsageTotals(
                inputTokens: tokens, cachedInputTokens: 0, outputTokens: 0, totalTokens: tokens),
            costEstimate: CodexLocalCostEstimate(knownUSD: 1.25),
            topModel: "test-model")
    }

    private func snapshot(
        indexed: [CodexLocalSessionUsage],
        summary: [CodexLocalSessionUsage] = []) -> CodexLocalProjectUsageSnapshot
    {
        let projects: [CodexLocalProjectUsage] = summary.isEmpty ? [] : [
            CodexLocalProjectUsage(
                id: "project",
                displayName: "Test project",
                path: "/tmp/identical-project",
                totals: .empty,
                costEstimate: CodexLocalCostEstimate(),
                sessionCount: summary.count,
                latestActivity: nil,
                topModel: nil,
                topSessions: summary,
                modelBreakdowns: []),
        ]
        return CodexLocalProjectUsageSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1),
            historyDays: 30,
            scopeSignature: "test-scope",
            rootsFingerprint: [:],
            indexedFileCount: indexed.count,
            skippedFileCount: 0,
            total: .empty,
            projects: projects,
            sessions: indexed,
            daily: [])
    }

    @Test
    func `matches only exact session ID and never copies project totals`() {
        let first = self.usage(id: "thread-1", tokens: 120)
        let other = self.usage(id: "thread-2", tokens: 450)
        let snapshot = self.snapshot(indexed: [first, other])
        #expect(snapshot.session(matchingID: "thread-1")?.totals.totalTokens == 120)
        #expect(snapshot.session(matchingID: "thread-2")?.totals.totalTokens == 450)
        #expect(snapshot.session(matchingID: "thread-3") == nil)
        #expect(snapshot.session(matchingID: "") == nil)
    }

    @Test
    func `falls back to existing project session summaries when full index is absent`() {
        let summary = self.usage(id: "known-session", tokens: 88)
        let snapshot = self.snapshot(indexed: [], summary: [summary])
        #expect(snapshot.session(matchingID: "known-session")?.totals.totalTokens == 88)
        #expect(snapshot.session(matchingID: "unknown-session") == nil)
    }

    @Test
    func `full session index takes precedence over a project summary`() {
        let indexed = self.usage(id: "same", tokens: 200)
        let summary = self.usage(id: "same", tokens: 100)
        #expect(self.snapshot(indexed: [indexed], summary: [summary])
            .session(matchingID: "same")?.totals.totalTokens == 200)
    }
}
