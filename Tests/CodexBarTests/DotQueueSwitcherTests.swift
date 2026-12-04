import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
struct DotQueueSwitcherTests {
    @Test func dotsIsNativeSwitcherSegmentWithoutProviderQuota() {
        var lookedUp: [ProviderInstanceID] = []
        let view = ProviderSwitcherView(
            providers: [.codex, .claude],
            selected: .dots,
            includesOverview: true,
            includesDots: true,
            width: 310,
            showsIcons: false,
            iconProvider: { _ in NSImage() },
            weeklyRemainingProvider: { provider in
                lookedUp.append(provider)
                return 50
            },
            onSelect: { _ in })

        #expect(view._test_segmentTitles().last == "Dots")
        #expect(view._test_segmentTitles().count == 4)
        #expect(ProviderSwitcherSelection.dots.provider == nil)
        #expect(ProviderSwitcherSelection.dots.instanceID == nil)
        #expect(Set(lookedUp) == Set([UsageProvider.codex.instanceID, UsageProvider.claude.instanceID]))
        view.updateSelection(.provider(.codex))
        view.updateSelection(.dots)
        #expect(view._test_segmentTitles().last == "Dots")
    }

    @Test func restoredSourceStillValidatesRepositoryAndFile() {
        let bad = #"{"repository":"owner/repo?ref=other","branch":"main","path":"queue.json"}"#
        let ok = #"{"repository":"owner/repo","branch":"dot/state","path":"queue/v53.json","hourlyMinute":42}"#
        #expect(DotQueueSource.saved(bad) == nil)
        #expect(DotQueueSource.saved(ok)?.hourlyMinute == 42)
    }
}
