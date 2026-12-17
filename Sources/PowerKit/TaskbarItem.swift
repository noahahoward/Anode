import Foundation

/// What a Dock item is, from the subrole the Dock's accessibility list gives it.
public enum TaskbarItemKind: Equatable {
    case app, separator, trash, minimizedWindow, folder, handoff, other

    public static func kind(forSubrole subrole: String?) -> TaskbarItemKind {
        switch subrole {
        case "AXApplicationDockItem": return .app
        case "AXSeparatorDockItem": return .separator
        case "AXTrashDockItem": return .trash
        case "AXMinimizedWindowDockItem": return .minimizedWindow
        case "AXFolderDockItem": return .folder
        // An app another device of the person's is using, offered to continue here.
        case "AXHandoffDockItem": return .handoff
        default: return .other
        }
    }
}

/// One item of the real Dock's list, as the taskbar draws it. `index` is its place in that list, which is how a click finds
/// the real item again.
public struct TaskbarItem: Equatable {
    public var index: Int
    public var kind: TaskbarItemKind
    public var title: String
    public var url: URL?
    public var bundleID: String?
    public var isRunning: Bool
    /// macOS 27: the app was quit but keeps running in the background. The Dock lists it as running, there is no app open, and
    /// hovering its tile says "Running in Background".
    public var isBackground: Bool
    public var badge: String?

    public init(index: Int, kind: TaskbarItemKind, title: String = "", url: URL? = nil, bundleID: String? = nil,
                isRunning: Bool = false, isBackground: Bool = false, badge: String? = nil) {
        self.index = index
        self.kind = kind
        self.title = title
        self.url = url
        self.bundleID = bundleID
        self.isRunning = isRunning
        self.isBackground = isBackground
        self.badge = badge
    }

    /// An item from whatever the Dock gave: every part may be missing, and nothing is ever a reason not to draw the rest.
    public static func parse(index: Int, subrole: String?, title: String?, url: URL?, bundleID: String?,
                             isRunning: Bool?, isBackground: Bool = false, badge: String?) -> TaskbarItem {
        let kind = TaskbarItemKind.kind(forSubrole: subrole)
        // A Handoff tile's status label is the other device's identifier, not a count: never a badge.
        let clean = kind == .handoff ? nil : badge.flatMap { $0.isEmpty ? nil : $0 }
        return TaskbarItem(index: index, kind: kind, title: title ?? "", url: url,
                           bundleID: bundleID, isRunning: isRunning ?? false, isBackground: isBackground, badge: clean)
    }
}

/// Which items go where on the bar.
public struct TaskbarZones: Equatable {
    /// The apps zone, in the Dock's order.
    public var apps: [TaskbarItem]
    /// The far side: minimized windows first, then folders and anything else.
    public var opposite: [TaskbarItem]
    public var trash: TaskbarItem?
    /// Apps left out of the bar because they are hidden and not in front: what the eye button's list shows.
    public var hiddenApps: [TaskbarItem]

    public init(apps: [TaskbarItem] = [], opposite: [TaskbarItem] = [], trash: TaskbarItem? = nil,
                hiddenApps: [TaskbarItem] = []) {
        self.apps = apps
        self.opposite = opposite
        self.trash = trash
        self.hiddenApps = hiddenApps
    }
}

public enum TaskbarZoneBuilder {

    /// A hidden app keeps its icon while it is the app in front, or while the hidden list is unlocked; otherwise the icon
    /// is not drawn and the app is listed under the eye. An item with no bundle id is never hidden (there is nothing to
    /// remember it by). Separators are not drawn.
    public static func zones(items: [TaskbarItem], hiddenIDs: Set<String>, frontmostID: String?, revealed: Bool) -> TaskbarZones {
        var zones = TaskbarZones()
        var minimized: [TaskbarItem] = [], rest: [TaskbarItem] = [], handoff: [TaskbarItem] = []
        for item in items {
            switch item.kind {
            case .app:
                if let id = item.bundleID, hiddenIDs.contains(id), !revealed, id != frontmostID {
                    zones.hiddenApps.append(item)
                } else {
                    zones.apps.append(item)
                }
            case .minimizedWindow: minimized.append(item)
            case .handoff: handoff.append(item)
            case .trash: if zones.trash == nil { zones.trash = item }
            case .folder: rest.append(item)
            // Something the Dock listed that is neither an app, a window nor a folder and has no name or file to draw it by
            // (seen once as a "?" for a moment): nothing to show.
            case .other: if !item.title.isEmpty || item.url != nil { rest.append(item) }
            case .separator: break
            }
        }
        zones.opposite = handoff + minimized + rest
        return zones
    }
}
