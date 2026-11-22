import AppKit
import CodexBarCore

extension StatusItemController {
    func collectMonitoringItems(
        section: MenuDescriptor.Section,
        in menu: NSMenu,
        from start: Int,
        into items: inout [NSMenuItem])
    {
        let isSystem = section.entries.contains { entry in
            if case .systemMonitor = entry { return true }
            return false
        }
        guard isSystem || section.isAgentSessionSection else { return }
        items.append(contentsOf: menu.items.dropFirst(start))
    }

    /// Provider cards may expand into separate usage, credit and cost rows.
    /// Keep monitoring next to the usage row even when those extra rows are present.
    static func positionMonitoringItems(
        _ items: [NSMenuItem],
        in menu: NSMenu,
        enabled: Bool = MapleBarIdentity.isMapleBar)
    {
        let quotaIDs: Set = ["menuCardUsage", "menuCardHeader", "menuCard"]
        guard enabled, !items.isEmpty,
              let anchor = menu.items.last(where: { item in
                  quotaIDs.contains(item.representedObject as? String ?? "")
              }) else { return }
        for item in items {
            menu.removeItem(item)
        }
        let insertion = menu.index(of: anchor) + 1
        if menu.item(at: insertion)?.isSeparatorItem == true {
            menu.removeItem(at: insertion)
        }
        menu.insertItem(.separator(), at: insertion)
        for (offset, item) in items.enumerated() {
            menu.insertItem(item, at: insertion + 1 + offset)
        }
        if items.last?.isSeparatorItem != true {
            menu.insertItem(.separator(), at: insertion + 1 + items.count)
        }
    }
}
