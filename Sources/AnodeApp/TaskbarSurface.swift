import AppKit
import PowerKit

/// The bar as the person sees it: the panel over the pinned Dock, the watcher that follows the Dock's list, and what a
/// click, a right-click, the eye and a drop do. Everything here reads the real Dock and passes actions to it.
final class TaskbarLiveSurface: TaskbarSurface {
    private let settings: Settings
    private let previews: () -> DockPreviews?
    /// The look on screen: the Windows-style bar or the Dock replica. Swapped when the style setting changes.
    private var panel: TaskbarDisplay
    private var shownStyle: TaskbarStyle
    private let bounce = TaskbarBounce()
    private lazy var keeper = TaskbarWindowKeeper(reserved: { [weak self] in self?.reservedInsets ?? .zero },
                                                  isBarShowing: { [weak self] in self?.panel.isVisible == true })
    /// The front app's window is full screen on the main screen (a browser's full-screen video has no Space of its own, so the
    /// window list alone does not show it).
    private var frontFullScreen = false
    private let actions = TaskbarActions()
    private let stack = DockReplicaStack()
    private let reveal = TaskbarReveal(authenticator: LAAuthenticator())
    private let hiddenList = TaskbarHiddenList()
    private let menuSession = TaskbarMenuSession()
    private var watcher: DockAXWatcher?
    private var items: [TaskbarItem] = []
    private var launchWatch: NSKeyValueObservation?
    private let minimizeSnapshot = MinimizeSnapshot()
    private var minimizedWindows: [String: (icon: NSImage, id: CGWindowID, bundleID: String?, owners: Set<String>)] = [:]
    /// Looks again every moment while the bar is not showing (the Dock is restarting, a full-screen app is up, the screens
    /// are changing) and brings it back the moment it can be placed. Not running while the bar is showing.
    private var returnTimer: Timer?
    /// After a reorder the Dock restarts and for a while reports nothing or the old order: until then what the bar shows is
    /// what the person just made, and the Dock is not read.
    private var holdUntil = Date.distantPast
    private var lockTimer: Timer?
    private var burstTimers: [Timer] = []
    private var tokens: [NSObjectProtocol] = []
    private var distributedToken: NSObjectProtocol?
    private(set) var isStarted = false

    /// After the Dock restarts it reports a wrong layout for about 15 seconds (measured).
    static let restartHold: TimeInterval = 20

    /// The person's own Dock settings, read each time the shelf is drawn (the Dock's preferences carry no change notice).
    private let preferences: () -> DockPreferences

    init(settings: Settings, previews: @escaping () -> DockPreviews?,
         preferences: @escaping () -> DockPreferences = {
             DockPreferences.read(from: LiveDockPreferenceSource(), record: DefaultsTaskbarRecords().load())
         }) {
        self.settings = settings
        self.previews = previews
        self.preferences = preferences
        shownStyle = settings.taskbarStyle
        panel = Self.makeDisplay(for: settings.taskbarStyle)
        wire()
    }

    /// The window for a look.
    private static func makeDisplay(for style: TaskbarStyle) -> TaskbarDisplay {
        switch style {
        case .bar: return TaskbarPanel()
        case .dock: return DockReplicaPanel()
        }
    }

    /// The style changed in Settings: the old window goes away and the new look takes its place, without touching the real Dock.
    private func swapDisplayIfNeeded() {
        guard settings.taskbarStyle != shownStyle else { return }
        stack.close()
        panel.close()
        shownStyle = settings.taskbarStyle
        panel = Self.makeDisplay(for: shownStyle)
        wire()
    }

    // ── Lifecycle ───────────────────────────────────────────────────────────

