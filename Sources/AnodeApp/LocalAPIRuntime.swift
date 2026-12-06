import Foundation
import PowerKit

// The local API's two ways in, owned in one place.
//
// The socket is always on while Anode runs: only this user's own programs can open it. The web address (127.0.0.1) is off until
// the person turns it on, and follows that switch as it changes. The ./test.sh --full copy of Anode (`AppSandbox`) runs beside
// the person's own and shares their Application Support folder, so it starts neither: a second Anode must never take the
// socket, the port or the key of the first.
//
// Nothing here wakes the app: the listeners sleep in the kernel until a request arrives.

final class LocalAPIRuntime {

    /// The running one, for the Beta Features section to read.
    static weak var current: LocalAPIRuntime?

    enum Status: Equatable {
        case off
        case running
        case failed(String)
    }

    static func shouldRun(sandboxed: Bool) -> Bool { !sandboxed }

    private let settings: Settings
    private let support: String
    private let sandboxed: Bool
    private let webPort: UInt16
    private let log: (String) -> Void
    private let socketDispatcher: LocalAPIDispatcher
    private let backend: LocalAPIBackend

    private var socket: LocalAPIListener?
    private var web: LocalAPIListener?
    /// Read by the web handler on connection threads and set on the main thread: always through `webDispatcher`.
    private var _webDispatcher: LocalAPIDispatcher?
    private let dispatcherLock = NSLock()
    private var webDispatcher: LocalAPIDispatcher? {
        get { dispatcherLock.lock(); defer { dispatcherLock.unlock() }; return _webDispatcher }
        set { dispatcherLock.lock(); _webDispatcher = newValue; dispatcherLock.unlock() }
    }
    private var token: AnyObject?

    private(set) var socketStatus: Status = .off
    private(set) var webStatus: Status = .off
    /// Called on the main thread when either status changes.
    var onChange: (() -> Void)?

    /// `webPort` is the port a test gives; the app always uses `LocalAPI.webPort`.
    init(backend: LocalAPIBackend, settings: Settings, support: String, sandboxed: Bool = AppSandbox.isOn,
         webPort: UInt16 = LocalAPI.webPort, log: @escaping (String) -> Void) {
        self.backend = backend
        self.settings = settings
        self.support = support
        self.sandboxed = sandboxed
        self.webPort = webPort
        self.log = log
        self.socketDispatcher = LocalAPIDispatcher(backend: backend, writesAllowed: { settings.localAPIChangesAllowed }, gate: nil, log: log)
    }

    deinit { stop() }

    /// The address a developer is given, and the port it is actually on (a test may have asked for another).
    var webAddress: String { "http://127.0.0.1:\(web?.boundPort ?? webPort)" }

    /// The key the web address wants, if it has been made.
    var webKey: String? { LocalAPIKey.load(support: support) }

    func start() {
        guard Self.shouldRun(sandboxed: sandboxed), socket == nil else { return }
        let listener = LocalAPIListener(endpoint: .unix(path: LocalAPI.socketPath(support: support))) { [weak self] request, peer, done in
            guard let self else { return done(.failure(status: 503, code: "stopping", message: "Anode is quitting.")) }
            self.socketDispatcher.handle(request, from: peer, completion: done)
        }
        switch listener.start() {
        case .started:
            socket = listener
            socketStatus = .running
        case .failed(let why):
            socketStatus = .failed(why)
            log("socket not started: \(why)")
        }
        token = settings.observe(Settings.Key.localAPIWebEnabled) { [weak self] in self?.applyWeb() }
        applyWeb()
        onChange?()
    }

    func stop() {
        socket?.stop()
        socket = nil
        web?.stop()
        web = nil
        webDispatcher = nil
        token = nil
        socketStatus = .off
        webStatus = .off
    }

    /// "New Key": the old one stops working at once (the gate reads the file on every request). nil if none could be made.
    @discardableResult
    func replaceKey() -> String? {
        let key = LocalAPIKey.replace(support: support)
        log(key == nil ? "new key could not be made" : "new key made")
        onChange?()
        return key
    }

    private func applyWeb() {
        guard Self.shouldRun(sandboxed: sandboxed) else { return }
        if settings.localAPIWebEnabled {
            guard web == nil else { return }
            guard LocalAPIKey.loadOrCreate(support: support) != nil else {
                webStatus = .failed("the key could not be made")
                log("web address not started: no key")
                return onChange?() ?? ()
            }
            let listener = LocalAPIListener(endpoint: .loopback(port: webPort)) { [weak self] request, peer, done in
                guard let d = self?.webDispatcher else { return done(.failure(status: 503, code: "stopping", message: "Anode is quitting.")) }
                d.handle(request, from: peer, completion: done)
            }
            switch listener.start() {
            case .started:
                let port = listener.boundPort ?? webPort
                let support = self.support
                webDispatcher = LocalAPIDispatcher(backend: backend, writesAllowed: { [settings] in settings.localAPIChangesAllowed },
                                                   gate: LocalAPIGate(port: port, key: { LocalAPIKey.load(support: support) }), log: log)
                web = listener
                webStatus = .running
                log("web address on at 127.0.0.1:\(port)")
            case .failed(let why):
                webStatus = .failed(why)
                log("web address not started: \(why)")
            }
        } else {
            web?.stop()
            web = nil
            webDispatcher = nil
            if webStatus != .off { log("web address off") }
            webStatus = .off
        }
        onChange?()
    }
}
