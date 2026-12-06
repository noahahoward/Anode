import Foundation

// The listener behind both ways in, and the dispatcher that decides what a request is allowed to reach.
//
// The listener only reads a bounded request, hands it to a handler, and writes what comes back. It sleeps in the kernel
// until a request arrives (a dispatch read source on the listening socket): no timer, nothing that wakes the app when
// nobody is asking. Every connection is read on a thread of its own with a deadline for the WHOLE request, so a client
// that sends a byte a second holds one of sixteen places for five seconds and no more.

/// Where the readings and the changes come from. Called from any thread.
public protocol LocalAPIBackend: AnyObject {
    func handle(_ route: LocalAPIRoute, caller: LocalAPIPeer, completion: @escaping (LocalAPIResponse) -> Void)
    /// A change. `stillAllowed` is asked again right before the change is made, wherever that is: the switch may have been
    /// turned off while the request was on its way.
    func handleChange(_ route: LocalAPIRoute, caller: LocalAPIPeer, stillAllowed: @escaping () -> Bool,
                      completion: @escaping (LocalAPIResponse) -> Void)
}

/// What a request may reach, in order: the gate (the web address only), the router, the switch for changes, the backend.
public final class LocalAPIDispatcher {

    public static let changesOffMessage = "Turn on “Let other programs change charge and Keep Awake settings” in Anode’s Beta Features."

    private let backend: LocalAPIBackend
    private let writesAllowed: () -> Bool
    private let gate: LocalAPIGate?
    private let log: ((String) -> Void)?

    /// `log` is told of every refusal made here, before the backend is asked (a page probing the web address, a change while
    /// changes are off, a path that does not exist), with the calling program's name where the system gives it. The backend
    /// logs the changes it makes and the refusals it makes itself.
    public init(backend: LocalAPIBackend, writesAllowed: @escaping () -> Bool, gate: LocalAPIGate?,
                log: ((String) -> Void)? = nil) {
        self.backend = backend
        self.writesAllowed = writesAllowed
        self.gate = gate
        self.log = log
    }

    public func handle(_ r: LocalAPIRequest, from peer: LocalAPIPeer, completion: @escaping (LocalAPIResponse) -> Void) {
        func refuse(_ refusal: LocalAPIResponse) {
            let who = "\(peer.name ?? "unknown")(\(peer.pid.map(String.init) ?? "?"))"
            log?("\(who) \(r.method) \(r.path) → refused: \(refusal.status) \(refusal.errorCode ?? "")")
            completion(refusal)
        }
        if let refusal = gate?.check(r) { return refuse(refusal) }
        switch LocalAPIRouter.route(r) {
        case .failure(let refusal):
            refuse(refusal)
        case .success(let route):
            guard route.isChange else { return backend.handle(route, caller: peer, completion: completion) }
            guard writesAllowed() else {
                return refuse(.failure(status: 403, code: "changes_off", message: Self.changesOffMessage))
            }
            backend.handleChange(route, caller: peer, stillAllowed: writesAllowed, completion: completion)
        }
    }
}

public final class LocalAPIListener {

    public enum Endpoint: Equatable {
        case unix(path: String)
        case loopback(port: UInt16)
    }

    public enum StartResult: Equatable {
        case started
        case failed(String)
    }

    public typealias Handler = (LocalAPIRequest, LocalAPIPeer, @escaping (LocalAPIResponse) -> Void) -> Void

    private let endpoint: Endpoint
    private let handler: Handler
    private let readTimeout: TimeInterval
    private let replyTimeout: TimeInterval
    private let maxConnections: Int

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    /// Signalled by the dispatch source's cancel handler once the listening socket is really closed.
    private var closed: DispatchSemaphore?
    private var madePath: String?
    private var active = 0
    private let acceptQueue = DispatchQueue(label: "dev.anode.localapi.accept", qos: .utility)

    /// The port a loopback listener is on (the one asked for, or the one the system gave for 0); nil until started.
    public private(set) var boundPort: UInt16?

    /// The limits are parameters so a test can reach them without sixteen sockets and fifteen seconds.
    public init(endpoint: Endpoint, readTimeout: TimeInterval = 5, replyTimeout: TimeInterval = LocalAPI.replyTimeout,
                maxConnections: Int = 16, handler: @escaping Handler) {
        self.endpoint = endpoint
        self.readTimeout = readTimeout
        self.replyTimeout = replyTimeout
        self.maxConnections = maxConnections
        self.handler = handler
    }

    deinit { stop() }

    // ── Starting and stopping ───────────────────────────────────────────────

    public func start() -> StartResult {
        lock.lock()
        defer { lock.unlock() }
        guard listenFD < 0 else { return .started }
        let opened: Result<Int32, StartFailure>
        switch endpoint {
        case .unix(let path): opened = openUnix(path)
        case .loopback(let port): opened = openLoopback(port)
        }
        guard case .success(let fd) = opened else {
            if case .failure(let why) = opened { return .failed(why.text) }
            return .failed("could not start")
        }
        // Not blocking: the accept loop reads until nothing is waiting.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        src.setEventHandler { [weak self] in self?.acceptReady(fd) }
        let closedSignal = DispatchSemaphore(value: 0)
        src.setCancelHandler { close(fd); closedSignal.signal() }
        closed = closedSignal
        source = src
        src.resume()
        return .started
    }

    /// Stops listening and removes a socket file this listener made. Requests being answered finish.
    public func stop() {
        lock.lock()
        let src = source, path = madePath, closedSignal = closed
        source = nil
        closed = nil
        madePath = nil
        listenFD = -1
        boundPort = nil
        lock.unlock()
        src?.cancel()
        // Until the socket is really closed the port is still taken: a quick off-then-on would be told it is in use.
        if src != nil { _ = closedSignal?.wait(timeout: .now() + 1) }
        if let path { unlink(path) }
    }

