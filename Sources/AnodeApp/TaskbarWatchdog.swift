import AppKit
import Darwin
import Foundation
import PowerKit

/// The taskbar's watchdog: a child of Anode that puts the person's own Dock settings back at once if Anode ends without
/// quitting (a crash, a force quit, a kill).
///
/// While the bar is on the Dock is pinned small under it. A quit puts it back, and the next launch undoes a pin an Anode that
/// did not quit left behind (`TaskbarDockState.recover`), but until Anode is opened again the Dock would stay pinned small
/// with no bar over it. So while the bar is on, Anode starts itself again with `--taskbar-watchdog <its pid>`. That process
/// does nothing and costs nothing until Anode's pid exits (it sleeps in the kernel, it does not poll). Then, if the record
/// of the person's own settings is still there, it puts them back, restarts the Dock and exits.
///
/// An Anode that ends and is started again at once (a rebuild, a crash the launcher answers, an update that was killed) is not an
/// end: the watchdog waits a few seconds for the next Anode and, when one is there, leaves the Dock and the record to it. Putting
/// the Dock back under a new Anode that had already found the record left the real Dock showing over the replica, with nothing
/// left to hide it again.
///
/// An end that Anode chose is Anode's job: a quit has put the Dock back already, and an update relaunch leaves the Dock
/// pinned on purpose, so Anode ends the watchdog first with `stopSignal` and it exits without touching anything. SIGTERM is
/// ignored, as the charge watchdog does: whatever sends it to everything called AnodeApp ends Anode without a quit, which is
/// exactly when this has to stay.
protocol TaskbarWatchdogging: AnyObject {
    /// True only when a watchdog is running after the call (one running already counts).
    @discardableResult func start() -> Bool
    /// Ends it without restoring anything. Does nothing when none runs.
    func stop()
}

final class LiveTaskbarWatchdog: TaskbarWatchdogging {
    private let launch: (_ arguments: [String]) throws -> WatchdogProcess
    private let signal: (_ pid: pid_t, _ signal: Int32) -> Void
    private var process: WatchdogProcess?

    init(launch: @escaping (_ arguments: [String]) throws -> WatchdogProcess = LiveUltraWatchdog.launchThisProgram,
         signal: @escaping (_ pid: pid_t, _ signal: Int32) -> Void = { _ = kill($0, $1) }) {
        self.launch = launch
        self.signal = signal
    }

    @discardableResult
    func start() -> Bool {
        if let process, process.isRunning { return true }
        process = nil
        do {
            let child = try launch(TaskbarWatchdog.arguments(parent: getpid()))
            guard child.isRunning else {
                FeatureLog.append("taskbar.log", "watchdog: it ended as soon as it was started")
                return false
            }
            process = child
            return true
        } catch {
            FeatureLog.append("taskbar.log", "watchdog: could not start (\(error.localizedDescription))")
            return false
        }
    }

    func stop() {
        guard let child = process else { return }
        process = nil
        if child.isRunning { signal(child.pid, TaskbarWatchdog.stopSignal) }
    }
}

enum TaskbarWatchdog {
    static let argument = "--taskbar-watchdog"
    /// How Anode ends its watchdog: the default action of this signal ends the process with nothing restored.
    static let stopSignal = SIGUSR1

    static func arguments(parent: pid_t) -> [String] { [argument, String(parent)] }

    /// `["Anode", "--taskbar-watchdog", "123"]` is 123; anything else is nil. 0 and 1 have no end to wait for.
    static func parse(_ arguments: [String]) -> pid_t? {
        guard arguments.count == 3, arguments[1] == argument, let parent = pid_t(arguments[2]), parent > 1 else { return nil }
        return parent
    }

    /// How long the watchdog waits for a next Anode before it puts the Dock back, and how often it looks.
    static let handoverWait: TimeInterval = 8
    static let handoverLook: TimeInterval = 0.25

    /// What the watchdog does once Anode has ended: the same as an uninstall does, put back whatever is still recorded, unless
    /// another Anode takes over within `wait` (it has found the record and carries on). Nothing recorded, nothing touched.
    /// Returns true when it put the Dock back.
    @discardableResult
    static func afterAnodeEnded(state: TaskbarDockState, successorRunning: () -> Bool = { false },
                                wait: TimeInterval = 0, look: TimeInterval = handoverLook,
                                pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> Bool {
        guard state.isApplied else { return false }
        var waited: TimeInterval = 0
        while true {
            if successorRunning() { return false }
            if waited >= wait { break }
            pause(look)
            waited += look
        }
        state.disable()
        return true
    }

    /// Another Anode (not the one that ended) is running.
    static func anotherAnodeIsRunning(ended parent: pid_t) -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != parent && $0.processIdentifier != getpid() && !$0.isTerminated }
    }

    /// Among the first things the program does. Returns at once unless the flag is there; with it, never returns.
    static func runIfRequested(_ arguments: [String]) {
        guard arguments.contains(argument) else { return }
        guard let parent = parse(arguments) else { exit(2) }
        _ = setsid()
        signal(stopSignal, SIG_DFL)
        signal(SIGTERM, SIG_IGN)
        var unblock = sigset_t()
        sigemptyset(&unblock)
        sigaddset(&unblock, stopSignal)
        sigprocmask(SIG_UNBLOCK, &unblock, nil)

        switch UltraWatchdog.waitForExit(of: parent, timeout: nil, confirm: {
            !UltraWatchdog.parentHasEnded(given: parent, current: getppid())
        }) {
        case .exited:
            let state = TaskbarDockState(settings: LiveDockSettings(), records: DefaultsTaskbarRecords())
            let restored = afterAnodeEnded(state: state, successorRunning: { anotherAnodeIsRunning(ended: parent) },
                                           wait: handoverWait)
            if restored {
                FeatureLog.append("taskbar.log", "watchdog: Anode ended without quitting, the Dock was put back")
                // The restart is a command started without waiting for it; give it the moment it takes before this ends.
                Thread.sleep(forTimeInterval: 2)
            }
            exit(0)
        case .timedOut, .failed:
            exit(1)
        }
    }
}
