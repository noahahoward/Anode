import AppKit
import PowerKit

/// A folder on the Dock opened the way the real Dock opens it: a fan of its items rising from the tile, a grid in a popover, or a
/// list as a menu, by the folder's own Dock setting (`showas`). Reading the folder and opening what is picked are the only
/// things it does itself.
final class DockReplicaStack {
    struct Entry { let url: URL; let info: DockStackEntry }

    /// The folder showing now (the tile draws a chevron while it does), or nil.
    private(set) var openFolder: URL?
    var onChange: () -> Void = {}

    private var panel: NSPanel?
    private var justClosed: (folder: URL, at: Date)?
    private var monitors: [Any] = []
    private let tokenWindowLevel = NSWindow.Level(rawValue: 101)

    // ── What is in the folder ───────────────────────────────────────────────

    static func contents(of folder: URL, arrangement: Int) -> [Entry] {
        let keys: [URLResourceKey] = [.localizedNameKey, .addedToDirectoryDateKey, .contentModificationDateKey, .creationDateKey,
                                      .localizedTypeDescriptionKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        let entries = urls.map { url -> Entry in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return Entry(url: url, info: DockStackEntry(name: v?.localizedName ?? url.lastPathComponent,
                                                        added: v?.addedToDirectoryDate ?? .distantPast,
                                                        modified: v?.contentModificationDate ?? .distantPast,
                                                        created: v?.creationDate ?? .distantPast,
                                                        kind: v?.localizedTypeDescription ?? ""))
        }
        let order = DockStackSort.sorted(entries.map(\.info), arrangement: arrangement)
        var remaining = entries
        return order.compactMap { info in
            guard let i = remaining.firstIndex(where: { $0.info == info }) else { return nil }
            return remaining.remove(at: i)
        }
    }

    // ── Opening and closing ─────────────────────────────────────────────────

    func toggle(folder: URL, tile: NSRect, tileSize: CGFloat, shelf: NSRect, orientation: DockOrientation, screen: NSScreen, settings: DockStackSettings,
                menu: (NSMenu) -> Void) {
        if openFolder == folder { return close() }
        // The press that began this click already closed the stack (the shelf is another window): the release must not open it again.
        if let closed = justClosed, closed.folder == folder, Date().timeIntervalSince(closed.at) < 1 { justClosed = nil; return }
        justClosed = nil
        close()
        let entries = Self.contents(of: folder, arrangement: settings.arrangement)
        switch settings.style(itemCount: entries.count) {
        // A side Dock has no room to fan upward from its tiles: its stack opens as a grid beside the shelf.
        case .fan where orientation == .bottom: showFan(folder, entries, tile: tile, tileSize: tileSize, shelf: shelf, screen: screen)
        case .fan, .grid: showGrid(folder, entries, tile: tile, shelf: shelf, orientation: orientation, screen: screen)
        case .list:
            openFolder = folder
            onChange()
            menu(Self.listMenu(folder, entries, arrangement: settings.arrangement, open: { [weak self] in self?.pick($0) }))
            close()
            return
        }
        openFolder = folder
        onChange()
        watchForOutsideClicks()
    }

    func close() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        if openFolder != nil {
            openFolder = nil
            onChange()
        }
    }

    private func pick(_ url: URL) {
        NSWorkspace.shared.open(url)
        close()
    }