    func start() {
        guard !isStarted else { return refresh() }
        isStarted = true
        let w = DockAXWatcher { [weak self] in self?.refresh() }
        w.start()
        watcher = w
        let ws = NSWorkspace.shared.notificationCenter
        // Nothing tells the bar when the Dock changes a dot or a badge, so after anything that may have changed one (the front app
        // changed, an app launched, quit, hid or showed, the Space changed) it looks again at a quickening-then-slowing rate for a
        // few seconds, then goes quiet.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            tokens.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
                self?.burst()
            })
        }
        // No picture is taken of a hidden app's window while the list is locked, in front or not.
        minimizeSnapshot.skipsWindows = { [weak self] pid in
            guard let self, let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return false }
            return !self.reveal.isUnlocked && self.settings.taskbarHiddenApps.contains(id)
        }
        minimizeSnapshot.start()
        // An app that starts any other way (Spotlight, Finder, `open`) bounces too, as it does in the Dock: from the moment its
        // process is listed, not when it has finished starting (the Dock's bounce is how the person sees a slow app is coming).
        launchWatch = NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) { [weak self] _, change in
            let before = Set((change.oldValue ?? []).map(\.processIdentifier))
            for app in change.newValue ?? [] where !before.contains(app.processIdentifier) {
                guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { continue }
                DispatchQueue.main.async {
                    // The Dock lists the new tile at once; look for it now and over the next seconds, not only when the app has
                    // finished starting (which is when the launch notification comes).
                    self?.refresh()
                    self?.burst()
                    self?.bounceLaunched(bundleID: id, tries: 30)
                }
            }
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            tokens.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.lock() })
        }
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        distributedToken = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.lock() }
        refresh()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        returnTimer?.invalidate(); returnTimer = nil
        lockTimer?.invalidate(); lockTimer = nil
        burstTimers.forEach { $0.invalidate() }; burstTimers = []
        keeper.stop()
        bounce.stopAll()
        launchWatch?.invalidate(); launchWatch = nil
        minimizeSnapshot.stop()
        watcher?.stop(); watcher = nil
        for t in tokens { NSWorkspace.shared.notificationCenter.removeObserver(t); NotificationCenter.default.removeObserver(t) }
        tokens = []
        if let distributedToken { DistributedNotificationCenter.default().removeObserver(distributedToken) }
        distributedToken = nil
        hiddenList.close()
        reveal.lock()
        stack.close()
        panel.close()
    }

    func refresh() {
        guard isStarted else { return }
        if Date() < holdUntil {
            // The Dock is restarting: leave the bar as it is, and look again when the hold is over.
            watchForReturn()
            return
        }
        swapDisplayIfNeeded()
        items = DockAX.items()
        render()
        panel.refresh(height: barHeight, hidden: frontFullScreen)
        syncKeeper()
        watchForReturn()
    }

    /// Look again at each of `TaskbarRefreshPlan.burstDelays`; a new trigger starts the run over.
    private func burst() {
        burstTimers.forEach { $0.invalidate() }
        burstTimers = TaskbarRefreshPlan.burstDelays.map { delay in
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in self?.refresh() }
        }
    }

    private func syncKeeper() {
        // The Dock look always keeps windows clear (its checkbox is greyed out): the real Dock does, when it is not hiding.
        keeper.shrinksWindows = settings.taskbarKeepWindowsAbove || settings.taskbarStyle == .dock
        keeper.onFullScreenChange = { [weak self] value in
            guard let self, self.frontFullScreen != value else { return }
            self.frontFullScreen = value
            self.refresh()
        }
        keeper.start()
        keeper.barChanged()
    }

    /// A click on an app: the Dock opens or switches to it, and an app that is not running yet bounces until it has started, as it
    /// does in the Dock.
    private func activate(_ item: TaskbarItem) {
        if shownStyle == .dock, item.kind == .folder, let url = item.url, openStack(url, item) { return }
        stack.close()
        let launching = item.kind == .app && !item.isRunning
        DockAX.press(item)
        guard launching, let frame = panel.iconFrameOnScreen(of: item), let image = panel.iconImage(of: item) else { return }
        bounce.start(item: item, frame: frame, image: image)
    }

    /// The bounce for an app that started without a click on its tile. Only while its tile is on screen; a click's own bounce, still
    /// running, is not doubled (the bounce keys by path).
    /// A new app's tile comes in a moment after its process; look every 0.1 s for up to `tries` times.
    private func bounceLaunched(bundleID: String, tries: Int) {
        guard isStarted, tries > 0 else { return }
        guard let item = items.first(where: { $0.kind == .app && $0.bundleID == bundleID }),
              let frame = panel.iconFrameOnScreen(of: item), let image = panel.iconImage(of: item),
              NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }),
              // A tile still growing in (the glide) is not at its size yet; the hop starts once it is.
              frame.width >= (panel.tileSize ?? 0) * 0.85 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.bounceLaunched(bundleID: bundleID, tries: tries - 1) }
            return
        }
        bounce.start(item: item, frame: frame, image: image)
    }

    /// A folder tile on the Dock replica: its stack opens the way the real Dock's does. False when there is nowhere to put it.
    private func openStack(_ url: URL, _ item: TaskbarItem) -> Bool {
        guard let tile = panel.iconFrameOnScreen(of: item), let shelf = panel.shelfFrame ?? panel.frame, let tileSize = panel.tileSize,
              let screen = NSScreen.screens.first else { return false }
        let settings = DockStackSettings.read(others: LiveDockPinned().pinnedOthers(), folder: url)
        stack.onChange = { [weak self] in self?.panel.openStackURL = self?.stack.openFolder }
        previews()?.hideFromBar()
        stack.toggle(folder: url, tile: tile, tileSize: tileSize, shelf: shelf, orientation: preferences().orientation, screen: screen,
                     settings: settings) { [weak self] menu in
            self?.panel.popUp(menu, at: NSPoint(x: tile.midX, y: tile.midY))
        }
        return true
    }

    /// How tall the bar is now, for windows that must stay above it.
    var barHeight: CGFloat { TaskbarGeometry.barHeight(size: settings.taskbarSize) }

    /// What the bar takes from the screen, on each edge, for windows that must stay clear of it.
    var reservedInsets: ScreenInsets {
        switch shownStyle {
        case .bar: return TaskbarReservedInsets.bar(height: barHeight)
        case .dock:
            let prefs = preferences()
            let thickness = panel.shelfThickness ?? DockReplicaMetrics.shelfThickness(tile: CGFloat(prefs.tileSize))
            return TaskbarReservedInsets.dock(prefs: prefs, shelfThickness: thickness)
        }
    }

    /// Is this app one the person hid, with the hidden list locked and the app not in front (the rule for its own tile)?
    private func isLockedHidden(bundleID: String?) -> Bool {
        guard let bundleID, !reveal.isUnlocked, settings.taskbarHiddenApps.contains(bundleID) else { return false }
        return bundleID != NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// A minimized window the hidden rule covers: any app that has a window of that title is hidden (a title two apps share cannot
    /// say whose it is, so it fails closed).
    private func isLockedHiddenWindow(title: String) -> Bool {
        // A title a hidden app's minimized window has, read through Accessibility, is covered whatever the window list says.
        if lockedHiddenTitles.contains(title) { return true }
        guard let owners = minimizedWindows[title]?.owners, !owners.isEmpty else { return hiddenReadIncomplete }
        return owners.contains { isLockedHidden(bundleID: $0) }
    }

    /// The minimized-window titles of the hidden apps while the list is locked (none when it is unlocked or nothing is hidden).
    private var lockedHiddenTitles: Set<String> = []
    private var hiddenReadIncomplete = false

    /// Draw the zones from `items` and the current settings.
    private func render() {
        minimizedWindows = TaskbarSystem.minimizedWindows(for: items)
        if !minimizedWindows.isEmpty { WindowPreviews.shared.pruneClosed() }
        if reveal.isUnlocked || !items.contains(where: { $0.kind == .minimizedWindow }) {
            lockedHiddenTitles = []; hiddenReadIncomplete = false
        } else {
            let read = TaskbarSystem.minimizedTitles(ofApps: Set(settings.taskbarHiddenApps))
            // A hidden app that did not answer: what was known stays, and a tile not positively a visible app's is left out.
            lockedHiddenTitles = read.complete ? read.titles : lockedHiddenTitles.union(read.titles)
            hiddenReadIncomplete = !read.complete
        }
        let hidden = Set(settings.taskbarHiddenApps)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        // A minimized window has no bundle id of its own (the Dock lists its title), so the hidden rule is applied to the app that
        // owns it: while the hidden list is locked its minimized windows are left out too, with their pictures.
        let items = items.filter { !($0.kind == .minimizedWindow && isLockedHiddenWindow(title: $0.title)) }
        let zones = TaskbarZoneBuilder.zones(items: items, hiddenIDs: hidden, frontmostID: front, revealed: reveal.isUnlocked)
        panel.configure(preferences: preferences())
        let ordered = DockReplicaItems.ordered(items: items, hiddenIDs: hidden, frontmostID: front, revealed: reveal.isUnlocked)
        panel.update(zones: zones, alignment: settings.taskbarAppsAlignment, ordered: ordered)
        panel.isUnlocked = reveal.isUnlocked
        panel.trashIsFull = TaskbarSystem.trashIsFull()
    }

    /// While the bar is not showing (or a hold is on), look again every moment; once it shows and nothing holds, stop.
    private func watchForReturn() {
        let needed = !panel.isVisible || Date() < holdUntil
        if !needed { returnTimer?.invalidate(); returnTimer = nil; return }
        guard returnTimer == nil else { return }
        returnTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.isStarted else { return }
            if Date() < self.holdUntil { return }
            self.refresh()
        }
        returnTimer?.tolerance = 0.5
    }

    /// Dock apps dragged along the bar: the real Dock's pinned list is reordered the same way, the bar shows the new order at
    /// once, and the Dock is not read again until it has restarted.
    private func reorder(_ item: TaskbarItem, before: TaskbarItem?) {
        guard let url = item.url, TaskbarReorder.move(app: url, before: before?.url, in: LiveDockPinned()) else { return }
        items = TaskbarReorder.reordered(items, urls: items.map(\.url), moving: url, before: before?.url)
        render()
        holdUntil = Date().addingTimeInterval(Self.restartHold)
        watchForReturn()
    }

    // ── What the bar does ───────────────────────────────────────────────────

    private func wire() {
        let view = panel
        // The Dock replica's name label and the window preview are never up together.
        (view as? DockReplicaPanel)?.labelHeldBack = { [weak self] item in
            guard let id = item.bundleID,
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return false }
            return self?.previews()?.isShowingPreview(forPid: app.processIdentifier) == true
        }
        previews()?.onShown = { [weak self] in (self?.panel as? DockReplicaPanel)?.hideLabel() }
        view.iconProvider = { [weak self] item in self?.minimizedWindows[item.title]?.icon }
        // The window's last picture, when Screen Recording lets Anode take pictures: the Dock replica draws it as the real Dock does.
        (view as? DockReplicaPanel)?.pictureProvider = { [weak self] item in
            guard let self, let window = self.minimizedWindows[item.title], !self.isLockedHiddenWindow(title: item.title) else { return nil }
            return WindowPreviews.shared.image(for: window.id)
        }
        view.onActivate = { [weak self] item in self?.activate(item) }
        bounce.onChange = { [weak self] paths in self?.panel.hiddenIconPaths = paths }
        view.holdsShown = { [weak self] in
            guard let self else { return false }
            return self.menuSession.isOpen || self.hiddenList.isOpen || self.previews()?.isShowingPreview == true
                || self.stack.openFolder != nil
        }
        view.onDividerMenu = { [weak self] point in self?.showDividerMenu(at: point) }
        view.onResize = { [weak self] tile, final in self?.resized(tile: tile, final: final) }
        view.onDragOut = { [weak self] item, point in self?.dragOut(item, at: point) }
        view.onPin = { [weak self] urls, before in self?.pin(urls, before: before) }
        view.onSearch = { [weak self] in self?.actions.searchPressed() }
        view.onSecondary = { [weak self] item, point in self?.showMenu(for: item, at: point) }
        view.onEye = { [weak self] anchor in self?.eyePressed(anchor) }
        view.onHover = { [weak self] item, rect in self?.hovered(item, rect) }
        view.onDrop = { [weak self] urls, item in self?.actions.drop(urls, on: item) ?? false }
        view.onReorder = { [weak self] item, before in self?.reorder(item, before: before) }
        view.onHideDrop = { [weak self] item in
            if let id = item.bundleID { self?.apply(.hideFromBar(bundleID: id)) }
        }
        hiddenList.onClose = { [weak self] in self?.lock() }
    }

    private func hovered(_ item: TaskbarItem?, _ rect: CGRect) {
        // While a right-click menu is up (or being built) no preview opens: a hover that was already waiting must not show one.
        if menuSession.isOpen { previews()?.closeForMenu(); return }
        guard let item, item.kind == .app, let id = item.bundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else {
            previews()?.hideFromBar()
            return
        }
        previews()?.showFromBar(pid: app.processIdentifier, iconInWindowServer: rect)
    }

    /// The real Dock's menu for the item, drawn as Anode's own where the person clicked, with Hide/Show appended. One menu
    /// at a time: a second right-click while one is open does nothing.
    private func showMenu(for item: TaskbarItem, at screenPoint: NSPoint) {
        guard menuSession.begin() else { return }
        defer { menuSession.end() }
        previews()?.closeForMenu()
        let node = DockAX.menu(for: item) ?? DockMenuNode(title: item.title)
        let extras = TaskbarMenuBuilder.extras(for: item, hiddenIDs: Set(settings.taskbarHiddenApps))
        let menu = TaskbarMenuBuilder.menu(from: node, extra: extras,
                                           pick: { [weak self] path in
                                               DispatchQueue.main.async {
                                                   guard let self else { return }
                                                   // The standard entries are done here; only an app's own entries need the real menu
                                                   // opened again (it shows on screen for a moment).
                                                   if let action = DockDirectAction.resolve(menu: node, path: path) {
                                                       switch action {
                                                       case .pin where self.setPinned(true, item): return
                                                       case .unpin where self.setPinned(false, item): return
                                                       case .pin, .unpin: break
                                                       default: if DockDirect.perform(action, for: item) { return }
                                                       }
                                                   }
                                                   DockAX.choose(path: path, in: item)
                                               }
                                           },
                                           extraPick: { [weak self] extra in self?.apply(extra) })
        guard !menu.items.isEmpty else { return }
        previews()?.closeForMenu()
        panel.popUp(menu, at: screenPoint)
    }

    // ── Taking tiles off the Dock and putting apps on ───────────────────────

    /// An app tile was dragged off the shelf and let go: the Dock removes it with its puff of smoke, by its own menu entry (a
    /// running app keeps its tile until it quits; the Finder and the Trash have no such entry, so nothing happens to them).
    private func dragOut(_ item: TaskbarItem, at point: NSPoint) {
        // An app on the pinned list comes off it directly, with no real menu opened; anything else (a folder) goes the old way.
        if item.kind == .app, item.url != nil, setPinned(false, item) {
            NSAnimationEffect.poof.show(centeredAt: point, size: .zero)
            return
        }
        guard let node = DockAX.menu(for: item), let path = node.removalPath() else { return }
        NSAnimationEffect.poof.show(centeredAt: point, size: .zero)
        DispatchQueue.main.async { DockAX.choose(path: path, in: item) }
    }

    /// Put an app on the Dock's pinned list or take it off, as "Keep in Dock" and "Remove from Dock" do, and show it at once.
    /// A pinned app that is not running loses its tile; a running one keeps it (it stays on the Dock until it quits). False
    /// when nothing changed (not an app, or not pinned / already pinned), so the real menu can be used instead.
    private func setPinned(_ pinned: Bool, _ item: TaskbarItem) -> Bool {
        guard item.kind == .app, let url = item.url else { return false }
        let store = LiveDockPinned()
        let done = pinned ? TaskbarReorder.pin(app: url, label: item.title, before: nil, in: store)
                          : TaskbarReorder.unpin(app: url, in: store)
        guard done else { return false }
        if !pinned && !item.isRunning, let at = items.firstIndex(where: { $0.url == item.url && $0.title == item.title }) {
            items.remove(at: at)
            render()
        }
        holdUntil = Date().addingTimeInterval(Self.restartHold)
        watchForReturn()
        return true
    }

    /// App bundles dropped on the shelf: pinned before the tile they were dropped at (the end when none).
    private func pin(_ urls: [URL], before: TaskbarItem?) {
        var changed = false
        for url in urls {
            let label = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            // One Dock restart for the lot: the list is written for each, the Dock restarted once at the end.
            guard TaskbarReorder.pin(app: url, label: label, before: before?.url, in: LiveDockPinned()) else { continue }
            changed = true
            // Shown at once, in the place it was dropped; the Dock is not read again until it has restarted.
            let at = before.flatMap { b in items.firstIndex(where: { $0.url == b.url && $0.title == b.title }) }
                ?? items.firstIndex(where: { $0.kind == .separator }) ?? items.count
            let id = Bundle(url: url)?.bundleIdentifier
            items.insert(TaskbarItem(index: at, kind: .app, title: label, url: url, bundleID: id,
                                     isRunning: id.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false), at: at)
        }
        if changed { render() }
        if changed { holdUntil = Date().addingTimeInterval(Self.restartHold); watchForReturn() }
    }

    // ── The divider ─────────────────────────────────────────────────────────

    /// The divider's menu, worded from the person's own Dock settings and carried out the way the real one does.
    private func showDividerMenu(at screenPoint: NSPoint) {
        guard menuSession.begin() else { return }
        defer { menuSession.end() }
        previews()?.closeForMenu()
        func build(_ entries: [DockDividerMenu.Entry]) -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for entry in entries {
                switch entry {
                case .separator: menu.addItem(.separator())
                case .submenu(let title, let sub):
                    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    item.submenu = build(sub)
                    menu.addItem(item)
                case .item(let title, let checked, let action):
                    let item = NSMenuItem(title: title, action: #selector(TaskbarMenuBuilder.MenuAction.run), keyEquivalent: "")
                    let run = TaskbarMenuBuilder.MenuAction { [weak self] in self?.dividerAction(action) }
                    item.target = run
                    item.representedObject = run
                    item.state = checked ? .on : .off
                    menu.addItem(item)
                }
            }
            return menu
        }
        panel.popUp(build(DockDividerMenu.entries(for: preferences())), at: screenPoint)
    }

    private func dividerAction(_ action: DockDividerMenu.Action) {
        switch action {
        case .setHiding(let on):
            TaskbarDockState(settings: LiveDockSettings(), records: DefaultsTaskbarRecords()).setPersonsAutohide(on)
            refresh()
        case .setMagnification(let on): DockPreferenceWriter.set("magnification", on as CFBoolean)
        case .setPosition(let o): DockPreferenceWriter.set("orientation", o.rawValue as CFString)
        case .setMinimizeEffect(let e): DockPreferenceWriter.set("mineffect", e as CFString)
        case .openSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Dock-Settings.extension") { NSWorkspace.shared.open(url) }
        }
    }

    /// The divider was dragged: the real Dock's own size handle is set, so it writes the tile size the way it does for its own
    /// divider (at most a few times a second while dragging, and once at the end).
    private var lastResize = Date.distantPast
    private func resized(tile: Int, final: Bool) {
        guard final || Date().timeIntervalSince(lastResize) > 0.15 else { return }
        lastResize = Date()
        DockAX.setSizeFraction(DockReplicaMetrics.sizeFraction(tile: CGFloat(tile)))
    }

    private func apply(_ extra: TaskbarMenuExtra) {
        var hidden = settings.taskbarHiddenApps
        switch extra {
        case .hideFromBar(let id): if !hidden.contains(id) { hidden.append(id) }
        case .showInBar(let id): hidden.removeAll { $0 == id }
        }
        settings.taskbarHiddenApps = hidden
    }

    // ── The eye ─────────────────────────────────────────────────────────────

    private func eyePressed(_ anchor: CGRect) {
        if hiddenList.isOpen { return hiddenList.close() }
        reveal.requestUnlock { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.hiddenList.show(apps: [], message: "Hidden apps are locked", anchor: anchor, onOpen: { _ in }, onShow: { _ in })
                return
            }
            self.startLockTimer()
            self.refresh()
            let hidden = Set(self.settings.taskbarHiddenApps)
            let apps = self.items.filter { $0.kind == .app && ($0.bundleID.map(hidden.contains) ?? false) }
            self.hiddenList.show(apps: apps, anchor: anchor, onOpen: { item in
                if let url = item.url { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
            }, onShow: { [weak self] item in
                if let id = item.bundleID { self?.apply(.showInBar(bundleID: id)) }
            })
        }
    }

    private func startLockTimer() {
        lockTimer?.invalidate()
        lockTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.reveal.tick()
            if !self.reveal.isUnlocked { self.lock() }
        }
        lockTimer?.tolerance = 5
    }

    /// The list closed, the Mac locked or slept, or the time ran out: the hidden apps' icons leave the bar again.
    private func lock() {
        lockTimer?.invalidate(); lockTimer = nil
        let wasUnlocked = reveal.isUnlocked
        reveal.lock()
        if hiddenList.isOpen { hiddenList.onClose = {}; hiddenList.close(); hiddenList.onClose = { [weak self] in self?.lock() } }
        if wasUnlocked { refresh() }
    }
}
