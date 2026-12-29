import AppKit
import PowerKit

/// Draws the Dock replica's tiles over its shelf and reports the pointer: the same things the bar's view reports, so the surface
/// drives either look the same way. It holds no Dock state; the panel hands it the layout and the items.
final class DockReplicaView: NSView, NSDraggingSource {
    /// The slots, in this view's coordinates (origin bottom-left, the shelf's own corner).
    var slots: [DockReplicaSlot] = [] { didSet { if slots != oldValue { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }
    /// The strip between the shelf and the screen's edge, in this view's coordinates: the pointer there points at the tile above.
    var edgeStrip: CGRect = .zero
    var orientation: DockOrientation = .bottom { didSet { if orientation != oldValue { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }
    var tile: CGFloat = 64 { didSet { if tile != oldValue { needsDisplay = true } } }
    var isUnlocked = false { didSet { if isUnlocked != oldValue { needsDisplay = true } } }
    var trashIsFull = false { didSet { if trashIsFull != oldValue { needsDisplay = true } } }
    var hiddenIconPaths: Set<String> = [] { didSet { if hiddenIconPaths != oldValue { needsDisplay = true } } }
    var openStackURL: URL? { didSet { if openStackURL != oldValue { needsDisplay = true } } }
    var iconProvider: (TaskbarItem) -> NSImage? = { _ in nil }
    var pictureProvider: (TaskbarItem) -> CGImage? = { _ in nil }

    var onActivate: (TaskbarItem) -> Void = { _ in }
    var onSecondary: (TaskbarItem, NSPoint) -> Void = { _, _ in }
    var onEye: (CGRect) -> Void = { _ in }
    var onHover: (TaskbarItem?, CGRect) -> Void = { _, _ in }
    var onDrop: ([URL], TaskbarItem?) -> Bool = { _, _ in false }
    var onReorder: (TaskbarItem, TaskbarItem?) -> Void = { _, _ in }
    var onHideDrop: (TaskbarItem) -> Void = { _ in }
    /// The tile under the pointer and its rectangle in AppKit screen coordinates, for the name label (nil: none).
    var onLabel: (TaskbarItem?, CGRect) -> Void = { _, _ in }
    /// The pointer moved over the shelf, or left it: magnification follows it.
    var onPointerMoved: () -> Void = {}
    /// The divider's menu, and a drag of it: the pointer's place on screen, and whether it was released.
    var onDividerMenu: (NSPoint) -> Void = { _ in }
    /// A tile of an app was let go outside the shelf; and while it is carried outside (nil: back over the shelf), where.
    var onDragOut: (TaskbarItem, NSPoint) -> Void = { _, _ in }
    var onDragOutside: (TaskbarItem?, NSPoint) -> Void = { _, _ in }
    var onPin: ([URL], TaskbarItem?) -> Void = { _, _ in }
    var onDividerBegin: (NSPoint) -> Void = { _ in }
    var onDividerDrag: (NSPoint, Bool) -> Void = { _, _ in }
    /// A Shift-drag of the divider let go at this place on screen: the Dock moves to the nearest side.
    var onDividerReposition: (NSPoint) -> Void = { _ in }
    private var draggingDivider = false
    private var dividerRepositions = false
    var onPointerLeft: () -> Void = {}

    private var hovered: DockReplicaTarget?
    private var pressed: DockReplicaTarget?
    private var dropTarget: DockReplicaTarget?
    private var draggedItem: TaskbarItem?
    /// A drag from this shelf is under way (the shelf stays up while it is).
    var isDragging: Bool { draggedItem != nil || draggingDivider }
    private var insertion: (before: TaskbarItem?, x: CGFloat)?
    private var pressStart: NSPoint?
    private var tracking: NSTrackingArea?
    private static let itemType = NSPasteboard.PasteboardType("dev.anode.taskbar.item")

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, Self.itemType])
    }
    required init?(coder: NSCoder) { fatalError() }

    // ── Hit testing ─────────────────────────────────────────────────────────

    /// The slot under `point` that can be pointed at (a separator is only space).
    func slot(at rawPoint: NSPoint) -> DockReplicaSlot? {
        // Between the shelf and the screen's edge the pointer is still on the tile above it, as on the real Dock.
        let point = DockReplicaLayout.pointOnShelf(rawPoint, slots: slots, strip: edgeStrip, orientation: orientation)
        return slots.first { slot in
            if case .item(let item) = slot.target, item.kind == .separator { return false }
            // A magnified tile rises above the shelf: its whole picture is the target.
            return slot.rect.contains(point) || (slot.target != .eye && slot.iconRect.contains(point))
        }
    }

    /// The divider under `point`: the real Dock's separators are its size handle and carry its options menu.
    private func divider(at point: NSPoint) -> DockReplicaSlot? {
        slots.first { slot in
            if case .item(let item) = slot.target, item.kind == .separator { return slot.rect.contains(point) }
            return false
        }
    }

    private var resizeCursor: NSCursor { bounds.width > bounds.height ? .resizeUpDown : .resizeLeftRight }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor = resizeCursor
        for slot in slots {
            if case .item(let item) = slot.target, item.kind == .separator { addCursorRect(slot.rect, cursor: cursor) }
        }
    }