    private func watchForOutsideClicks() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.close() }) { monitors.append(g) }
        // A click on the Dock's own tiles belongs to the Dock (another folder, an app): the stack steps aside first.
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            if let self, let panel = self.panel, e.window !== panel {
                if let open = self.openFolder, e.window != nil { self.justClosed = (open, Date()) }
                self.close()
            }
            return e
        }) { monitors.append(l) }
    }

    private func makePanel(frame: NSRect) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = tokenWindowLevel
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.canHide = false
        p.isReleasedWhenClosed = false
        p.setFrame(frame, display: true)
        return p
    }

    // ── Fan ─────────────────────────────────────────────────────────────────

    private func showFan(_ folder: URL, _ entries: [Entry], tile: NSRect, tileSize: CGFloat, shelf: NSRect, screen: NSScreen) {
        let room = DockStackFan.room(tile: tileSize, shelfTop: shelf.maxY, screenTop: screen.frame.maxY,
                                     menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
        let contents = DockStackFan.contents(count: entries.count, room: room)
        let slots = DockStackFan.slots(contents, tile: tileSize, tileCenterX: tile.midX, shelfTop: shelf.maxY,
                                       bendsRight: tile.midX >= screen.frame.midX)
        var bounds = slots.first?.rect ?? .zero
        for s in slots { bounds = bounds.union(s.rect.insetBy(dx: -s.rect.width * 0.3, dy: -s.rect.width * 0.3)) }
        // Room for the labels, which sit beside the icons on the side the fan bends away from.
        let bendsRight = tile.midX >= screen.frame.midX
        bounds = NSRect(x: bendsRight ? bounds.minX - 260 : bounds.minX, y: shelf.maxY, width: bounds.width + 260,
                        height: bounds.maxY - shelf.maxY + 20).intersection(screen.frame)
        let view = DockStackFanView(frame: NSRect(origin: .zero, size: bounds.size))
        view.origin = bounds.origin
        view.slots = slots
        view.entries = entries
        view.bendsRight = bendsRight
        view.start = tile
        view.moreText = { remaining in remaining > 0 ? "\(remaining) More in Finder" : "Open in Finder" }
        view.onPick = { [weak self] content in
            switch content {
            case .item(let i): self?.pick(entries[i].url)
            case .more: self?.pick(folder)
            }
        }
        let p = makePanel(frame: bounds)
        p.contentView = view
        p.orderFrontRegardless()
        panel = p
        view.open()
    }

    // ── Grid ────────────────────────────────────────────────────────────────

    private func showGrid(_ folder: URL, _ entries: [Entry], tile: NSRect, shelf: NSRect, orientation: DockOrientation,
                          screen: NSScreen) {
        let menuBarTop = screen.frame.maxY - (screen.frame.maxY - screen.visibleFrame.maxY)
        let frame: NSRect
        let m: DockStackGrid.Metrics
        if orientation == .bottom {
            m = DockStackGrid.metrics(count: entries.count, availableHeight: menuBarTop - shelf.maxY)
            let x = DockStackGrid.originX(tileCenterX: tile.midX, width: m.size.width, screen: screen.frame)
            // Its bottom edge sits 4 pt inside the shelf's top, as measured.
            frame = NSRect(x: x, y: shelf.maxY - 4, width: m.size.width, height: m.size.height)
        } else {
            // Beside a side Dock, level with the tile, kept inside the screen below the menu bar (not measured on the real Dock).
            m = DockStackGrid.metrics(count: entries.count, availableHeight: menuBarTop - screen.frame.minY)
            let x = orientation == .left ? shelf.maxX - 4 : shelf.minX + 4 - m.size.width
            let y = min(max(tile.midY - m.size.height / 2, screen.frame.minY + 8), max(screen.frame.minY + 8, menuBarTop - m.size.height))
            frame = NSRect(x: x, y: y, width: m.size.width, height: m.size.height)
        }
        let view = DockStackGridView(frame: NSRect(origin: .zero, size: frame.size))
        view.title = folder.lastPathComponent
        view.metrics = m
        view.entries = entries
        view.onPick = { [weak self] url in self?.pick(url) }
        let p = makePanel(frame: frame)
        p.contentView = view
        p.orderFrontRegardless()
        panel = p
    }

    // ── List ────────────────────────────────────────────────────────────────

    /// The system's own menu, as the real Dock shows a list stack: the items with their icons, subfolders opening to their
    /// contents, and Open in Finder below a line.
    static func listMenu(_ folder: URL, _ entries: [Entry], arrangement: Int, open: @escaping (URL) -> Void) -> NSMenu {
        let menu = NSMenu(title: folder.lastPathComponent)
        menu.autoenablesItems = false
        for e in entries {
            let item = NSMenuItem(title: e.info.name, action: nil, keyEquivalent: "")
            let icon = NSWorkspace.shared.icon(forFile: e.url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: e.url.path, isDirectory: &isDir), isDir.boolValue, e.url.pathExtension != "app" {
                let sub = NSMenu(title: e.info.name)
                sub.autoenablesItems = false
                let loader = DockStackSubmenu(url: e.url, arrangement: arrangement, open: open)
                sub.delegate = loader
                item.submenu = sub
                item.representedObject = loader   // keeps the loader alive as long as the item
            } else {
                let action = TaskbarMenuBuilder.MenuAction { open(e.url) }
                item.action = #selector(TaskbarMenuBuilder.MenuAction.run)
                item.target = action
                item.representedObject = action
            }
            menu.addItem(item)
        }
        if !entries.isEmpty { menu.addItem(.separator()) }
        let finder = TaskbarMenuBuilder.MenuAction { open(folder) }
        let item = NSMenuItem(title: "Open in Finder", action: #selector(TaskbarMenuBuilder.MenuAction.run), keyEquivalent: "")
        item.target = finder
        item.representedObject = finder
        menu.addItem(item)
        return menu
    }
}

/// Fills a folder's submenu when it is first shown.
private final class DockStackSubmenu: NSObject, NSMenuDelegate {
    let url: URL, arrangement: Int, open: (URL) -> Void
    private var filled = false

    init(url: URL, arrangement: Int, open: @escaping (URL) -> Void) {
        self.url = url; self.arrangement = arrangement; self.open = open
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !filled else { return }
        filled = true
        let inner = DockReplicaStack.listMenu(url, DockReplicaStack.contents(of: url, arrangement: arrangement), arrangement: arrangement, open: open)
        for item in inner.items { inner.removeItem(item); menu.addItem(item) }
    }
}

// ── Views ────────────────────────────────────────────────────────────────────

/// The fan: each icon turned to follow the curve, its name in a dark capsule beside it, turned with it.
private final class DockStackFanView: NSView {
    var origin: CGPoint = .zero
    var slots: [DockStackFan.Slot] = []
    var entries: [DockReplicaStack.Entry] = []
    var bendsRight = true
    /// The folder's tile: the icons leave it and fan out to their places (about 0.2 s, easing out), as the real fan opens.
    var start: CGRect = .zero
    private var progress: CGFloat = 0
    private var timer: Timer?
    var moreText: (Int) -> String = { _ in "" }
    var onPick: (DockStackFan.Content) -> Void = { _ in }
    private var icons: [Int: NSImage] = [:]

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func open() {
        progress = 0
        let began = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { return t.invalidate() }
            let x = min(1, Date().timeIntervalSince(began) / 0.2)
            self.progress = CGFloat(1 - (1 - x) * (1 - x))
            self.needsDisplay = true
            if x >= 1 { t.invalidate(); self.timer = nil }
        }
    }

    deinit { timer?.invalidate() }

    /// Where `slot`'s icon is now: from the tile toward its place by `progress`.
    private func current(_ slot: DockStackFan.Slot) -> CGRect {
        let a = start, b = slot.rect
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * progress }
        return CGRect(x: mix(a.midX, b.midX) - mix(a.width, b.width) / 2, y: mix(a.midY, b.midY) - mix(a.height, b.height) / 2,
                      width: mix(a.width, b.width), height: mix(a.height, b.height))
    }

    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -origin.x, dy: -origin.y) }
    private func name(for content: DockStackFan.Content) -> String {
        switch content {
        case .item(let i): return entries[i].info.name
        case .more(let remaining): return moreText(remaining)
        }
    }

    private func labelRect(for slot: DockStackFan.Slot, text: NSAttributedString, icon: CGRect) -> CGRect {
        let w = text.size().width + 24, h = DockReplicaItems.labelHeight
        let x = bendsRight ? icon.minX - 8 - w : icon.maxX + 8
        return CGRect(x: x, y: icon.midY - h / 2, width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current else { return }
        // Furthest first, so the nearer icons are drawn over their neighbours.
        for (i, slot) in slots.enumerated().reversed() {
            let icon = local(current(slot))
            let angle = slot.angle * progress
            ctx.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: icon.midX, yBy: icon.midY)
            t.rotate(byRadians: -angle)
            t.translateX(by: -icon.midX, yBy: -icon.midY)
            t.concat()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            switch slot.content {
            case .item(let n):
                let image = icons[n] ?? NSWorkspace.shared.icon(forFile: entries[n].url.path)
                icons[n] = image
                image.draw(in: icon)
            case .more:
                NSColor(white: 0.13, alpha: 0.95).setFill()
                NSBezierPath(ovalIn: icon).fill()
                if let g = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil) {
                    let tinted = g.withSymbolConfiguration(.init(pointSize: icon.width * 0.4, weight: .semibold)) ?? g
                    NSColor.white.set()
                    tinted.draw(in: CGRect(x: icon.midX - tinted.size.width / 2, y: icon.midY - tinted.size.height / 2,
                                           width: tinted.size.width, height: tinted.size.height))
                }
            }
            ctx.restoreGraphicsState()
            // The label, turned about the icon's centre like the icon.
            ctx.saveGraphicsState()
            let lt = NSAffineTransform()
            lt.translateX(by: icon.midX, yBy: icon.midY)
            lt.rotate(byRadians: -angle)
            lt.translateX(by: -icon.midX, yBy: -icon.midY)
            lt.concat()
            let text = NSAttributedString(string: name(for: slot.content),
                                          attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
            let rect = labelRect(for: slot, text: text, icon: icon)
            ctx.cgContext.setAlpha(progress)
            let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
            NSColor(white: 0.13, alpha: 0.94).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.2).setStroke()
            path.lineWidth = 1
            path.stroke()
            text.draw(at: NSPoint(x: rect.midX - text.size().width / 2, y: rect.midY - text.size().height / 2))
            ctx.restoreGraphicsState()
            _ = i
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // Nearest icon first: the fan's slots overlap a little.
        for slot in slots where local(slot.rect).insetBy(dx: -4, dy: -4).contains(p) { return onPick(slot.content) }
    }
}

