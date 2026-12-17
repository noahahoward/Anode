import Foundation

/// Entries of the real Dock's menu that Anode can carry out itself. Choosing one through the real menu means opening that
/// menu on screen again; these do not need it. Anything else (an app's own "New Window", a window title, "Open at Login",
/// "Assign To") exists only in the real menu and still goes through it.
public enum DockDirectAction: Equatable {
    case quit
    case forceQuit
    case hide
    case hideOthers
    case showInFinder

    /// The direct action for the entry at `path` of `menu`, or nil when the entry has to go through the real menu.
    /// Matches by the entry's title and where it sits: Quit, Force Quit, Hide and Hide Others at the top, Show in Finder
    /// inside Options. A disabled entry or one with a submenu is never direct.
    public static func resolve(menu: DockMenuNode, path: [Int]) -> DockDirectAction? {
        guard let entry = menu.node(at: path), entry.isEnabled, entry.children.isEmpty else { return nil }
        switch (path.count, entry.title) {
        case (1, "Quit"): return .quit
        case (1, "Force Quit"): return .forceQuit
        case (1, "Hide"): return .hide
        case (1, "Hide Others"): return .hideOthers
        case (2, "Show in Finder"):
            return menu.node(at: Array(path.dropLast()))?.title == "Options" ? .showInFinder : nil
        default: return nil
        }
    }
}
