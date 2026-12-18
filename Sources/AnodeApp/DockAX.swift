import AppKit
import ApplicationServices
import PowerKit

/// The real Dock, read and driven through accessibility. The taskbar draws what this reads and passes every click and
/// menu on to it. A missing attribute is a nil or empty field, never a crash.
enum DockAX {
    private static let showMenu = "AXShowMenu" as CFString
    private static let cancel = "AXCancel" as CFString

    // ── Finding the list ────────────────────────────────────────────────────

    static var dockPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
    }

    static func list() -> AXUIElement? {
        guard AccessibilityAccess.isTrusted, let pid = dockPID else { return nil }
        let app = AXUIElementCreateApplication(pid)
        return children(of: app).first { string($0, kAXRoleAttribute) == kAXListRole }
    }

    static func isAvailable() -> Bool { list() != nil }

    static func rawItems() -> [AXUIElement] {
        guard let list = list() else { return [] }
        return children(of: list)
    }

    /// Every item the Dock lists, in its order.
    static func items() -> [TaskbarItem] {
        rawItems().enumerated().map { index, element in
            // One call for all five attributes: every read is a round trip to the Dock.
            let v = values(element, [kAXSubroleAttribute, kAXTitleAttribute, kAXURLAttribute, "AXIsApplicationRunning", "AXStatusLabel"])
            let url = v[2] as? URL
            let id = url.flatMap(bundleID(of:))
            // The Dock clears its running dot a moment after an app quits; the system knows at once, so both must agree.
            var running = v[3] as? Bool
            var background = false
            if running == true, let id, NSRunningApplication.runningApplications(withBundleIdentifier: id).allSatisfy({ $0.isTerminated }) {
                // The Dock says running and no app is: it was quit and keeps running in the background (macOS 27), or it quit a
                // moment ago and the Dock has not caught up.
                running = false
                background = true
            }
            return TaskbarItem.parse(index: index, subrole: v[0] as? String, title: v[1] as? String, url: url,
                                     bundleID: id, isRunning: running, isBackground: background, badge: v[4] as? String)
        }
    }

    private static var bundleIDs: [URL: String?] = [:]
    private static func bundleID(of url: URL) -> String? {
        if let known = bundleIDs[url] { return known }
        let id = Bundle(url: url)?.bundleIdentifier
        bundleIDs[url] = id
        return id
    }

    /// Several attributes in one round trip. An attribute the element does not have comes back as nil.
    static func values(_ element: AXUIElement, _ attributes: [String]) -> [Any?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &out) == .success,
              let array = out as? [Any] else { return attributes.map { _ in nil } }
        return array.map { item -> Any? in
            let object = item as AnyObject
            if CFGetTypeID(object) == AXValueGetTypeID(), AXValueGetType(object as! AXValue) == .axError { return nil }
            return item
        }
    }

    /// The real element for `item`, checked against what the list holds now: the Dock reorders, and a click must never land
    /// on a neighbour.
    static func element(for item: TaskbarItem) -> AXUIElement? {
        let raw = rawItems()
        if raw.indices.contains(item.index), matches(raw[item.index], item) { return raw[item.index] }
        return raw.first { matches($0, item) }
    }

    private static func matches(_ element: AXUIElement, _ item: TaskbarItem) -> Bool {
        guard TaskbarItemKind.kind(forSubrole: string(element, kAXSubroleAttribute)) == item.kind else { return false }
        if let url = item.url { return (value(element, kAXURLAttribute) as? URL) == url }
        return string(element, kAXTitleAttribute) == item.title
    }

    /// Where the item is, in the window server's coordinates.
    static func frame(of item: TaskbarItem) -> CGRect? {
        element(for: item).flatMap { frame($0) }
    }

    // ── Driving it ──────────────────────────────────────────────────────────

    static func press(_ item: TaskbarItem) {
        guard let element = element(for: item) else { return }
        AXUIElementPerformAction(element, kAXPressAction as CFString)
    }

    /// The real Dock's menu for `item`, with every submenu. The real menu opens for a moment at the real icon and is closed
    /// again before this returns.
    static func menu(for item: TaskbarItem) -> DockMenuNode? {
        guard let element = element(for: item), let menu = openMenu(on: element) else { return nil }
        lastTile = (item, element)
        let node = read(menu: menu, title: item.title)
        closeMenu(on: element)
        return node
    }

    /// Carry out the entry at `path` (an index at each level) of `item`'s menu. Opens the menu again, presses the entry,
    /// and leaves the real menu to close itself. If the path no longer leads to an entry, the menu is closed and nothing
    /// is pressed.
    @discardableResult
    static func choose(path: [Int], in item: TaskbarItem) -> Bool {
        guard !path.isEmpty, let element = tile(for: item), let menu = openMenu(on: element) else { return false }
        var current = menu
        for (depth, position) in path.enumerated() {
            let entries = children(of: current)
            guard entries.indices.contains(position) else { closeMenu(on: element); return false }
            let entry = entries[position]
            if depth == path.count - 1 {
                AXUIElementPerformAction(entry, kAXPressAction as CFString)
                return true
            }
            guard let sub = children(of: entry).first(where: { string($0, kAXRoleAttribute) == kAXMenuRole })
            else { closeMenu(on: element); return false }
            current = sub
        }
        return false
    }

    // ── The real menu ───────────────────────────────────────────────────────

    /// The tile whose menu was read last. A pick follows the read by moments, so the tile is not searched for again: it is
    /// used when it still is the same item (checked like any other lookup), which saves scanning the whole Dock.
    private static var lastTile: (item: TaskbarItem, element: AXUIElement)?

    private static func tile(for item: TaskbarItem) -> AXUIElement? {
        if let last = lastTile, last.item == item, matches(last.element, item) { return last.element }
        return element(for: item)
    }

    /// Ask the item for its menu and wait for it: it is in the item's children only about 100 to 120 ms later (measured).
    private static func openMenu(on element: AXUIElement) -> AXUIElement? {
        guard AXUIElementPerformAction(element, showMenu) == .success else { return nil }
        let deadline = Date().addingTimeInterval(0.6)
        while Date() < deadline {
            if let menu = children(of: element).first(where: { string($0, kAXRoleAttribute) == kAXMenuRole }) {
                waitUntilFilled(menu)
                return menu
            }
            Thread.sleep(forTimeInterval: 0.002)   // the Dock takes about 50 ms; look often so none of it is wasted
        }
        return nil
    }

    /// The menu element is there before its entries are: right after the Dock starts it can be empty or half-filled for a
    /// moment. Wait until it has entries and their number has stopped changing (a few polls), at most 0.3 s.
    private static func waitUntilFilled(_ menu: AXUIElement) {
        let deadline = Date().addingTimeInterval(0.3)
        var last = -1, steady = 0
        while Date() < deadline {
            let count = children(of: menu).count
            steady = count == last ? steady + 1 : 0
            if count > 0, steady >= 2 { return }
            last = count
            Thread.sleep(forTimeInterval: 0.004)
        }
    }

    /// Close the menu `element` showed. The menu element can be replaced under us, so fetch it again and retry.
    private static func closeMenu(on element: AXUIElement) {
        for _ in 0..<3 {
            guard let menu = children(of: element).first(where: { string($0, kAXRoleAttribute) == kAXMenuRole }) else { return }
            AXUIElementPerformAction(menu, cancel)
            // Wait only until it has gone (a few milliseconds), not a fixed 50.
            let gone = Date().addingTimeInterval(0.1)
            while Date() < gone, children(of: element).contains(where: { string($0, kAXRoleAttribute) == kAXMenuRole }) {
                Thread.sleep(forTimeInterval: 0.003)
            }
        }
    }

    private static func read(menu: AXUIElement, title: String) -> DockMenuNode {
        let entries = children(of: menu).map { entry -> DockMenuNode in
            let name = string(entry, kAXTitleAttribute) ?? ""
            let enabled = (value(entry, kAXEnabledAttribute) as? Bool) ?? true
            if name.isEmpty { return DockMenuNode(title: "", isEnabled: false) }
            let sub = children(of: entry).first { string($0, kAXRoleAttribute) == kAXMenuRole }
            let mark = string(entry, "AXMenuItemMarkChar") ?? ""
            return DockMenuNode(title: name, isEnabled: enabled, children: sub.map { read(menu: $0, title: name).children } ?? [],
                                isChecked: !mark.isEmpty)
        }
        return DockMenuNode(title: title, isEnabled: true, children: entries)
    }

    // ── Plain reads ─────────────────────────────────────────────────────────

    private static func value(_ element: AXUIElement, _ attribute: String) -> Any? {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &out) == .success else { return nil }
        return out
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? { value(element, attribute) as? String }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