/// The grid: the folder's name over rows of icons with their names, scrolling when there are more than fit.
private final class DockStackGridView: NSView {
    var title = ""
    var metrics = DockStackGrid.Metrics(columns: 1, rows: 1, visibleRows: 1, size: .zero) { didSet { rebuild() } }
    var entries: [DockReplicaStack.Entry] = [] { didSet { rebuild() } }
    var onPick: (URL) -> Void = { _ in }
    private let scroll = NSScrollView()
    private let document = GridDocumentView()

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.documentView = document
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rebuild() {
        let inset = DockStackGrid.inset
        scroll.frame = NSRect(x: inset, y: 24, width: bounds.width - 2 * inset,
                              height: CGFloat(metrics.visibleRows) * DockStackGrid.cell)
        document.frame = NSRect(x: 0, y: 0, width: scroll.frame.width, height: CGFloat(metrics.rows) * DockStackGrid.cell)
        document.columns = metrics.columns
        document.entries = entries
        document.onPick = onPick
        document.needsDisplay = true
        scroll.documentView?.scroll(NSPoint(x: 0, y: 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        NSColor(white: 0.125, alpha: 0.97).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        path.lineWidth = 1
        path.stroke()
        let t = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
        t.draw(at: NSPoint(x: bounds.midX - t.size().width / 2, y: bounds.height - 7 - t.size().height))
    }
}

private final class GridDocumentView: NSView {
    var columns = 1
    var entries: [DockReplicaStack.Entry] = []
    var onPick: (URL) -> Void = { _ in }
    private var icons: [URL: NSImage] = [:]
    private var hovered: Int?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func cellRect(_ i: Int) -> CGRect {
        let c = DockStackGrid.cell
        return CGRect(x: CGFloat(i % columns) * c, y: CGFloat(i / columns) * c, width: c, height: c)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, e) in entries.enumerated() {
            let cell = cellRect(i)
            guard cell.intersects(dirtyRect) else { continue }
            if hovered == i {
                NSColor.white.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: cell.insetBy(dx: 8, dy: 6), xRadius: 8, yRadius: 8).fill()
            }
            let image = icons[e.url] ?? NSWorkspace.shared.icon(forFile: e.url.path)
            icons[e.url] = image
            let icon = CGRect(x: cell.midX - 32, y: cell.minY + 14, width: 64, height: 64)
            image.draw(in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            let text = NSAttributedString(string: e.info.name, attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                                           .foregroundColor: NSColor.white, .paragraphStyle: style])
            text.draw(in: CGRect(x: cell.minX + 6, y: cell.minY + 86, width: cell.width - 12, height: 32))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private func index(at p: NSPoint) -> Int? { entries.indices.first { cellRect($0).contains(p) } }
    override func mouseMoved(with event: NSEvent) {
        let i = index(at: convert(event.locationInWindow, from: nil))
        if i != hovered { hovered = i; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hovered = nil; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onPick(entries[i].url) }
    }
}
