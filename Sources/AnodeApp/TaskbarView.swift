import AppKit
import PowerKit

/// What the bar can be asked to do by a click.
enum TaskbarTarget: Equatable {
    case search
    case eye
    case item(TaskbarItem)
}

/// Draws the bar's zones and reports the pointer. It holds no Dock state of its own: the runtime hands it the zones and it
/// draws them. Nothing here animates; a hover is a highlight and nothing more.
final class TaskbarView: NSView, NSDraggingSource {
    // Every size follows the bar's height at fixed ratios (`TaskbarGeometry`).
    private var itemWidth: CGFloat { TaskbarGeometry.itemWidth(barHeight: bounds.height) }
    private var iconSize: CGFloat { TaskbarGeometry.iconSize(barHeight: bounds.height) }

    var zones = TaskbarZones() { didSet { if zones != oldValue { needsDisplay = true } } }
    var alignment: TaskbarAlignment = .left { didSet { if alignment != oldValue { needsDisplay = true } } }
    /// The hidden list is unlocked: the eye is drawn open.
    var isUnlocked = false { didSet { if isUnlocked != oldValue { needsDisplay = true } } }
    /// The eye is not on the bar until Option is held over it (an eye always in view says something is hidden), and stays while the
    /// hidden apps are showing, since it is what hides them again.
    private var optionHeld = false { didSet { if optionHeld != oldValue { needsDisplay = true } } }
    private var optionTimer: Timer?
    private var showsEye: Bool { optionHeld || isUnlocked }
    var trashIsFull = false { didSet { if trashIsFull != oldValue { needsDisplay = true } } }
    /// The icon of an item the Dock gave no URL for (a minimized window); nil draws a plain window symbol.
    var iconProvider: (TaskbarItem) -> NSImage? = { _ in nil }

    var onActivate: (TaskbarItem) -> Void = { _ in }
    var onSecondary: (TaskbarItem, NSPoint) -> Void = { _, _ in }
    var onSearch: () -> Void = {}
    var onEye: (CGRect) -> Void = { _ in }
    /// The item the pointer is on (nil when off every item) and its frame in the window server's coordinates.
    var onHover: (TaskbarItem?, CGRect) -> Void = { _, _ in }
    /// Files dropped on the bar: onto an item (or nil for none), by their URLs. Returns whether they were taken.
    var onDrop: ([URL], TaskbarItem?) -> Bool = { _, _ in false }
    /// An app was dragged along the bar: the app, and the app it was dropped before (nil: at the end).
    var onReorder: (TaskbarItem, TaskbarItem?) -> Void = { _, _ in }
    /// An app was dragged onto the eye.
    var onHideDrop: (TaskbarItem) -> Void = { _ in }