    private struct StartFailure: Error { let text: String }

    private static func why(_ what: String) -> StartFailure { StartFailure(text: "\(what) (\(String(cString: strerror(errno))))") }

    private func openUnix(_ path: String) -> Result<Int32, StartFailure> {
        guard var addr = FanSocketIO.address(path) else {
            return .failure(StartFailure(text: "the path is too long for a socket"))
        }
        var st = stat()
        if lstat(path, &st) == 0 {
            // Never remove what is not ours: only a socket nobody answers on is a leftover.
            guard (st.st_mode & S_IFMT) == S_IFSOCK else {
                return .failure(StartFailure(text: "something that is not a socket is at \(path)"))
            }
            if Self.answers(at: path) { return .failure(StartFailure(text: "another Anode is already using it")) }
            unlink(path)
        }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return .failure(Self.why("could not make a socket")) }
        // Made 0600 from the start: a socket is created with the process's mask, and for the moment between the bind and
        // the chmod it would be open to others.
        let previous = umask(0o177)
        let bound = FanSocketIO.withAddress(&addr) { bind(s, $0, $1) }
        umask(previous)
        guard bound == 0 else { let f = Self.why("could not bind"); close(s); return .failure(f) }
        chmod(path, 0o600)
        guard listen(s, 16) == 0 else { let f = Self.why("could not listen"); close(s); unlink(path); return .failure(f) }
        madePath = path
        return .success(s)
    }

    private func openLoopback(_ port: UInt16) -> Result<Int32, StartFailure> {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return .failure(Self.why("could not make a socket")) }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        // 127.0.0.1 and nothing else: never the Mac's address on the network.
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            let inUse = errno == EADDRINUSE
            let f = inUse ? StartFailure(text: "port \(port) is in use") : Self.why("could not bind")
            close(s)
            return .failure(f)
        }
        guard listen(s, 16) == 0 else { let f = Self.why("could not listen"); close(s); return .failure(f) }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &length) }
        }
        boundPort = UInt16(bigEndian: actual.sin_port)
        return .success(s)
    }

    /// Is something listening at this socket path?
    static func answers(at path: String) -> Bool {
        guard var addr = FanSocketIO.address(path) else { return false }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        FanSocketIO.configure(s, timeout: 1)
        return FanSocketIO.withAddress(&addr) { connect(s, $0, $1) } == 0
    }

    // ── Connections ─────────────────────────────────────────────────────────

    private func acceptReady(_ listening: Int32) {
        while true {
            let c = accept(listening, nil, nil)
            if c < 0 {
                if errno == EINTR { continue }
                return   // EWOULDBLOCK: nothing more is waiting
            }
            admit(c)
        }
    }

    private func admit(_ c: Int32) {
        // An accepted socket can inherit the listener's non-blocking mode on this system; the reads below wait with `poll`.
        _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
        FanSocketIO.configure(c, timeout: readTimeout)
        if case .unix = endpoint {
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == geteuid() else { close(c); return }
        }
        lock.lock()
        let full = active >= maxConnections
        if !full { active += 1 }
        lock.unlock()
        if full {
            _ = FanSocketIO.writeAll(c, LocalAPIHTTP.serialize(.failure(status: 503, code: "busy", message: "Anode is answering other requests; try again.")))
            close(c)
            return
        }
        DispatchQueue.global(qos: .utility).async { [self] in
            serve(c)
            close(c)
            lock.lock()
            active -= 1
            lock.unlock()
        }
    }

    private func peer(of c: Int32) -> LocalAPIPeer {
        guard case .unix = endpoint else { return LocalAPIPeer() }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(c, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return LocalAPIPeer() }
        var name = [CChar](repeating: 0, count: 256)
        let n = proc_name(pid, &name, UInt32(name.count))
        return LocalAPIPeer(pid: pid, name: n > 0 ? String(cString: name) : nil)
    }

    /// One request, one reply, then closed.
    private func serve(_ c: Int32) {
        let deadline = Date().addingTimeInterval(readTimeout)
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            switch LocalAPIHTTP.parse(buffer) {
            case .reject(let refusal):
                _ = FanSocketIO.writeAll(c, LocalAPIHTTP.serialize(refusal))
                return
            case .request(let request):
                respond(to: request, on: c)
                return
            case .needMore:
                break
            }
            // One deadline for the whole request, not for each read: a byte a second must not hold a place for ever.
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return }
            var p = pollfd(fd: c, events: Int16(POLLIN), revents: 0)
            let ready = poll(&p, 1, Int32(min(remaining * 1000, 60_000)))
            if ready == 0 { return }
            if ready < 0 { if errno == EINTR { continue }; return }
            let n = read(c, &chunk, chunk.count)
            if n <= 0 { return }
            buffer.append(chunk, count: n)
        }
    }

    private func respond(to request: LocalAPIRequest, on c: Int32) {
        let box = Reply()
        handler(request, peer(of: c)) { box.set($0) }
        let response = box.wait(replyTimeout)
            ?? .failure(status: 504, code: "timed_out", message: "Anode did not answer in time.")
        _ = FanSocketIO.writeAll(c, LocalAPIHTTP.serialize(response))
    }

    /// The reply, set once by whoever gets there first: the handler's, or the timeout's.
    private final class Reply {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var value: LocalAPIResponse?

        func set(_ r: LocalAPIResponse) {
            lock.lock()
            let first = value == nil
            if first { value = r }
            lock.unlock()
            if first { done.signal() }
        }

        func wait(_ seconds: TimeInterval) -> LocalAPIResponse? {
            _ = done.wait(timeout: .now() + seconds)
            lock.lock(); defer { lock.unlock() }
            return value
        }
    }
}
