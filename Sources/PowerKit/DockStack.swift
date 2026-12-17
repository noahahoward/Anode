import CoreGraphics
import Foundation

/// How a folder tile on the Dock opens, and the geometry of a fan and a grid, as measured on the real Dock
/// (docs/dock-replica-metrics.md, "Folder stacks"). Pure, so it is tested without a screen.
public enum DockStackStyle: Equatable {
    case fan, grid, list
}

public struct DockStackSettings: Equatable {
    /// The Dock's own `showas`: 0 automatic, 1 fan, 2 grid, 3 list.
    public var showAs: Int
    /// `displayas`: 0 a stack (the folder's contents as its picture), 1 a folder.
    public var displayAsFolder: Bool
    /// `arrangement`: 1 name, 2 date added, 3 date modified, 4 date created, 5 kind.
    public var arrangement: Int

    public init(showAs: Int = 0, displayAsFolder: Bool = false, arrangement: Int = 1) {
        self.showAs = showAs
        self.displayAsFolder = displayAsFolder
        self.arrangement = arrangement
    }

    /// Automatic is a fan for a handful of items and a grid for more, as the Dock does (the cut is measured only as "a fan holds at
    /// most 12 slots", so the grid starts above that).
    public func style(itemCount: Int) -> DockStackStyle {
        switch showAs {
        case 1: return .fan
        case 2: return .grid
        case 3: return .list
        default: return itemCount <= DockStackFan.maxSlots - 1 ? .fan : .grid
        }
    }

    /// The settings of the folder at `url` among the Dock's `persistent-others` entries (defaults when it is not there).
    public static func read(others: [[String: Any]], folder url: URL) -> DockStackSettings {
        let wanted = TaskbarReorder.normalized(url.path)
        for entry in others {
            guard let tile = entry["tile-data"] as? [String: Any], let path = TaskbarReorder.path(of: entry),
                  TaskbarReorder.normalized(path) == wanted else { continue }
            return DockStackSettings(showAs: (tile["showas"] as? NSNumber)?.intValue ?? 0,
                                     displayAsFolder: ((tile["displayas"] as? NSNumber)?.intValue ?? 0) == 1,
                                     arrangement: (tile["arrangement"] as? NSNumber)?.intValue ?? 1)
        }
        return DockStackSettings()
    }
}

/// What a stack's contents are sorted by.
public struct DockStackEntry: Equatable {
    public var name: String
    public var added: Date, modified: Date, created: Date
    public var kind: String
    public init(name: String, added: Date = .distantPast, modified: Date = .distantPast, created: Date = .distantPast, kind: String = "") {
        self.name = name; self.added = added; self.modified = modified; self.created = created; self.kind = kind
    }
}

public enum DockStackSort {
    /// The entries in the order the Dock shows them: by name from A, newest first by date, by kind then name.
    public static func sorted(_ entries: [DockStackEntry], arrangement: Int) -> [DockStackEntry] {
        func byName(_ a: DockStackEntry, _ b: DockStackEntry) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        switch arrangement {
        case 2: return entries.sorted { $0.added == $1.added ? byName($0, $1) : $0.added > $1.added }
        case 3: return entries.sorted { $0.modified == $1.modified ? byName($0, $1) : $0.modified > $1.modified }
        case 4: return entries.sorted { $0.created == $1.created ? byName($0, $1) : $0.created > $1.created }
        case 5: return entries.sorted { $0.kind == $1.kind ? byName($0, $1) : $0.kind.localizedStandardCompare($1.kind) == .orderedAscending }
        default: return entries.sorted(by: byName)
        }
    }
}

public enum DockStackFan {
    /// A fan holds at most this many slots (items, then the "Open in Finder" or "N More in Finder" tile).
    public static let maxSlots = 12

    public enum Content: Equatable {
        case item(Int)
        /// The last slot: "Open in Finder" when everything fits, otherwise "N More in Finder".
        case more(remaining: Int)
    }

    public struct Slot: Equatable {
        public var content: Content
        /// The icon's rectangle in AppKit screen coordinates, before it is turned.
        public var rect: CGRect
        /// The turn, in radians, clockwise (the fan bends away from the screen's edge as it rises).
        public var angle: CGFloat
        public init(content: Content, rect: CGRect, angle: CGFloat) { self.content = content; self.rect = rect; self.angle = angle }
    }