    private var icons: [String: NSImage] = [:]
    private var hovered: TaskbarTarget?
    /// What a drag in progress would drop onto: drawn like a hover so the person sees where the files will go.
    private var dropTarget: TaskbarTarget?
    private var pressed: TaskbarTarget?
    private var tracking: NSTrackingArea?
    /// The app being dragged along the bar (nil for anything else), and where it would land: the app it goes before, and the
    /// x of the line drawn there.
    private var draggedItem: TaskbarItem?
    private var insertion: (before: TaskbarItem?, x: CGFloat)?
    private var pressStart: NSPoint?
    private static let itemType = NSPasteboard.PasteboardType("dev.anode.taskbar.item")

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// The bar's two bottom corners follow the display's own; the top edge is straight.
    var cornerRadius: CGFloat = TaskbarGeometry.fallbackScreenCornerRadius { didSet { if cornerRadius != oldValue { needsDisplay = true } } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, Self.itemType])
    }
    required init?(coder: NSCoder) { fatalError() }

    // ── Layout ──────────────────────────────────────────────────────────────

    private struct Slot { let target: TaskbarTarget; let rect: CGRect }

    private func slots() -> [Slot] {
        let f = TaskbarGeometry.zoneFrames(bar: bounds, apps: zones.apps.count, opposite: zones.opposite.count,
                                           hasTrash: zones.trash != nil, alignment: alignment,
                                           itemWidth: itemWidth, searchWidth: TaskbarGeometry.searchWidth(barHeight: bounds.height),
                                           hasEye: showsEye)
        var out = [Slot(target: .search, rect: f.search)]
        if showsEye { out.append(Slot(target: .eye, rect: f.eye)) }
        let appWidth = TaskbarGeometry.fittedItemWidth(count: zones.apps.count, room: f.apps.width,
                                                       itemWidth: itemWidth, minimum: TaskbarGeometry.minItemWidth(barHeight: bounds.height))
        for (i, item) in zones.apps.enumerated() {
            let rect = CGRect(x: f.apps.minX + CGFloat(i) * appWidth, y: bounds.minY, width: appWidth, height: bounds.height)
            if rect.maxX <= f.apps.maxX + 0.5 { out.append(Slot(target: .item(item), rect: rect)) }
        }
        for (i, item) in zones.opposite.enumerated() {
            out.append(Slot(target: .item(item), rect: CGRect(x: f.opposite.minX + CGFloat(i) * itemWidth, y: bounds.minY,
                                                              width: itemWidth, height: bounds.height)))
        }
        if let trash = zones.trash, let rect = f.trash { out.append(Slot(target: .item(trash), rect: rect)) }
        return out
    }

    private func slot(at point: NSPoint) -> Slot? { slots().first { $0.rect.contains(point) } }

    // ── Drawing ─────────────────────────────────────────────────────────────

    /// The bar's outline: straight across the top (and beyond it), down the sides, and round each bottom corner along the shape of
    /// a macOS window's corner. `closed` adds the top edge, for filling; without it the path is only the sides and the bottom, for
    /// the rim.
    private func outline(closed: Bool, left: CGFloat = 0, right: CGFloat? = nil, bottom: CGFloat? = nil,
                         radius: CGFloat? = nil) -> NSBezierPath {
        let w = right ?? bounds.width, h = bottom ?? bounds.height
        let pts = TaskbarCorner.points(scale: (radius ?? cornerRadius) / TaskbarCorner.referenceRadius)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: closed ? left : w, y: 0))
        if closed { path.line(to: NSPoint(x: w, y: 0)) }
        for p in pts.reversed() { path.line(to: NSPoint(x: w - p.x, y: h - p.y)) }
        for p in pts { path.line(to: NSPoint(x: left + p.x, y: h - p.y)) }
        if !closed { path.line(to: NSPoint(x: left, y: 0)) }
        if closed { path.close() }
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        // Everything, the hover highlights included, stays inside the bar's shape.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        outline(closed: true).addClip()
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        // A hairline rim along the sides and the rounded corners, like a window's: the clip leaves its inner half.
        let rim = outline(closed: false)
        rim.lineWidth = 2
        NSColor.white.withAlphaComponent(0.10).setStroke()
        rim.stroke()
        // Between the two ears (which carry the bar's colour up the screen's edges) the top has a hairline, faded in over the
        // last stretch at each end so it does not stop in a step where the window above curves away from it.
        let reach = TaskbarCorner.depth * cornerRadius / TaskbarCorner.referenceRadius
        let line = NSRect(x: reach, y: 0, width: max(0, bounds.width - 2 * reach), height: 1)
        if line.width > 0 {
            let strong = NSColor.white.withAlphaComponent(0.10), none = NSColor.white.withAlphaComponent(0)
            let fade = min(0.25, 20 / line.width)
            NSGradient(colorsAndLocations: (none, 0), (strong, fade), (strong, 1 - fade), (none, 1))?.draw(in: line, angle: 0)
        }
        // A hover highlight is centred on its icon like any other; at the screen's end the bar's own clip curves its corner.

        for slot in slots() {
            if slot.target == hovered || slot.target == pressed || slot.target == dropTarget {
                NSColor.labelColor.withAlphaComponent(pressed == slot.target ? 0.16 : 0.09).setFill()
                if case .item(let item) = slot.target, item.kind == .app || item.kind == .folder {
                    // An app's hover is the shape of its icon: a rounded square a little larger than the icon.
                    let frame = iconRect(in: slot.rect).insetBy(dx: -2, dy: -2)
                    NSBezierPath(roundedRect: frame, xRadius: frame.width * 0.225, yRadius: frame.width * 0.225).fill()
                } else {
                    // The tile is the slot pulled in by the same 4 pt on every side, so at the screen's ends its bottom corner sits
                    // the same distance inside the bar's edge all the way round, and follows the bar's curve offset by that
                    // distance (a corner 4 pt smaller): concentric with it.
                    let gap: CGFloat = 4
                    let tile = slot.rect.insetBy(dx: gap, dy: gap)
                    NSGraphicsContext.saveGraphicsState()
                    outline(closed: true, left: gap, right: bounds.width - gap, bottom: bounds.height - gap,
                            radius: max(4, cornerRadius - gap)).addClip()
                    NSBezierPath(roundedRect: tile, xRadius: 5, yRadius: 5).fill()
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            switch slot.target {
            case .search: drawSymbol("magnifyingglass", in: slot.rect, scale: TaskbarGeometry.searchTrashScale)
            // Small and dim on purpose: it is hidden for a reason.
            case .eye: drawSymbol(isUnlocked ? "eye" : "eye.slash", in: slot.rect, scale: TaskbarGeometry.eyeScale, alpha: 0.45)
            case .item(let item): draw(item, in: slot.rect)
            }
        }
        if let insertion {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: CGRect(x: insertion.x - 1, y: 5, width: 2, height: bounds.height - 10), xRadius: 1, yRadius: 1).fill()
        }
    }

    /// Where an item's icon is drawn inside its tile.
    private func iconRect(in rect: CGRect) -> CGRect {
        let size = iconSize
        return CGRect(x: rect.midX - size / 2, y: rect.minY + (rect.height - size) / 2, width: size, height: size)
    }

    /// Icons the bounce overlay is drawing for the moment, so the bar does not draw them too (keyed by the app's path).
    var hiddenIconPaths: Set<String> = [] { didSet { if hiddenIconPaths != oldValue { needsDisplay = true } } }

    /// The icon of an app on the bar, in screen coordinates (AppKit's, origin bottom-left), and the picture drawn there.
    func iconFrameOnScreen(of item: TaskbarItem) -> NSRect? {
        guard let slot = slots().first(where: { if case .item(let i) = $0.target { return i.url == item.url && i.title == item.title }; return false }),
              let window else { return nil }
        // `convert` handles the flipped view: the rectangle comes back in the window's own (y-up) coordinates.
        return window.convertToScreen(convert(iconRect(in: slot.rect), to: nil))
    }

    func iconImage(of item: TaskbarItem) -> NSImage? { icon(for: item) }

    private func draw(_ item: TaskbarItem, in rect: CGRect) {
        let size = iconSize
        let iconRect = iconRect(in: rect)
        let skipIcon = item.url.map { hiddenIconPaths.contains($0.path) } ?? false
        switch item.kind {
        case .trash:
            drawSymbol(trashIsFull ? "trash.fill" : "trash", in: rect, scale: TaskbarGeometry.searchTrashScale)
        case .handoff:
            // A phone with a sync mark inside it: the tile hands your work over to the phone, it does not ring it.
            drawSymbol("iphone", in: rect, scale: 1.15)
            drawSymbol("arrow.triangle.2.circlepath", in: rect, scale: 0.5)
        case .minimizedWindow:
            if let image = iconProvider(item) {
                image.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 0.85, respectFlipped: true, hints: nil)
            } else {
                drawSymbol("macwindow", in: rect)
            }
        default:
            if skipIcon {
                // The bounce overlay draws it.
            } else if let image = icon(for: item) {
                image.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                drawSymbol(item.kind == .folder ? "folder" : "questionmark.app", in: rect)
            }
        }
        if item.kind == .app, item.isRunning {
            NSColor.labelColor.withAlphaComponent(0.7).setFill()
            let dot = max(3, (bounds.height * 0.07).rounded())
            // Centred between where the icon's artwork ends (an app icon leaves about a tenth of its size empty at the bottom)
            // and the bar's bottom edge: under the icon, and clear of the screen's edge.
            let artBottom = iconRect.maxY - iconRect.height * 0.1
            let y = ((artBottom + rect.maxY) / 2 - dot / 2).rounded()
            NSBezierPath(ovalIn: CGRect(x: rect.midX - dot / 2, y: y, width: dot, height: dot)).fill()
        }
        if let badge = item.badge, !skipIcon { drawBadge(badge, near: iconRect, within: rect) }
    }

    /// The count pill sits on the icon's top-right corner but always inside the tile's own width and the bar's height, so
    /// nothing is clipped at an edge.
    private func drawBadge(_ text: String, near icon: CGRect, within tile: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(8, (bounds.height * 0.22).rounded()), weight: .bold), .foregroundColor: NSColor.white]
        let s = NSAttributedString(string: TaskbarBadge.text(text), attributes: attrs)
        let w = max(s.size().height + 2, s.size().width + 6)
        let h = s.size().height + 2
        var rect = CGRect(x: icon.maxX - w + 4, y: icon.minY - 3, width: w, height: h)
        rect.origin.x = min(rect.origin.x, tile.maxX - w - 1)
        rect.origin.y = min(max(rect.origin.y, 1), bounds.height - h - 1)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        s.draw(at: NSPoint(x: rect.midX - s.size().width / 2, y: rect.midY - s.size().height / 2))
    }

    private func drawSymbol(_ name: String, in rect: CGRect, scale: CGFloat = 1, alpha: CGFloat = 0.85) {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        let image = base.withSymbolConfiguration(.init(pointSize: (bounds.height * TaskbarGeometry.symbolRatio * scale).rounded(), weight: .regular)) ?? base
        let tinted = NSImage(size: image.size, flipped: false) { r in
            image.draw(in: r)
            NSColor.labelColor.withAlphaComponent(alpha).set()
            r.fill(using: .sourceAtop)
            return true
        }
        let size = tinted.size
        tinted.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func icon(for item: TaskbarItem) -> NSImage? {
        guard let path = item.url?.path else { return nil }
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    // ── Pointer ─────────────────────────────────────────────────────────────

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        watchOption()
        setHovered(slot(at: convert(event.locationInWindow, from: nil)))
    }
    override func mouseEntered(with event: NSEvent) { watchOption() }
    override func mouseExited(with event: NSEvent) {
        optionTimer?.invalidate()
        optionTimer = nil
        optionHeld = false
        setHovered(nil)
    }

    /// Option is read while the pointer is over the bar: a press with the pointer still raises no event of its own here.
    private func watchOption() {
        optionHeld = NSEvent.modifierFlags.contains(.option)
        guard optionTimer == nil else { return }
        optionTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.optionHeld = NSEvent.modifierFlags.contains(.option)
        }
    }

    private func setHovered(_ slot: Slot?) {
        guard slot?.target != hovered else { return }
        hovered = slot?.target
        needsDisplay = true
        if case .item(let item)? = slot?.target {
            toolTip = item.title
            onHover(item, serverRect(slot!.rect))
        } else {
            toolTip = nil
            onHover(nil, .zero)
        }
    }

    /// A rectangle in this view as a rectangle in the window server's coordinates (origin top-left of the primary screen).
    private func serverRect(_ r: CGRect) -> CGRect {
        guard let window else { return r }
        let onScreen = window.convertToScreen(convert(r, to: nil))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: onScreen.minX, y: primaryHeight - onScreen.maxY, width: onScreen.width, height: onScreen.height)
    }

    override func mouseDown(with event: NSEvent) {
        let slot = slot(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.control), case .item(let item)? = slot?.target {
            onSecondary(item, NSEvent.mouseLocation)
            return
        }
        pressed = slot?.target
        pressStart = event.locationInWindow
        needsDisplay = true
    }

    /// Pulling an app a few points sideways starts dragging it: to another place on the bar, or onto the eye.
    override func mouseDragged(with event: NSEvent) {
        guard draggedItem == nil, case .item(let item)? = pressed, item.kind == .app, let start = pressStart,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
        guard let rect = slots().first(where: { $0.target == .item(item) })?.rect else { return }
        draggedItem = item
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(item.title, forType: Self.itemType)
        let dragging = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let size = iconSize
        let icon = icon(for: item) ?? NSImage(size: NSSize(width: size, height: size))
        dragging.setDraggingFrame(CGRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size), contents: icon)
        pressed = nil
        beginDraggingSession(with: [dragging], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        let slot = slot(at: convert(event.locationInWindow, from: nil))
        defer { pressed = nil; needsDisplay = true }
        guard let target = pressed, slot?.target == target else { return }
        switch target {
        case .search: onSearch()
        case .eye: onEye(serverRect(slot!.rect))
        case .item(let item): onActivate(item)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard case .item(let item)? = slot(at: convert(event.locationInWindow, from: nil))?.target else { return }
        onSecondary(item, NSEvent.mouseLocation)
    }

    // ── Drops ───────────────────────────────────────────────────────────────

    /// What dragging an app along the bar would do under the pointer: onto the eye it hides the app, over the apps it puts it
    /// before the one under the left half of the pointer or after the one under the right half, and anywhere else (the
    /// Trash included: an app is never thrown away by a drag) it is refused.
    private func appDropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        guard let hit = slot(at: point) else { insertion = nil; needsDisplay = true; return setDropTarget(nil) }
        switch hit.target {
        case .eye:
            insertion = nil
            return setDropTarget(.eye, .move)
        case .item(let item) where item.kind == .app:
            let apps = zones.apps
            guard let index = apps.firstIndex(of: item) else { break }
            let left = point.x < hit.rect.midX
            let before = left ? item : (index + 1 < apps.count ? apps[index + 1] : nil)
            insertion = (before, left ? hit.rect.minX : hit.rect.maxX)
            needsDisplay = true
            return setDropTarget(nil, .move)
        default: break
        }
        insertion = nil
        needsDisplay = true
        return setDropTarget(nil)
    }

    /// Files are taken on the Trash (moved to it) and on an app (opened with it); anywhere else the drag is refused, so the
    /// pointer shows it.
    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource as AnyObject? === self, draggedItem != nil { return appDropOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        guard case .item(let item)? = slot(at: point)?.target else { return setDropTarget(nil) }
        switch item.kind {
        case .trash: return setDropTarget(.item(item), .move)
        case .app: return setDropTarget(.item(item), .copy)
        default: return setDropTarget(nil)
        }
    }

    private func setDropTarget(_ target: TaskbarTarget?, _ operation: NSDragOperation = []) -> NSDragOperation {
        if dropTarget != target { dropTarget = target; needsDisplay = true }
        return operation
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        _ = setDropTarget(nil)
        if insertion != nil { insertion = nil; needsDisplay = true }
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        _ = setDropTarget(nil)
        if insertion != nil { insertion = nil; needsDisplay = true }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            _ = setDropTarget(nil)
            insertion = nil
            needsDisplay = true
        }
        if sender.draggingSource as AnyObject? === self, let item = draggedItem {
            if dropTarget == .eye { onHideDrop(item); return true }
            if let insertion { onReorder(item, insertion.before); return true }
            return false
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

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        draggedItem = nil
        insertion = nil
        pressed = nil
        setHovered(nil)
        needsDisplay = true
    }
}