/// Tells the taskbar when the Dock's list changed (an app launched or quit, an item moved, the Dock restarted) and keeps
/// itself attached to the right Dock process.
final class DockAXWatcher {
    private let onChange: () -> Void
    private var observer: AXObserver?
    private var list: AXUIElement?
    private var attachedPID: pid_t?
    private var healthTimer: Timer?
    private var coalesce: Timer?
    private var workspaceTokens: [NSObjectProtocol] = []

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    static func shouldReattach(attachedPID: pid_t?, currentPID: pid_t?, listAnswers: Bool) -> Bool {
        TaskbarDockWatch.shouldReattach(attachedPID: attachedPID, currentPID: currentPID, listAnswers: listAnswers)
    }

    func start() {
        attach()
        healthTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.health() }
        healthTimer?.tolerance = 2
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.changed()
            })
        }
    }

    func stop() {
        healthTimer?.invalidate(); healthTimer = nil
        coalesce?.invalidate(); coalesce = nil
        for token in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        workspaceTokens = []
        detach()
    }

    /// One coalesced call: a launch brings several notifications at once.
    fileprivate func changed() {
        guard coalesce == nil else { return }
        coalesce = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            self?.coalesce = nil
            self?.onChange()
        }
    }

    private func health() {
        var answers = false
        if let list {
            var v: CFTypeRef?
            answers = AXUIElementCopyAttributeValue(list, kAXRoleAttribute as CFString, &v) == .success
        }
        if Self.shouldReattach(attachedPID: attachedPID, currentPID: DockAX.dockPID, listAnswers: answers) {
            detach()
            attach()
            changed()
        } else if attachedPID == nil {
            attach()
            if attachedPID != nil { changed() }
        }
    }

    private func attach() {
        guard let pid = DockAX.dockPID, let list = DockAX.list() else { return }
        var made: AXObserver?
        guard AXObserverCreate(pid, dockWatcherCallback, &made) == .success, let made else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXMovedNotification, kAXResizedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification] {
            AXObserverAddNotification(made, list, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        observer = made
        self.list = list
        attachedPID = pid
    }

    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        list = nil
        attachedPID = nil
    }

    deinit { stop() }
}

private func dockWatcherCallback(observer: AXObserver, element: AXUIElement, notification: CFString,
                                 refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<DockAXWatcher>.fromOpaque(refcon).takeUnretainedValue().changed()
}


extension DockAX {
    /// The size slider the real Dock's divider carries: 0 (tile 16) to 1 (tile 128). Setting it makes the Dock resize and write its
    /// own tile size, the way dragging the divider does.
    static func setSizeFraction(_ fraction: Double) {
        guard let divider = rawItems().first(where: { values($0, [kAXSubroleAttribute])[0] as? String == "AXSeparatorDockItem" }) else { return }
        AXUIElementSetAttributeValue(divider, kAXValueAttribute as CFString, NSNumber(value: min(1, max(0, fraction))))
    }
}
