import AppKit
import PowerKit

// ── Holding an auto-hiding menu bar down under an open menu ─────────────────
//
// With "Automatically hide and show the menu bar" on, macOS keeps the bar on the screen while one of its own menus is open. Anode's
// Sound and Battery menus are panels, not menus, so macOS did not: the bar slid away as soon as the pointer went down into the menu,
// and the menu closed with it (`MenuBarWatch`). The features could not be used on such a Mac.
//
// Two ways to hold it, measured on macOS 27.3 with real auto-hide on:
//
// 1. MenuBarAgent's own (the one used). A popover shown from one of an app's status items puts MenuBarAgent into the state it is in
//    under an open menu: the bar stays with the pointer anywhere, a single press on any other item opens that item, nothing opens on
//    hover, and the bar slides away about half a second after the popover closes (also when the app is killed). Anode keeps a
//    status item of its own for this, hidden: while a menu is open it is shown for the few milliseconds the popover needs to attach,
//    the popover (empty, transparent, never takes a press, never key) is shown from it, and the item is hidden again. The icons
//    already in the bar do not move, and the app in front stays in front. Calling AppKit's private hook for this
//    (`_willPresentContent:cancellationHandler:`) by hand started MenuBarAgent's state in 1 run of 7, and ending it left the bar
//    stuck: the real popover is what is used.
//
// 2. The window server's, the fallback: SkyLight's `SLSSetMenuBarVisibilityOverrideOnDisplay(connection, display, on)`. Used at once
//    when a menu opens (until the popover is up), and on its own when the popover cannot be shown: the helper item is not placed in
//    time, Anode is hidden with ⌘H, or the menu is on another display. (A popover shown while Anode is hidden does not bring its
//    window back, but it turns macOS's own record of Anode to "not hidden" while Anode stays hidden, measured in Anode: another
//    app's Show All and `NSRunningApplication.unhide()` then cannot bring it back, and hiding again does not set it right.)
//    MenuBarAgent does not know about this hold: once the pointer has gone down into the menu it may lay its "MenuBarRevealShield"
//    window over the whole bar, and then the first press on another item only closes Anode's menu. A press that lands on the
//    shield over macOS's Sound or Battery icon is taken as a press on the icon (`NativeMenuExtraIcon`). The window server keeps this
//    request after the program that made it has gone, so Anode writes down that it holds the bar before it asks, lets go when the
//    menu closes and when it quits, and on the next launch lets go of a hold a crash or a kill left behind.

/// The window server's switch, as a protocol so the hold is tested without touching the real menu bar.
protocol MenuBarOverriding {
    /// False when the switch is not there (the private call was not found) or it refused.
    func set(_ on: Bool, display: CGDirectDisplayID) -> Bool
}

struct SkyLightMenuBarOverride: MenuBarOverriding {
    private typealias ConnectionID = @convention(c) () -> Int32
    private typealias Override = @convention(c) (Int32, UInt32, Bool) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let connection = dlsym(handle, "SLSMainConnectionID").map { unsafeBitCast($0, to: ConnectionID.self) }
    private static let override = dlsym(handle, "SLSSetMenuBarVisibilityOverrideOnDisplay").map { unsafeBitCast($0, to: Override.self) }

    func set(_ on: Bool, display: CGDirectDisplayID) -> Bool {
        guard let connection = Self.connection, let override = Self.override else { return false }
        return override(connection(), display, on) == 0
    }
}

/// MenuBarAgent's own hold, as a protocol so the hold is tested without a real status item.
protocol MenuBarAgentHolding: AnyObject {
    /// Starts holding. `done` is called once, on the main queue, with whether MenuBarAgent now holds the bar; not at all after `stop`.
    func start(_ done: @escaping (Bool) -> Void)
    func stop()
    /// Called when the hold went away without `stop` (macOS closed the popover).
    var onLost: (() -> Void)? { get set }
}

/// The hold made with a popover from a hidden status item of Anode's (see the top of this file).
final class StatusItemPopoverHold: MenuBarAgentHolding {

    /// The name macOS keeps the helper item's place and visibility under.
    static let autosaveName = "dev.anode.menuBarHold"
    /// How long a shown helper item may take to be placed in the bar (measured: 60 to 80 ms the first time, 2 to 3 ms after).
    static let placeTimeout: CFTimeInterval = 0.5

    var onLost: (() -> Void)?
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var closeObserver: NSObjectProtocol?
    private var closingOurselves = false
    /// Bumped by every start and stop, so a look still waiting for the item to be placed gives up once it is out of date.
    private var attempt = 0

