import AppKit
import Testing
@testable import CodexBar

@MainActor
struct MacMenuLayoutTests {
    @Test(arguments: ["menuCardUsage", "menuCardHeader", "menuCard"])
    func `system and sessions precede cost rows while session actions stay intact`(quotaID: String) {
        let menu = NSMenu()
        let quota = NSMenuItem(title: "Limits", action: nil, keyEquivalent: "")
        quota.representedObject = quotaID
        let cost = NSMenuItem(title: "Costs", action: nil, keyEquivalent: "")
        let system = NSMenuItem(title: "Mac", action: nil, keyEquivalent: "")
        let sessions = NSMenuItem(title: "Sessions", action: nil, keyEquivalent: "")
        let row = NSMenuItem(title: "Session", action: NSSelectorFromString("focusAgentSession:"), keyEquivalent: "")
        row.identifier = NSUserInterfaceItemIdentifier("session-identity")
        row.representedObject = "session-action"
        let details = NSMenu(title: "Details")
        row.submenu = details
        let separator = NSMenuItem.separator()
        let settings = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        for item in [quota, .separator(), cost, .separator(), system, sessions, row, separator, settings] {
            menu.addItem(item)
        }
        StatusItemController.positionMonitoringItems([system, sessions, row, separator], in: menu, enabled: true)
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
            "Limits", "Mac", "Sessions", "Session", "Costs", "Settings",
        ])
        #expect(row.identifier?.rawValue == "session-identity")
        #expect(row.representedObject as? String == "session-action")
        #expect(row.action == NSSelectorFromString("focusAgentSession:"))
        #expect(row.submenu === details)
    }

    @Test
    func `menus without a quota anchor retain their existing order`() {
        let menu = NSMenu()
        let first = NSMenuItem(title: "Overview", action: nil, keyEquivalent: "")
        let system = NSMenuItem(title: "Mac", action: nil, keyEquivalent: "")
        menu.addItem(first)
        menu.addItem(system)
        StatusItemController.positionMonitoringItems([system], in: menu, enabled: true)
        #expect(menu.items.map(\.title) == ["Overview", "Mac"])
    }
}
