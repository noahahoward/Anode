import AppKit
import PowerKit

// ── The real environment of the fan curve, and the one place it is created ──

/// A timer or observer that can be cancelled.
private final class FanCurveToken: FanCurveCancellable {
    private let onCancel: () -> Void
    private var done = false
    init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() {
        guard !done else { return }
        done = true
        onCancel()
    }
}

/// The real helper, through the app's one shared connection.
private final class LiveFanCurveWire: FanCurveWire {
    private let lock = NSLock()
    private var version: Int?

    var helperVersion: Int? {
        lock.lock(); defer { lock.unlock() }
        return version
    }

    func connect(_ done: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { [self] in
            HelperConnection.shared.connect(for: .fanCurve) { [self] status in
                var ok = false
                var v: Int?
                if case .connected(_, let version) = status { ok = true; v = version }
                self.lock.lock(); self.version = v; self.lock.unlock()
                done(ok)
            }
        }
    }

    func send(_ command: FanCommand, _ done: @escaping (FanReply) -> Void) {
        HelperConnection.shared.sendFromAnyThread(command, done)
    }

    func disconnect() {
        DispatchQueue.main.async { HelperConnection.shared.release(.fanCurve) }
        lock.lock(); version = nil; lock.unlock()
    }
}

/// The curve's loop runs on one utility-priority queue of its own; nothing here exists until the curve is switched on.
final class LiveFanCurveEnvironment: FanCurveEnvironment {

    private let queue = DispatchQueue(label: "dev.anode.fancurve", qos: .utility)
    private let key = DispatchSpecificKey<Bool>()
    let wire: FanCurveWire = LiveFanCurveWire()

    init() { queue.setSpecific(key: key, value: true) }

    var chip: String { FanCurveHost.chipName }

    var helperInstalled: Bool { FanDaemon.isInstalled() }

    func now() -> Date { Date() }
    func readDies() -> [(key: String, value: Double)] { Sensors.dieReadingsNow().map { ($0.key, $0.value) } }
    func fans() -> [FanInfo] { Sensors.fansNow() }

    func pressure() -> FanThermalPressure {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    func run(_ work: @escaping () -> Void) { queue.async(execute: work) }

    func runSync(_ work: () -> Void) {
        if DispatchQueue.getSpecific(key: key) == true { work() } else { queue.sync(execute: work) }
    }

    func schedule(after seconds: TimeInterval, leeway: TimeInterval, _ tick: @escaping () -> Void) -> FanCurveCancellable {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + seconds, leeway: .milliseconds(Int(max(0.1, leeway) * 1000)))
        timer.setEventHandler(handler: tick)
        timer.resume()
        return FanCurveToken { timer.cancel() }
    }

    func observePressure(_ changed: @escaping () -> Void) -> FanCurveCancellable {
        let token = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in changed() }
        return FanCurveToken { NotificationCenter.default.removeObserver(token) }
    }

    func observeSleep(will: @escaping () -> Void, did: @escaping () -> Void) -> FanCurveCancellable {
        let center = NSWorkspace.shared.notificationCenter
        let a = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in will() }
        let b = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in did() }
        return FanCurveToken { center.removeObserver(a); center.removeObserver(b) }
    }

    func notify(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: work) }

    /// The hold's own record. One handle is kept open between looks (the loop's queue is the only writer), and the file
    /// is cut back by `FanHoldTrace` when it grows past its cap. Any failure is silent: the record never gets in the way.
    private var traceHandle: FileHandle?
    private var traceFile: URL?

    private func openTrace() {
        guard let support = AnodeFiles.applicationSupport else { return }
        let dir = support.appendingPathComponent("Anode", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(FanHoldTrace.fileName)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        traceFile = file
        traceHandle = try? FileHandle(forWritingTo: file)
    }

    func trace(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if traceHandle == nil { openTrace() }
        guard let handle = traceHandle else { return }
        do {
            let size = try handle.seekToEnd()
            if size > UInt64(FanHoldTrace.maxBytes), let file = traceFile {
                // Cut back to the newest lines. The handle is write-only, so the file is read and rewritten whole, and
                // opened again.
                try? handle.close()
                traceHandle = nil
                let whole = (try? Data(contentsOf: file)) ?? Data()
                try FanHoldTrace.trimmed(whole).write(to: file, options: .atomic)
                openTrace()
                _ = try traceHandle?.seekToEnd()
            }
            try traceHandle?.write(contentsOf: data)
        } catch {
            try? traceHandle?.close()
            traceHandle = nil
        }
    }

    func appendEvidence(_ line: String) {
        guard let support = AnodeFiles.applicationSupport else { return }
        let dir = support.appendingPathComponent("Anode", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(FanCurveEvidence.fileName)
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }
}

/// The one owner of the curve. There is no controller (no thread, timer, observer or helper traffic) until the curve is
/// switched on, and none again once it is switched off.
final class FanCurveHost {

    static let shared = FanCurveHost(settings: .shared)

    /// The chip's name as the system writes it ("Apple M5 Pro"); empty when it cannot be read.
    static let chipName: String = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }()

    private let settings: Settings
    private let makeEnvironment: () -> FanCurveEnvironment
    private(set) var controller: FanCurveController?

    /// Told on the main thread when the curve's state changes, so the Fans tab can redraw.
    var onStateChange: (() -> Void)?

    init(settings: Settings, makeEnvironment: @escaping () -> FanCurveEnvironment = { LiveFanCurveEnvironment() }) {
        self.settings = settings
        self.makeEnvironment = makeEnvironment
    }

    var state: FanCurveState { controller?.state ?? .off }

    /// At launch: start the curve again if that is what the person chose. Nothing happens when it was off.
    func startIfChosen() {
        guard settings.fanCurveEnabled else { return }
        begin()
    }

    /// The person chose Curve.
    func enable() {
        settings.fanCurveEnabled = true
        begin()
    }

    /// The person chose something else, or turned fan control off: the fans go back to macOS and everything is torn down.
    func disable() {
        settings.fanCurveEnabled = false
        guard let controller else { return }
        self.controller = nil
        controller.stop(releasing: true)
        onStateChange?()
    }

    /// Anode is quitting: the fans go back to macOS and the socket is let go, but the person's choice is kept, so the
    /// curve starts again at the next launch.
    func suspendForQuit() {
        guard let controller else { return }
        self.controller = nil
        controller.stop(releasing: true)
    }

    /// A manual fan write is about to happen. Call before sending it.
    func noteManualWrite() {
        // The person is now using fan control for themselves: it stays on when the curve goes.
        settings.fanCurveStartedFanControl = false
        guard let controller else { return }
        self.controller = nil
        controller.noteManualWrite()
        // A controller parked as unavailable was not active, so it left the setting alone: the person's manual action
        // is the end of the curve either way, or it would come back at the next launch.
        settings.fanCurveEnabled = false
        onStateChange?()
    }

    /// What the curve was waiting for may have happened (the helper was installed or updated, fan control was turned
    /// on): look again. Does nothing unless the curve is chosen and parked as unavailable.
    func retry() {
        guard settings.fanCurveEnabled, let controller, case .unavailable = controller.state else { return }
        controller.start()
    }

    private func begin() {
        guard controller == nil else { return }
        let controller = FanCurveController(settings: settings, env: makeEnvironment())
        controller.onStateChange = { [weak self] in self?.onStateChange?() }
        self.controller = controller
        controller.start()
    }
}
