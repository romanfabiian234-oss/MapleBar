import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
@Suite(.serialized)
struct DotQueueSwitcherTests {
    @Test(arguments: [false, true])
    func `dots click preserves provider and overview preferences`(fromOverview: Bool) throws {
        let fixture = try CodexWorkspacesNavigationFixture(userDefaults: InMemoryUserDefaults())
        defer { fixture.cleanup() }
        enableTestProviders([.codex, .claude], settings: fixture.settings)
        fixture.settings.mergeIcons = true
        fixture.settings.selectedMenuProvider = .claude
        fixture.settings.mergedMenuLastSelectedWasOverview = fromOverview
        let controller = fixture.makeController()
        defer { controller.releaseStatusItemsForTesting() }
        controller.lastMenuProvider = .claude

        #expect(controller.applyMenuSwitcherSelection(.dots) == nil)
        #expect(controller.dotQueueTabSelected)
        #expect(controller.lastMergedSwitcherSelection == .dots)
        #expect(controller.selectedMenuProvider == .claude)
        #expect(controller.lastMenuProvider == .claude)
        #expect(fixture.settings.mergedMenuLastSelectedWasOverview == fromOverview)
        #expect(controller.resolvedSwitcherSelection(
            enabledProviders: [.codex, .claude], includesOverview: true) == .dots)

        #expect(controller.applyMenuSwitcherSelection(.provider(.codex)) == .codex)
        #expect(!controller.dotQueueTabSelected)
        #expect(controller.selectedMenuProvider == .codex)
        #expect(controller.lastMenuProvider == .codex)
        #expect(!fixture.settings.mergedMenuLastSelectedWasOverview)

        #expect(controller.applyMenuSwitcherSelection(.overview) == .codex)
        #expect(!controller.dotQueueTabSelected)
        #expect(controller.lastMergedSwitcherSelection == .overview)
        #expect(controller.selectedMenuProvider == .codex)
        #expect(controller.lastMenuProvider == .codex)
        #expect(fixture.settings.mergedMenuLastSelectedWasOverview)
    }

    @Test(arguments: [false, true])
    func `keyboard navigation includes dots without changing its remembered provider`(includesOverview: Bool) throws {
        let fixture = try CodexWorkspacesNavigationFixture(userDefaults: InMemoryUserDefaults())
        defer { fixture.cleanup() }
        enableTestProviders([.codex, .claude], settings: fixture.settings)
        fixture.settings.mergeIcons = true
        fixture.settings.selectedMenuProvider = .claude
        fixture.settings.mergedMenuLastSelectedWasOverview = false
        for provider in [UsageProvider.codex, .claude] {
            fixture.settings.setMergedOverviewProviderSelection(
                provider: provider.instanceID,
                isSelected: includesOverview,
                activeProviders: [.codex, .claude])
        }
        let controller = fixture.makeController()
        defer { controller.releaseStatusItemsForTesting() }
        controller.lastMenuProvider = .claude
        #expect(controller.includesOverviewTab(enabledProviders: [.codex, .claude]) == includesOverview)

        controller.navigateProviderSwitcher(.next)
        #expect(controller.dotQueueTabSelected)
        #expect(controller.lastMergedSwitcherSelection == .dots)
        #expect(controller.selectedMenuProvider == .claude)
        #expect(controller.lastMenuProvider == .claude)
        #expect(!fixture.settings.mergedMenuLastSelectedWasOverview)

        controller.navigateProviderSwitcher(.previous)
        #expect(!controller.dotQueueTabSelected)
        #expect(controller.lastMergedSwitcherSelection == .provider(.claude))

        controller.navigateProviderSwitcher(.next)
        controller.navigateProviderSwitcher(.next)
        #expect(!controller.dotQueueTabSelected)
        #expect(controller.lastMergedSwitcherSelection == (includesOverview ? .overview : .provider(.codex)))
        #expect(fixture.settings.mergedMenuLastSelectedWasOverview == includesOverview)
        #expect(controller.selectedMenuProvider == (includesOverview ? .claude : .codex))
    }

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