    deinit {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    func start(_ done: @escaping (Bool) -> Void) {
        attempt += 1
        let mine = attempt
        let item = self.item ?? makeItem()
        item.isVisible = true
        let started = CACurrentMediaTime()
        func look() {
            guard mine == attempt else { return }
            if let button = item.button, Self.isPlaced(item) {
                let popover = self.popover ?? makePopover()
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                if let w = popover.contentViewController?.view.window {
                    w.canHide = false   // ⌘H later must not bring Anode back through it (see `ClipboardPanel`)
                    w.alphaValue = 0
                    w.ignoresMouseEvents = true
                }
                item.isVisible = false
                done(popover.isShown)
            } else if CACurrentMediaTime() - started > Self.placeTimeout {
                item.isVisible = false
                done(false)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.005, execute: look)
            }
        }
        look()
    }

    func stop() {
        attempt += 1
        if let popover, popover.isShown {
            closingOurselves = true
            popover.close()
            closingOurselves = false
        }
        // The item goes too, and is made again next time. Closing the popover alone can leave MenuBarAgent holding the bar for good
        // (measured: every time the Sound menu, which reads macOS's own Sound panel while it opens, was closed by a press on another
        // item), until the item's connection to MenuBarAgent ends, as it does when Anode quits. Removing the item ends it.
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    /// In the bar: its window's top is its screen's top (an item not yet placed has its window below the screen or nowhere).
    private static func isPlaced(_ item: NSStatusItem) -> Bool {
        guard let w = item.button?.window, let screen = w.screen else { return false }
        return abs(w.frame.maxY - screen.frame.maxY) < 1 && w.frame.width > 0
    }

    private func makeItem() -> NSStatusItem {
        // One point wide and blank: in the bar it is an empty gap, there only for the moment the popover takes to attach.
        let item = NSStatusBar.system.statusItem(withLength: 1)
        item.autosaveName = Self.autosaveName
        item.button?.title = ""
        item.button?.setAccessibilityElement(false)
        item.isVisible = false
        self.item = item
        return item
    }

    private func makePopover() -> NSPopover {
        let popover = NSPopover()
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        popover.contentViewController = content
        popover.behavior = .applicationDefined   // closed by Anode only, never by a click elsewhere
        popover.animates = false
        closeObserver = NotificationCenter.default.addObserver(forName: NSPopover.didCloseNotification, object: popover, queue: .main) { [weak self] _ in
            guard let self, !self.closingOurselves else { return }
            self.onLost?()
        }
        self.popover = popover
        return popover
    }
}

/// Where Anode writes down the displays whose bar it holds, so a hold outlives nothing but Anode itself.
protocol MenuBarHoldRecord: AnyObject {
    var heldDisplays: [CGDirectDisplayID] { get set }
}

final class DefaultsMenuBarHoldRecord: MenuBarHoldRecord {
    private let defaults: UserDefaults
    private let key = "menuBarHeldDisplays"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var heldDisplays: [CGDirectDisplayID] {
        get { (defaults.array(forKey: key) as? [NSNumber])?.map { $0.uint32Value } ?? [] }
        set { if newValue.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(newValue.map { NSNumber(value: $0) }, forKey: key) } }
    }
}

/// Keeps the menu bar of a display on the screen while any of Anode's menus on it is open. Main thread only.
final class MenuBarHold {

    /// A test run and the installer test's sandboxed copy never touch the real bar: the window server's switch is global and outlives them.
    static let shared = Settings.isTestRun || AppSandbox.isOn
        ? MenuBarHold(override: NoMenuBarOverride(), record: MemoryMenuBarHoldRecord())
        : MenuBarHold(override: SkyLightMenuBarOverride(), record: DefaultsMenuBarHoldRecord(), agent: StatusItemPopoverHold(),
                      agentMayShow: { !NSApp.isHidden })

    /// What MenuBarAgent calls the window it lays over a hidden bar to see the pointer arrive. It can lie over a bar the window server
    /// holds (MenuBarAgent still counts it as hidden), so a press on an icon lands on it instead.
    static let revealShieldIdentifier = "MenuBarRevealShield"

    /// Whether any bar is held now. Read from the event tap's thread, so kept under a lock of its own.
    static var isHoldingAny: Bool { holdingLock.lock(); defer { holdingLock.unlock() }; return holding }
    private static let holdingLock = NSLock()
    private static var holding = false
    /// Only the app's own hold says so (a test's holds with fakes do not).
    private func noteHolding() {
        guard self === Self.shared else { return }
        Self.holdingLock.lock(); Self.holding = !holders.isEmpty; Self.holdingLock.unlock()
    }

    private let override: MenuBarOverriding
    private let record: MenuBarHoldRecord
    private let agent: MenuBarAgentHolding?
    /// Whether MenuBarAgent's hold may be made now: not while Anode is hidden with ⌘H (see the top of this file).
    private let agentMayShow: () -> Bool
    /// The display MenuBarAgent's hold is for: the main one, where the helper item is.
    private let agentDisplay: () -> CGDirectDisplayID
    /// Open menus per display: the Sound menu can open as the Battery one closes, and the bar is let go only when both have.
    private var holders: [CGDirectDisplayID: Int] = [:]
    /// Displays whose bar the window server holds for Anode now.
    private var overridden: Set<CGDirectDisplayID> = []
    /// The display MenuBarAgent holds for Anode (asked for or done), nil while it holds none.
    private var agentHeld: CGDirectDisplayID?