    func iconFrameOnScreen(of item: TaskbarItem) -> NSRect? {
        guard let slot = slots.first(where: { if case .item(let i) = $0.target { return i.url == item.url && i.title == item.title }; return false }),
              let window else { return nil }
        return window.convertToScreen(convert(slot.iconRect, to: nil))
    }

    func iconImage(of item: TaskbarItem) -> NSImage? { icon(for: item) }

    // ── Drawing ─────────────────────────────────────────────────────────────

    override func draw(_ dirtyRect: NSRect) {
        for slot in slots {
            switch slot.target {
            case .eye:
                drawSymbol(isUnlocked ? "eye" : "eye.slash", in: slot.rect, size: tile * 0.32, alpha: 0.45)
            case .item(let item):
                if slot.target == dropTarget {
                    NSColor.labelColor.withAlphaComponent(0.14).setFill()
                    let frame = slot.iconRect.insetBy(dx: -3, dy: -3)
                    NSBezierPath(roundedRect: frame, xRadius: frame.width * 0.225, yRadius: frame.width * 0.225).fill()
                }
                draw(item, in: slot)
            }
        }
        if let insertion {
            NSColor.controlAccentColor.setFill()
            // Across the shelf: a vertical line between tiles of a bottom Dock, a horizontal one between tiles of a side Dock.
            let line = orientation == .bottom
                ? CGRect(x: insertion.x - 1, y: 6, width: 2, height: bounds.height - 12)
                : CGRect(x: 6, y: insertion.x - 1, width: bounds.width - 12, height: 2)
            NSBezierPath(roundedRect: line, xRadius: 1, yRadius: 1).fill()
        }
    }

