import AppKit
import PowerKit

/// What the surface needs from whatever draws the bar: the Windows-style bar or the Dock replica. The surface reads the real
/// Dock, builds the zones, and handles every action; a display only shows them, places its window, and reports what the person
/// did to an icon.
protocol TaskbarDisplay: AnyObject {
    // What the person does.
    var onActivate: (TaskbarItem) -> Void { get set }
    var onSecondary: (TaskbarItem, NSPoint) -> Void { get set }
    var onSearch: () -> Void { get set }
    var onEye: (CGRect) -> Void { get set }
    var onHover: (TaskbarItem?, CGRect) -> Void { get set }
    var onDrop: ([URL], TaskbarItem?) -> Bool { get set }
    var onReorder: (TaskbarItem, TaskbarItem?) -> Void { get set }
    var onHideDrop: (TaskbarItem) -> Void { get set }
    /// The divider (Dock replica only): its menu was asked for at a screen point, and it was dragged to a new tile size (final
    /// when the pointer was released).
    var onDividerMenu: (NSPoint) -> Void { get set }
    var onResize: (Int, Bool) -> Void { get set }
    /// An app tile was dragged off the shelf and dropped (its place on screen): the Dock removes it. App bundles were dropped on the
    /// shelf: they are pinned before the item (nil: at the end).
    var onDragOut: (TaskbarItem, NSPoint) -> Void { get set }
    var onPin: ([URL], TaskbarItem?) -> Void { get set }

    // What it draws.
    var iconProvider: (TaskbarItem) -> NSImage? { get set }
    var hiddenIconPaths: Set<String> { get set }
    var isUnlocked: Bool { get set }
    /// The folder whose stack is open: its tile shows a chevron meanwhile (Dock replica).
    var openStackURL: URL? { get set }
    var trashIsFull: Bool { get set }
    /// `zones` are the bar's grouping; `ordered` is the real Dock's own list (apps, separators, minimized windows, the Trash) with
    /// the person's hidden apps left out, which is what the Dock replica draws.
    func update(zones: TaskbarZones, alignment: TaskbarAlignment, ordered: [TaskbarItem])
    /// The person's own Dock settings, for the look that follows them (the bar ignores them).
    func configure(preferences: DockPreferences)
    /// Whether something holds an auto-hiding Dock up (a menu, a preview, the hidden list): set by the surface.
    var holdsShown: () -> Bool { get set }
    /// How thick the display's strip is along its screen edge when it is a Dock (nil for the bar).
    var shelfThickness: CGFloat? { get }
    /// The shelf itself and its tile size, when it is a Dock (the window may be bigger: tiles raised by magnification).
    var shelfFrame: NSRect? { get }
    var tileSize: CGFloat? { get }
    func iconFrameOnScreen(of item: TaskbarItem) -> NSRect?
    func iconImage(of item: TaskbarItem) -> NSImage?

    // Where it is.
    var isVisible: Bool { get }
    var frame: NSRect? { get }
    func refresh(height: CGFloat, hidden: Bool)
    func hide()
    func close()

    /// Pop `menu` up for a click at `screenPoint`, where the display wants it (the bar opens it from its top edge).
    func popUp(_ menu: NSMenu, at screenPoint: NSPoint)
}

extension TaskbarDisplay {
    func configure(preferences: DockPreferences) {}
    var shelfThickness: CGFloat? { nil }
    var shelfFrame: NSRect? { nil }
    var tileSize: CGFloat? { nil }
}
