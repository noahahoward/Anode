import Foundation

/// Entries of the real Dock's menu that Anode can carry out itself. Choosing one through the real menu means opening that
/// menu on screen again; these do not need it. Anything else (an app's own "New Window", "Open at Login", "Assign To",
/// "Show All Windows") exists only in the real menu and still goes through it.
public enum DockDirectAction: Equatable {
    case quit
    case forceQuit
    case hide
    case hideOthers
    case showInFinder
    /// "Open" on an app that is not running (a running app has no such entry).
    case open
    /// "Keep in Dock" when it is not ticked: put the app on the Dock's pinned list.
    case pin
    /// "Remove from Dock", or "Keep in Dock" when it is ticked: take the app off the pinned list.
    case unpin
    /// A window listed at the top of the menu: bring that window forward. Only when the app really has a window by that
    /// name; an app's own entry in that place is not one.
    case raiseWindow(title: String)

    /// The direct action for the entry at `path` of `menu`, or nil when the entry has to go through the real menu.
    /// Matches by the entry's title and where it sits: Quit, Force Quit, Hide and Hide Others at the top, Show in Finder and
    /// the Keep/Remove entries inside Options, and a window title in the block above the first separator. A disabled entry or
    /// one with a submenu is never direct.
    public static func resolve(menu: DockMenuNode, path: [Int]) -> DockDirectAction? {
        guard let entry = menu.node(at: path), entry.isEnabled, entry.children.isEmpty else { return nil }
        switch (path.count, entry.title) {
        case (1, "Quit"): return .quit
        case (1, "Force Quit"): return .forceQuit
        case (1, "Hide"): return .hide
        case (1, "Hide Others"): return .hideOthers
        case (1, "Open"): return .open
        case (2, "Show in Finder"), (2, "Keep in Dock"), (2, "Remove from Dock"):
            guard menu.node(at: Array(path.dropLast()))?.title == "Options" else { return nil }
            switch entry.title {
            case "Show in Finder": return .showInFinder
            case "Keep in Dock": return entry.isChecked ? .unpin : .pin
            default: return .unpin
            }
        case (1, _):
            // The windows come first, above the first separator. An app with no windows has its own entries there instead, so
            // the caller still checks that the app has a window of this name.
            let above = menu.children.prefix { !$0.isSeparator }.count
            return path[0] < above ? .raiseWindow(title: entry.title) : nil
        default: return nil
        }
    }
}