    init(override: MenuBarOverriding, record: MenuBarHoldRecord, agent: MenuBarAgentHolding? = nil,
         agentMayShow: @escaping () -> Bool = { true }, agentDisplay: @escaping () -> CGDirectDisplayID = { CGMainDisplayID() }) {
        self.override = override
        self.record = record
        self.agent = agent
        self.agentMayShow = agentMayShow
        self.agentDisplay = agentDisplay
        agent?.onLost = { [weak self] in self?.agentLost() }
    }

    /// A menu on `display` opened. Returns a token for `end`, or nil when the bar could not be held (nothing to let go then).
    @discardableResult
    func begin(display: CGDirectDisplayID) -> CGDirectDisplayID? {
        if let n = holders[display] { holders[display] = n + 1; return display }
        // The window server's hold at once, so the bar cannot slide away while MenuBarAgent's is being made.
        let overrode = holdWithOverride(display)
        let viaAgent = agent != nil && display == agentDisplay() && agentMayShow()
        guard overrode || viaAgent else { return nil }
        holders[display] = 1
        noteHolding()
        if viaAgent, let agent {
            agentHeld = display
            agent.start { [weak self] holds in
                guard let self, self.agentHeld == display, self.holders[display] != nil else { return }
                if holds {
                    // MenuBarAgent holds it now: the window server's hold goes, so its shield never comes.
                    self.letGoOfOverride(display)
                } else {
                    self.agentHeld = nil
                    FeatureLog.append("sound-menu.log", "menu bar hold: MenuBarAgent's could not be made, the window server's is used")
                    if !self.overridden.contains(display) { _ = self.holdWithOverride(display) }
                }
            }
        }
        return display
    }

    /// The menu that `begin` gave the token to closed.
    func end(_ display: CGDirectDisplayID?) {
        guard let display, let n = holders[display] else { return }
        if n > 1 { holders[display] = n - 1; return }
        holders[display] = nil
        noteHolding()
        if agentHeld == display { agentHeld = nil; agent?.stop() }
        letGoOfOverride(display)
    }

    /// Anode quits: every bar it holds is let go.
    func endAll() {
        if agentHeld != nil { agentHeld = nil; agent?.stop() }
        for display in overridden { _ = override.set(false, display: display) }
        overridden.removeAll()
        holders.removeAll()
        noteHolding()
        record.heldDisplays = []
    }

    /// At launch: a hold the last run wrote down and never let go of (it crashed or was killed with a menu open) is let go now.
    func releaseLeftover() {
        let left = record.heldDisplays.filter { holders[$0] == nil }
        guard !left.isEmpty else { return }
        for display in left { _ = override.set(false, display: display) }
        record.heldDisplays = record.heldDisplays.filter { !left.contains($0) }
        FeatureLog.append("sound-menu.log", "let go of a menu bar hold left by the last run (displays \(left))")
    }

    /// macOS closed the popover while a menu was open: the window server holds the bar instead.
    private func agentLost() {
        guard let display = agentHeld else { return }
        agentHeld = nil
        FeatureLog.append("sound-menu.log", "menu bar hold: macOS closed the popover, the window server's hold is used")
        if holders[display] != nil, !overridden.contains(display) { _ = holdWithOverride(display) }
    }

    private func holdWithOverride(_ display: CGDirectDisplayID) -> Bool {
        // Written down first: a crash between the two then lets go of a hold that may not be there, which is harmless.
        record.heldDisplays = Array(Set(record.heldDisplays + [display]))
        guard override.set(true, display: display) else {
            record.heldDisplays = record.heldDisplays.filter { $0 != display }
            return false
        }
        overridden.insert(display)
        return true
    }

    private func letGoOfOverride(_ display: CGDirectDisplayID) {
        guard overridden.remove(display) != nil else { return }
        _ = override.set(false, display: display)
        record.heldDisplays = record.heldDisplays.filter { $0 != display }
    }

    /// The display whose menu bar a menu hangs from: the one under its icon (top-left global points, as `CGGetDisplaysWithPoint` takes them).
    static func display(under icon: CGRect) -> CGDirectDisplayID {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        let p = CGPoint(x: icon.midX, y: icon.midY)
        if CGGetDisplaysWithPoint(p, 1, &id, &count) == .success, count > 0 { return id }
        return CGMainDisplayID()
    }
}

/// The switch in a test run and in the installer test's copy: nothing is held.
struct NoMenuBarOverride: MenuBarOverriding {
    func set(_ on: Bool, display: CGDirectDisplayID) -> Bool { false }
}

final class MemoryMenuBarHoldRecord: MenuBarHoldRecord {
    var heldDisplays: [CGDirectDisplayID] = []
}