    private func draw(_ item: TaskbarItem, in slot: DockReplicaSlot) {
        let rect = slot.iconRect
        let fraction: CGFloat = 1
        let pressedNow = pressed == slot.target
        switch item.kind {
        case .separator:
            let h = tile * 0.9
            NSColor.labelColor.withAlphaComponent(0.25).setFill()
            if orientation == .bottom {
                NSRect(x: slot.rect.midX - 0.5, y: slot.rect.midY - h / 2, width: 1, height: h).fill()
            } else {
                NSRect(x: slot.rect.midX - h / 2, y: slot.rect.midY - 0.5, width: h, height: 1).fill()
            }
            return
        case .trash:
            if let image = trashImage() {
                drawIcon(image, in: rect, darkened: pressedNow)
            } else {
                drawSymbol(trashIsFull ? "trash.fill" : "trash", in: slot.rect, size: tile * 0.5)
            }
        case .handoff:
            drawSymbol("iphone", in: slot.rect, size: tile * 0.55)
        case .minimizedWindow:
            if let picture = pictureProvider(item), let icon = iconProvider(item) {
                drawMinimized(picture, icon: icon, in: rect)
            } else if let image = iconProvider(item) {
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.85 * fraction)
            } else {
                drawSymbol("macwindow", in: slot.rect, size: tile * 0.5)
            }
        case .folder where openStackURL != nil && item.url == openStackURL:
            // While its stack is open the folder's tile is a dark rounded square with a chevron.
            NSColor(white: 0.16, alpha: 0.95).setFill()
            NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225).fill()
            drawSymbol("chevron.down", in: slot.rect, size: tile * 0.4, alpha: 0.95)
        default:
            let skip = item.url.map { hiddenIconPaths.contains($0.path) } ?? false
            if skip {
                // The bounce overlay draws it.
            } else if let image = icon(for: item) {
                drawIcon(image, in: rect, darkened: pressedNow)
            } else {
                drawSymbol(item.kind == .folder ? "folder" : "questionmark.app", in: slot.rect, size: tile * 0.5)
            }
        }
        if item.kind == .app, item.isRunning || item.isBackground {
            let d = DockReplicaMetrics.dotDiameter(tile: tile)
            // An app running in the background after it was quit has the dimmer, second kind of dot.
            NSColor.labelColor.withAlphaComponent(item.isRunning ? 0.8 : 0.35).setFill()
            // On the side of the tile toward the screen's edge, its outer edge `dotInset` in from the shelf's.
            let dot: CGRect
            switch orientation {
            case .bottom: dot = CGRect(x: slot.rect.midX - d / 2, y: slot.rect.minY + DockReplicaMetrics.dotInset, width: d, height: d)
            case .left: dot = CGRect(x: slot.rect.minX + DockReplicaMetrics.dotInset, y: slot.rect.midY - d / 2, width: d, height: d)
            case .right: dot = CGRect(x: slot.rect.maxX - DockReplicaMetrics.dotInset - d, y: slot.rect.midY - d / 2, width: d, height: d)
            }
            NSBezierPath(ovalIn: dot).fill()
        }
        // While the icon bounces the bounce panel draws it, badge and all, so the pill goes up and down with the icon.
        let bouncing = item.url.map { hiddenIconPaths.contains($0.path) } ?? false
        if let badge = item.badge, !bouncing { DockBadgeArt.draw(badge, near: rect) }
    }

    /// A minimized window: its picture in a rounded rectangle of the window's shape, the app's icon over its bottom-right corner.
    private func drawMinimized(_ picture: CGImage, icon: NSImage, in rect: CGRect) {
        let layout = DockMinimizedThumbnail.layout(in: rect, pictureSize: CGSize(width: picture.width, height: picture.height))
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        NSBezierPath(roundedRect: layout.picture, xRadius: layout.corner, yRadius: layout.corner).addClip()
        context.interpolationQuality = .high
        context.draw(picture, in: layout.picture)
        context.restoreGState()
        icon.draw(in: layout.badge, from: .zero, operation: .sourceOver, fraction: 1)
    }

    /// An icon; pressed, it darkens by about 40 % black over the artwork (measured on the real Dock), not by fading.
    private func drawIcon(_ image: NSImage, in rect: CGRect, darkened: Bool) {
        guard darkened else { return image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1) }
        let dark = NSImage(size: rect.size, flipped: false) { r in
            image.draw(in: r)
            NSColor.black.withAlphaComponent(0.4).set()
            r.fill(using: .sourceAtop)
            return true
        }
        dark.draw(in: rect)
    }

    private func drawSymbol(_ name: String, in rect: CGRect, size: CGFloat, alpha: CGFloat = 0.85) {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let image = base.withSymbolConfiguration(.init(pointSize: size.rounded(), weight: .regular)) ?? base
        let tinted = NSImage(size: image.size, flipped: false) { r in
            image.draw(in: r)
            NSColor.labelColor.withAlphaComponent(alpha).set()
            r.fill(using: .sourceAtop)
            return true
        }
        let s = tinted.size
        tinted.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
    }

    private func icon(for item: TaskbarItem) -> NSImage? {
        guard let path = item.url?.path else { return nil }
        return TaskbarIconCache.shared.image(forFile: path)
    }

    /// The system's own Trash picture, empty or full.
    private func trashImage() -> NSImage? { NSImage(named: trashIsFull ? NSImage.trashFullName : NSImage.trashEmptyName) }

    // ── Pointer ─────────────────────────────────────────────────────────────

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    /// Cursor rects only work in an active app's key window; the shelf is neither, so the divider's resize cursor is set here.
    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }

    private func updateCursor(_ event: NSEvent) {
        if divider(at: convert(event.locationInWindow, from: nil)) != nil { resizeCursor.set() } else { NSCursor.arrow.set() }
    }

    override func mouseMoved(with event: NSEvent) {
        onPointerMoved()
        updateCursor(event)
        setHovered(slot(at: convert(event.locationInWindow, from: nil)))
    }
    override func mouseEntered(with event: NSEvent) { onPointerMoved() }
    override func mouseExited(with event: NSEvent) {
        onPointerLeft()
        setHovered(nil)
    }

    /// Look at where the pointer already is. The shelf slides up under a pointer that stopped on the screen's edge, and then
    /// nothing moves, so no mouse event ever names the tile it is on: the real Dock picks it up the moment it is in place.
    /// True when what is hovered was not what the pointer is on.
    @discardableResult
    func refreshHover() -> Bool {
        guard !isDragging, let window, window.isVisible, window.frame.contains(NSEvent.mouseLocation) else { return false }
        let found = slot(at: convert(window.mouseLocationOutsideOfEventStream, from: nil))
        let stale = found?.target != hovered
        setHovered(found)
        return stale
    }

    /// The shelf is gone below the edge: whatever it held as hovered is not any more (no exit event comes for a hidden window,
    /// and a stale tile would stop the same tile being hovered again).
    func resetHover() { hovered = nil }

    private func setHovered(_ slot: DockReplicaSlot?) {
        guard slot?.target != hovered else { return }
        hovered = slot?.target
        if case .item(let item)? = slot?.target {
            // The previews anchor on the tile's whole cell (the shelf's full thickness), not on the picture: a magnified icon
            // rises above the shelf, and a panel hung on it would move up and down as the pointer crossed the row.
            onHover(item, serverRect(slot!.rect))
            onLabel(item, screenRect(slot!.iconRect))
        } else {
            onHover(nil, .zero)
            onLabel(nil, .zero)
        }
    }

    private func screenRect(_ r: CGRect) -> CGRect {
        guard let window else { return r }
        return window.convertToScreen(convert(r, to: nil))
    }

    /// A rectangle in this view as a rectangle in the window server's coordinates (origin top-left of the primary screen).
    private func serverRect(_ r: CGRect) -> CGRect {
        let onScreen = screenRect(r)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: onScreen.minX, y: primaryHeight - onScreen.maxY, width: onScreen.width, height: onScreen.height)
    }

    override func mouseDown(with event: NSEvent) {
        if divider(at: convert(event.locationInWindow, from: nil)) != nil {
            if event.modifierFlags.contains(.control) { onDividerMenu(NSEvent.mouseLocation); return }
            draggingDivider = true
            dividerRepositions = event.modifierFlags.contains(.shift)
            resizeCursor.set()
            if !dividerRepositions { onDividerBegin(NSEvent.mouseLocation) }
            onLabel(nil, .zero)
            return
        }
        let slot = slot(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.control), case .item(let item)? = slot?.target {
            onSecondary(item, NSEvent.mouseLocation)
            return
        }
        pressed = slot?.target
        pressStart = event.locationInWindow
        onLabel(nil, .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if draggingDivider {
            resizeCursor.set()
            return dividerRepositions ? () : onDividerDrag(NSEvent.mouseLocation, false)
        }
        guard draggedItem == nil, case .item(let item)? = pressed, item.kind == .app, let start = pressStart,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4,
              let slot = slots.first(where: { $0.target == .item(item) }) else { return }
        draggedItem = item
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(item.title, forType: Self.itemType)
        let dragging = NSDraggingItem(pasteboardWriter: pasteboardItem)
        dragging.setDraggingFrame(slot.iconRect, contents: icon(for: item) ?? NSImage(size: slot.iconRect.size))
        pressed = nil
        beginDraggingSession(with: [dragging], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if draggingDivider {
            draggingDivider = false
            if dividerRepositions { dividerRepositions = false; return onDividerReposition(NSEvent.mouseLocation) }
            return onDividerDrag(NSEvent.mouseLocation, true)
        }
        let slot = slot(at: convert(event.locationInWindow, from: nil))
        defer { pressed = nil; needsDisplay = true }
        guard let target = pressed, slot?.target == target else { return }
        switch target {
        case .eye: onEye(serverRect(slot!.rect))
        case .item(let item): onActivate(item)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if divider(at: convert(event.locationInWindow, from: nil)) != nil {
            onLabel(nil, .zero)
            return onDividerMenu(NSEvent.mouseLocation)
        }
        guard case .item(let item)? = slot(at: convert(event.locationInWindow, from: nil))?.target else { return }
        onLabel(nil, .zero)
        onSecondary(item, NSEvent.mouseLocation)
    }

    // ── Drops ───────────────────────────────────────────────────────────────

    private func apps() -> [TaskbarItem] {
        slots.compactMap { if case .item(let i) = $0.target, i.kind == .app { return i }; return nil }
    }

    private func appDropOperation(_ sender: NSDraggingInfo, operation: NSDragOperation = .move) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        guard let hit = slot(at: point) else { insertion = nil; needsDisplay = true; return setDropTarget(nil) }
        switch hit.target {
        case .eye:
            insertion = nil
            return setDropTarget(.eye, .move)
        case .item(let item) where item.kind == .app:
            let list = apps()
            guard let index = list.firstIndex(of: item) else { break }
            // Tiles run left to right on a bottom Dock and top to bottom (larger y first) on a side Dock.
            let left = orientation == .bottom ? point.x < hit.rect.midX : point.y > hit.rect.midY
            let before = left ? item : (index + 1 < list.count ? list[index + 1] : nil)
            let edge: CGFloat = orientation == .bottom ? (left ? hit.rect.minX : hit.rect.maxX) : (left ? hit.rect.maxY : hit.rect.minY)
            insertion = (before, edge)
            needsDisplay = true
            return setDropTarget(nil, operation)
        default: break
        }
        insertion = nil
        needsDisplay = true
        return setDropTarget(nil)
    }

    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource as AnyObject? === self, draggedItem != nil { return appDropOperation(sender) }
        // Anything dropped on the Trash goes in it, an app bundle included (it is not pinned there).
        if case .item(let over)? = slot(at: convert(sender.draggingLocation, from: nil))?.target, over.kind == .trash {
            insertion = nil
            return setDropTarget(.item(over), .move)
        }
        // App bundles dragged in from outside are pinned: the tiles part to show where, as for a tile of the shelf's own.
        if droppedAppBundles(sender) != nil { return appDropOperation(sender, operation: .copy) }
        guard case .item(let item)? = slot(at: convert(sender.draggingLocation, from: nil))?.target else { return setDropTarget(nil) }
        switch item.kind {
        case .trash: return setDropTarget(.item(item), .move)
        case .app: return setDropTarget(.item(item), .copy)
        default: return setDropTarget(nil)
        }
    }

    /// The dropped files when every one is an app bundle (those are pinned, not opened with the app they land on).
    private func droppedAppBundles(_ sender: NSDraggingInfo) -> [URL]? {
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return !urls.isEmpty && urls.allSatisfy({ $0.pathExtension == "app" }) ? urls : nil
    }

    private func setDropTarget(_ target: DockReplicaTarget?, _ operation: NSDragOperation = []) -> NSDragOperation {
        if dropTarget != target { dropTarget = target; needsDisplay = true }
        return operation
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearDrag() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clearDrag() }

    private func clearDrag() {
        _ = setDropTarget(nil)
        if insertion != nil { insertion = nil; needsDisplay = true }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDrag() }
        if sender.draggingSource as AnyObject? === self, let item = draggedItem {
            if dropTarget == .eye { onHideDrop(item); return true }
            if let insertion { onReorder(item, insertion.before); return true }
            return false
        }
        if let apps = droppedAppBundles(sender), let insertion {
            onPin(apps, insertion.before)
            return true
        }
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        var target: TaskbarItem?
        if case .item(let item)? = slot(at: convert(sender.draggingLocation, from: nil))?.target { target = item }
        return onDrop(urls, target)
    }

    // ── NSDraggingSource ────────────────────────────────────────────────────

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }

    /// Carried off the shelf, the tile shows the Dock's "Remove" label; let go there it is taken off the Dock.
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard let item = draggedItem, let window else { return }
        let outside = !window.frame.insetBy(dx: -4, dy: -4).contains(screenPoint)
        onDragOutside(outside ? item : nil, screenPoint)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if let item = draggedItem, operation == [], let window, !window.frame.insetBy(dx: -4, dy: -4).contains(screenPoint) {
            onDragOutside(nil, screenPoint)
            onDragOut(item, screenPoint)
        }
        draggedItem = nil
        insertion = nil
        pressed = nil
        setHovered(nil)
        needsDisplay = true
    }
}
