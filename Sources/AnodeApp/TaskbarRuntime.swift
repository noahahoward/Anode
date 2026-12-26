import AppKit
import PowerKit

/// What the runtime starts and stops: the bar itself, its watcher and its menus. A protocol so the lifecycle (what is done to
/// the Dock, and when) is tested without any of it.
protocol TaskbarSurface: AnyObject {
    func start()
    func stop()
    /// Settings that change what is drawn (alignment, hidden apps) changed.
    func refresh()
    /// The strip along each edge of the main screen that windows are kept clear of.
    var reservedInsets: ScreenInsets { get }
}

/// The taskbar's lifecycle: hide the Dock and show the bar while the setting is on, put the Dock back when it goes off or
/// Anode quits, and undo what a run that never quit left behind.
final class TaskbarRuntime {
    static var current: TaskbarRuntime?
    /// The quit that is coming is the updater relaunching Anode: the Dock stays as it is, and the next launch carries on.
    static var updateRelaunchInProgress = false

    /// The height of the strip the bar covers along the main screen's bottom edge while it is on, else 0: the real Dock is
    /// hidden then, so nothing else reserves it and Anode's own window placement does.
    static var reservedInsets: ScreenInsets {
        guard let runtime = current, runtime.isRunning else { return .zero }
        return runtime.surface.reservedInsets
    }

    static var reservedBottomHeight: CGFloat { reservedInsets.bottom }

    private let settings: Settings
    private let state: TaskbarDockState
    private let surface: TaskbarSurface
    private let accessibility: () -> Bool
    private let watchdog: TaskbarWatchdogging?
    private var tokens: [AnyObject] = []
    private var retryTimer: Timer?
    private var autohideTimer: Timer?
    private(set) var isRunning = false

    init(settings: Settings, state: TaskbarDockState, surface: TaskbarSurface,
         watchdog: TaskbarWatchdogging? = nil,
         accessibility: @escaping () -> Bool = { AccessibilityAccess.isTrusted }) {
        self.settings = settings
        self.watchdog = watchdog
        self.state = state
        self.surface = surface
        self.accessibility = accessibility
    }

    /// The runtime over the real Dock. Nil in the sandboxed test copy: it never reads or writes this Mac's Dock.
    static func live(settings: Settings, sandboxed: Bool = AppSandbox.isOn, previews: @escaping () -> DockPreviews?) -> TaskbarRuntime? {
        guard !sandboxed else { return nil }
        let state = TaskbarDockState(settings: LiveDockSettings(), records: DefaultsTaskbarRecords())
        return TaskbarRuntime(settings: settings, state: state, surface: TaskbarLiveSurface(settings: settings, previews: previews),
                              watchdog: LiveTaskbarWatchdog())
    }

    /// Uninstall: put the Dock back if a run left it pinned. Nothing recorded, nothing touched.
    static func restoreForUninstall(state: TaskbarDockState = TaskbarDockState(settings: LiveDockSettings(),
                                                                              records: DefaultsTaskbarRecords())) {
        if state.isApplied { state.disable() }
    }

    func launch() {
        state.recover(settingIsOn: settings.taskbarEnabled)
        tokens = [settings.observe(Settings.Key.taskbarEnabled) { [weak self] in self?.apply() },
                  settings.observe(Settings.Key.taskbarAppsAlignment) { [weak self] in self?.surface.refresh() },
                  settings.observe(Settings.Key.taskbarStyle) { [weak self] in self?.surface.refresh() },
                  settings.observe(Settings.Key.taskbarSize) { [weak self] in self?.surface.refresh() },
                  settings.observe(Settings.Key.taskbarKeepWindowsAbove) { [weak self] in self?.surface.refresh() },
                  settings.observe(Settings.Key.taskbarHiddenApps) { [weak self] in self?.surface.refresh() }]
        apply()
    }

    /// Follow the setting. With it on but no Accessibility yet, the Dock is left alone (the bar could not read the Dock) and it is
    /// tried again every two seconds, so a grant works without a relaunch.
    func apply() {
        retryTimer?.invalidate()
        retryTimer = nil
        if settings.taskbarEnabled {
            guard accessibility() else {
                retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.apply() }
                return
            }
            state.enable()
            // The record is written by now: from here an Anode that ends without quitting has its Dock put back.
            watchdog?.start()
            surface.start()
            isRunning = true
            watchPersonsDockChoice()
        } else {
            autohideTimer?.invalidate(); autohideTimer = nil
            surface.stop()
            isRunning = false
            if state.isApplied { state.disable() }
            watchdog?.stop()
        }
    }

    /// Nothing tells Anode when the person turns the Dock's auto-hide on or off, so it looks every few seconds while the taskbar
    /// is on (two preference reads) and keeps the real Dock hidden with the person's new choice in the record.
    private func watchPersonsDockChoice() {
        autohideTimer?.invalidate()
        autohideTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.keepDockHidden() }
        autohideTimer?.tolerance = 1.5
    }

    /// One look: the person's change of auto-hide is kept in the record; no record at all while the taskbar is on means something
    /// put the real Dock back under this run (an earlier Anode's watchdog, a crash's recovery), so it is hidden again.
    func keepDockHidden() {
        if state.isApplied { state.reconcile() } else { state.enable() }
    }

    func shutdown() {
        autohideTimer?.invalidate(); autohideTimer = nil
        retryTimer?.invalidate()
        retryTimer = nil
        surface.stop()
        isRunning = false
        state.shutdown(forUpdate: Self.updateRelaunchInProgress)
        // A quit has put the Dock back, and an update relaunch leaves it pinned for the next launch to carry on: either way
        // this end is Anode's own and the watchdog must not act on it.
        watchdog?.stop()
    }
}
