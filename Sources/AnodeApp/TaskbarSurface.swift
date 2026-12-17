import AppKit
import PowerKit

/// The bar as the person sees it: the panel over the pinned Dock, the watcher that follows the Dock's list, and what a
/// click, a right-click, the eye and a drop do. Everything here reads the real Dock and passes actions to it.
final class TaskbarLiveSurface: TaskbarSurface {
    private let settings: Settings
    private let previews: () -> DockPreviews?
    private let panel = TaskbarPanel()
    private let bounce = TaskbarBounce()
    private lazy var keeper = TaskbarWindowKeeper(barHeight: { [weak self] in self?.barHeight ?? 0 },
                                                  isBarShowing: { [weak self] in self?.panel.isVisible == true })
    /// The front app's window is full screen on the main screen (a browser's full-screen video has no Space of its own, so the
    /// window list alone does not show it).
    private var frontFullScreen = false
    private let actions = TaskbarActions()
    private let reveal = TaskbarReveal(authenticator: LAAuthenticator())
    private let hiddenList = TaskbarHiddenList()
    private let menuSession = TaskbarMenuSession()
    private var watcher: DockAXWatcher?
    private var items: [TaskbarItem] = []
    private var minimizedIcons: [String: NSImage] = [:]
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

    init(settings: Settings, previews: @escaping () -> DockPreviews?) {
        self.settings = settings
        self.previews = previews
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
        watcher?.stop(); watcher = nil
        for t in tokens { NSWorkspace.shared.notificationCenter.removeObserver(t); NotificationCenter.default.removeObserver(t) }
        tokens = []
        if let distributedToken { DistributedNotificationCenter.default().removeObserver(distributedToken) }
        distributedToken = nil
        hiddenList.close()
        reveal.lock()
        panel.close()
    }

    func refresh() {
        guard isStarted else { return }
        if Date() < holdUntil {
            // The Dock is restarting: leave the bar as it is, and look again when the hold is over.
            watchForReturn()
            return
        }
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
        keeper.shrinksWindows = settings.taskbarKeepWindowsAbove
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
        let launching = item.kind == .app && !item.isRunning
        DockAX.press(item)
        guard launching, let frame = panel.view.iconFrameOnScreen(of: item), let image = panel.view.iconImage(of: item) else { return }
        bounce.start(item: item, frame: frame, image: image)
    }

    /// How tall the bar is now, for windows that must stay above it.
    var barHeight: CGFloat { TaskbarGeometry.barHeight(size: settings.taskbarSize) }

    /// Draw the zones from `items` and the current settings.
    private func render() {
        minimizedIcons = TaskbarSystem.minimizedIcons(for: items)
        let hidden = Set(settings.taskbarHiddenApps)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let zones = TaskbarZoneBuilder.zones(items: items, hiddenIDs: hidden, frontmostID: front, revealed: reveal.isUnlocked)
        panel.update(zones: zones, alignment: settings.taskbarAppsAlignment)
        panel.view.isUnlocked = reveal.isUnlocked
        panel.view.trashIsFull = TaskbarSystem.trashIsFull()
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
        let view = panel.view
        view.iconProvider = { [weak self] item in self?.minimizedIcons[item.title] }
        view.onActivate = { [weak self] item in self?.activate(item) }
        bounce.onChange = { [weak self] paths in self?.panel.view.hiddenIconPaths = paths }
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
        previews()?.hideFromBar()
        let node = DockAX.menu(for: item) ?? DockMenuNode(title: item.title)
        let extras = TaskbarMenuBuilder.extras(for: item, hiddenIDs: Set(settings.taskbarHiddenApps))
        let menu = TaskbarMenuBuilder.menu(from: node, extra: extras,
                                           pick: { path in DispatchQueue.main.async { DockAX.choose(path: path, in: item) } },
                                           extraPick: { [weak self] extra in self?.apply(extra) })
        guard !menu.items.isEmpty, let window = panel.view.window else { return }
        // Opened from the bar's top edge, under the pointer's column: the bar is at the bottom of the screen, so AppKit puts the
        // menu above that point, clear of the icons (a menu opened at the pointer covered half the bar, and its submenu was
        // pushed up away from the entry that opened it).
        let anchor = NSPoint(x: screenPoint.x, y: window.frame.maxY)
        let inWindow = window.convertFromScreen(NSRect(origin: anchor, size: .zero)).origin
        menu.popUp(positioning: nil, at: panel.view.convert(inWindow, from: nil), in: panel.view)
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
