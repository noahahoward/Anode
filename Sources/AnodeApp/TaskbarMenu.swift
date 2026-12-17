import AppKit
import PowerKit

/// What the bar adds to the real Dock's menu, after a separator.
enum TaskbarMenuExtra: Equatable {
    case hideFromBar(bundleID: String)
    case showInBar(bundleID: String)

    var title: String {
        switch self {
        case .hideFromBar: return "Hide from the bar"
        case .showInBar: return "Show in the bar"
        }
    }
}

/// One menu at a time. A second right-click while a menu is open does nothing: the real Dock allows one real menu, and
/// opening another would leave the first one open behind it.
final class TaskbarMenuSession {
    private(set) var isOpen = false

    /// Take the session. False when a menu is already open.
    func begin() -> Bool {
        guard !isOpen else { return false }
        isOpen = true
        return true
    }

    func end() { isOpen = false }
}

enum TaskbarMenuBuilder {

    /// The extras for `item`: apps with a bundle id get "Hide from the bar", or "Show in the bar" when already hidden.
    /// Nothing else (a Trash, a minimized window, a folder) can be hidden.
    static func extras(for item: TaskbarItem, hiddenIDs: Set<String>) -> [TaskbarMenuExtra] {
        guard item.kind == .app, let id = item.bundleID else { return [] }
        return [hiddenIDs.contains(id) ? .showInBar(bundleID: id) : .hideFromBar(bundleID: id)]
    }

    /// The real menu's entries redrawn as an `NSMenu`. `pick` gets the path of the chosen entry (the index at each level of
    /// the tree), which `DockAX.choose` carries out on the real menu.
    static func menu(from node: DockMenuNode, extra: [TaskbarMenuExtra], pick: @escaping ([Int]) -> Void,
                     extraPick: @escaping (TaskbarMenuExtra) -> Void) -> NSMenu {
        let menu = NSMenu(title: node.title)
        menu.autoenablesItems = false
        fill(menu, with: node.children, path: [], pick: pick)
        if !extra.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for e in extra {
                let item = NSMenuItem(title: e.title, action: #selector(MenuAction.run), keyEquivalent: "")
                let action = MenuAction { extraPick(e) }
                item.target = action
                item.representedObject = action
                menu.addItem(item)
            }
        }
        return menu
    }

    private static func fill(_ menu: NSMenu, with entries: [DockMenuNode], path: [Int], pick: @escaping ([Int]) -> Void) {
        for (index, entry) in entries.enumerated() {
            if entry.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let here = path + [index]
            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            item.isEnabled = entry.isEnabled
            if entry.children.isEmpty {
                let action = MenuAction { pick(here) }
                item.action = #selector(MenuAction.run)
                item.target = action
                item.representedObject = action
            } else {
                let sub = NSMenu(title: entry.title)
                sub.autoenablesItems = false
                fill(sub, with: entry.children, path: here, pick: pick)
                item.submenu = sub
            }
            menu.addItem(item)
        }
    }

    /// A menu item's action. The item keeps it alive through `representedObject`.
    final class MenuAction: NSObject {
        private let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
        @objc func run() { body() }
    }
}