    /// How many slots there are for `count` items, and what is in the last: 11 items or fewer show all of them and then
    /// "Open in Finder"; more show 11 and "N More in Finder". `room` (the height above the tile) can cut the fan shorter on a small
    /// screen.
    public static func contents(count: Int, room: Int = maxSlots) -> [Content] {
        let slots = max(1, min(maxSlots, room))
        let items = min(count, slots - 1)
        var out: [Content] = (0..<items).map { .item($0) }
        out.append(.more(remaining: max(0, count - items)))
        return out
    }

    /// The slots above a tile: `tileCenterX` is the tile's centre, `shelfTop` the shelf's top edge, both in AppKit screen coordinates.
    /// `bendsRight` is whether the fan curves toward larger x (a stack in the right half of the screen) or the other way.
    public static func slots(_ contents: [Content], tile: CGFloat, tileCenterX: CGFloat, shelfTop: CGFloat, bendsRight: Bool) -> [Slot] {
        let sign: CGFloat = bendsRight ? 1 : -1
        return contents.enumerated().map { i, content in
            let f = CGFloat(i)
            let size = tile * (0.807 + 0.0147 * f)
            let centerX = tileCenterX + sign * tile * (0.022 + 0.0085 * f * f + 0.0256 * f)
            let bottomOfFirst = shelfTop + 3
            let top = bottomOfFirst + tile * 0.807 + tile * 0.803 * f
            let rect = CGRect(x: centerX - size / 2, y: top - size, width: size, height: size)
            let slope = (2 * 0.0085 * f + 0.0256) / 0.8
            return Slot(content: content, rect: rect, angle: atan(slope) * sign)
        }
    }

    /// How many slots fit above the tile on this screen (at most the fan's 12): each takes 0.8 x tile and the fan stops below the menu bar.
    public static func room(tile: CGFloat, shelfTop: CGFloat, screenTop: CGFloat, menuBar: CGFloat) -> Int {
        let free = screenTop - menuBar - shelfTop - 3 - tile * 0.807
        return max(1, min(maxSlots, Int(free / (tile * 0.803)) + 1))
    }
}

public enum DockStackGrid {
    public static let cell: CGFloat = 128
    public static let inset: CGFloat = 17
    public static let chrome: CGFloat = 54
    public static let maxColumns = 8
    public static let maxRows = 6
    /// The distance the popover keeps from the screen's side edges (measured: 30).
    public static let sideMargin: CGFloat = 30

    public struct Metrics: Equatable {
        public var columns: Int, rows: Int, visibleRows: Int
        public var size: CGSize
        public init(columns: Int, rows: Int, visibleRows: Int, size: CGSize) {
            self.columns = columns; self.rows = rows; self.visibleRows = visibleRows; self.size = size
        }
    }

    /// Up to 8 columns and 6 visible rows of 128 pt cells with 17 pt at the sides and 54 pt of title and margin (1058 x 822 for 61
    /// items, measured); a smaller folder is smaller, and the rows shrink to what the screen's height holds. The panel's size for few
    /// items was not measured.
    public static func metrics(count: Int, availableHeight: CGFloat) -> Metrics {
        let columns = min(maxColumns, max(1, count))
        let rows = max(1, Int((Double(count) / Double(columns)).rounded(.up)))
        let fit = max(1, Int((availableHeight - chrome) / cell))
        let visible = min(rows, maxRows, fit)
        return Metrics(columns: columns, rows: rows, visibleRows: visible,
                       size: CGSize(width: CGFloat(columns) * cell + 2 * inset, height: CGFloat(visible) * cell + chrome))
    }

    /// The popover's x: centred on the tile, kept `sideMargin` inside the screen.
    public static func originX(tileCenterX: CGFloat, width: CGFloat, screen: CGRect) -> CGFloat {
        min(max(tileCenterX - width / 2, screen.minX + sideMargin), max(screen.minX + sideMargin, screen.maxX - sideMargin - width))
    }
}
