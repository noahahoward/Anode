import AppKit
import PowerKit

// ── Holding an auto-hiding menu bar down under an open menu ─────────────────
//
// With "Automatically hide and show the menu bar" on, macOS keeps the bar on the screen while one of its own menus is open. Anode's
// Sound and Battery menus are panels, not menus, so macOS did not: the bar slid away as soon as the pointer went down into the menu,
// and the menu closed with it (`MenuBarWatch`). The features could not be used on such a Mac.
//
// While one of those menus is open Anode now asks the window server to keep the bar shown, with SkyLight's
// `SLSSetMenuBarVisibilityOverrideOnDisplay(connection, display, on)` (looked up by name; without it nothing is held and the menu
// closes with the bar, as before). Measured on macOS 27.3 with another app in front hiding its bar: on, the bar stays down with the
// pointer anywhere; off, it slides away as usual.
//
// The window server keeps the request after the program that made it has gone (measured: a probe that turned it on and exited
// left the bar down for every app until another program turned it off). So Anode writes down that it holds the bar before it asks,
// lets go when the menu closes and when it quits, and on the next launch lets go of a hold a crash or a kill left behind.
//
// MenuBarAgent does not know about the hold. Once the pointer has gone down into the menu it counts the bar as hidden and may lay
// its "MenuBarRevealShield" window over the whole bar, where the pointer arriving would reveal it. A press on macOS's Sound or
// Battery icon that lands on the shield is taken as a press on the icon (`NativeMenuExtraIcon`); a press anywhere else on the bar
// lands on the shield, closes Anode's menu, and the item under it needs a second press (measured on macOS 27.3).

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
        : MenuBarHold(override: SkyLightMenuBarOverride(), record: DefaultsMenuBarHoldRecord())

    /// What MenuBarAgent calls the window it lays over a hidden bar to see the pointer arrive. It stays over the bar while Anode holds
    /// it down (MenuBarAgent still counts the bar as hidden), so a press on an icon lands on it instead.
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
    /// Open menus per display: the Sound menu can open as the Battery one closes, and the bar is let go only when both have.
    private var holders: [CGDirectDisplayID: Int] = [:]

    init(override: MenuBarOverriding, record: MenuBarHoldRecord) {
        self.override = override
        self.record = record
    }

    /// A menu on `display` opened. Returns a token for `end`, or nil when the bar could not be held (nothing to let go then).
    @discardableResult
    func begin(display: CGDirectDisplayID) -> CGDirectDisplayID? {
        if let n = holders[display] { holders[display] = n + 1; return display }
        // Written down first: a crash between the two then lets go of a hold that may not be there, which is harmless.
        record.heldDisplays = Array(Set(record.heldDisplays + [display]))
        guard override.set(true, display: display) else {
            record.heldDisplays = record.heldDisplays.filter { $0 != display }
            return nil
        }
        holders[display] = 1
        noteHolding()
        return display
    }

    /// The menu that `begin` gave the token to closed.
    func end(_ display: CGDirectDisplayID?) {
        guard let display, let n = holders[display] else { return }
        if n > 1 { holders[display] = n - 1; return }
        holders[display] = nil
        noteHolding()
        // Let go at once, even with the pointer still on the bar: MenuBarAgent counts the bar as hidden while it is held (its shield
        // stays over it), and only a bar it shows itself takes the next click on another item. It shows it again at the top edge.
        letGo(display)
    }

    private func letGo(_ display: CGDirectDisplayID) {
        _ = override.set(false, display: display)
        record.heldDisplays = record.heldDisplays.filter { $0 != display }
    }

    /// Anode quits: every bar it holds is let go.
    func endAll() {
        for display in holders.keys { _ = override.set(false, display: display) }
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
