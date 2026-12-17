import Foundation

/// A menu the real Dock showed for one of its items, read through accessibility: titles, whether each entry can be chosen,
/// and any submenu. A separator is an entry with no title that cannot be chosen. Anode redraws the menu where the person
/// clicked, and a pick is carried out on the real menu by its `path` (the index at each level).
public struct DockMenuNode: Equatable {
    public var title: String
    public var isEnabled: Bool
    public var children: [DockMenuNode]
    /// Ticked in the real menu ("Keep in Dock" is ticked on a pinned app that is running).
    public var isChecked: Bool

    public init(title: String, isEnabled: Bool = true, children: [DockMenuNode] = [], isChecked: Bool = false) {
        self.title = title
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.children = children
    }

    public var isSeparator: Bool { title.isEmpty && !isEnabled }

    /// The entry at `path`: the first number picks among this node's children, the next among that one's, and so on.
    /// An empty path is the node itself; a path that leaves the tree is nil.
    public func node(at path: [Int]) -> DockMenuNode? {
        guard let first = path.first else { return self }
        guard children.indices.contains(first) else { return nil }
        return children[first].node(at: Array(path.dropFirst()))
    }

    /// The path to the first enabled entry called `title`, searching down through the submenus; nil when there is none.
    public func path(titled title: String) -> [Int]? {
        for (index, child) in children.enumerated() {
            if child.title == title, child.isEnabled, child.children.isEmpty { return [index] }
            if let inner = child.path(titled: title) { return [index] + inner }
        }
        return nil
    }

    /// The entry that takes the tile off the Dock: "Remove from Dock", or, on a running pinned app, the ticked "Keep in Dock"
    /// (choosing it un-ticks it). An unticked "Keep in Dock" would pin the app instead, so it is never chosen.
    public func removalPath() -> [Int]? {
        if let p = path(titled: "Remove from Dock") { return p }
        for (index, child) in children.enumerated() {
            if child.title == "Keep in Dock", child.isEnabled, child.isChecked, child.children.isEmpty { return [index] }
            if let inner = child.removalPath() { return [index] + inner }
        }
        return nil
    }
}
