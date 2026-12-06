import XCTest
@testable import PowerKit

/// The listener and the dispatcher over real sockets: a round trip, every limit, a stale socket, a live one, a path that is
/// too long, and what the dispatcher lets through. Socket paths are short ones in /tmp (a path in the temporary folder does
/// not fit `sun_path`); the web address is tested on a port the system gives, never 48620.
final class LocalAPIServerTests: XCTestCase {

    private var listeners: [LocalAPIListener] = []
    private var paths: [String] = []

    override func tearDown() {
        listeners.forEach { $0.stop() }
        listeners = []
        paths.forEach { unlink($0) }
        paths = []
        super.tearDown()
    }

    // ── Helpers ─────────────────────────────────────────────────────────────

    private func shortPath() -> String {
        let p = "/tmp/anode-api-test-\(UUID().uuidString.prefix(8)).sock"
        paths.append(p)
        return p
    }

    private func make(_ endpoint: LocalAPIListener.Endpoint, readTimeout: TimeInterval = 5, replyTimeout: TimeInterval = 5,
                      maxConnections: Int = 16, handler: @escaping LocalAPIListener.Handler) -> LocalAPIListener {
        let l = LocalAPIListener(endpoint: endpoint, readTimeout: readTimeout, replyTimeout: replyTimeout,
                                 maxConnections: maxConnections, handler: handler)
        listeners.append(l)
        return l
    }

    private let ok: LocalAPIListener.Handler = { _, _, done in done(.json(["ok": true])) }

    private func connectUnix(_ path: String) -> Int32 {
        var addr = FanSocketIO.address(path)!
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = FanSocketIO.withAddress(&addr) { connect(s, $0, $1) }
        FanSocketIO.configure(s, timeout: 5)
        return s
    }

    private func connectTCP(_ port: UInt16) -> Int32 {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)
        // A connection to the loopback address can be refused for a moment on a busy Mac; the listener is there, so try again.
        var s = socket(AF_INET, SOCK_STREAM, 0)
        for attempt in 0..<5 {
            let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if rc == 0 { break }
            let why = String(cString: strerror(errno))
            if attempt == 4 { XCTFail("could not connect to 127.0.0.1:\(port): \(why)") }
            close(s)
            Thread.sleep(forTimeInterval: 0.1)
            s = socket(AF_INET, SOCK_STREAM, 0)
        }
        FanSocketIO.configure(s, timeout: 5)
        return s
    }

    /// Everything the other end sends until it closes (or `timeout`).
    private func readAll(_ fd: Int32, timeout: TimeInterval = 5) -> Data {
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeout)
        while deadline.timeIntervalSinceNow > 0 {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, Int32(max(1, deadline.timeIntervalSinceNow * 1000))) <= 0 { break }
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            out.append(chunk, count: n)
        }
        return out
    }

    private func statusOf(_ data: Data) -> Int? {
        guard let text = String(data: data, encoding: .utf8), let line = text.components(separatedBy: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        return parts.count >= 2 ? Int(parts[1]) : nil
    }

    private func get(_ path: String, at socket: String) -> Result<LocalAPIClient.Reply, LocalAPIClient.Failure> {
        LocalAPIClient.send(method: "GET", path: path, body: nil, socketPath: socket, timeout: 5)
    }

    // ── The listener ────────────────────────────────────────────────────────

    func testRoundTripOverTheSocket() throws {
        let path = shortPath()
        XCTAssertEqual(make(.unix(path: path), handler: ok).start(), .started)
        let reply = try get("/v1", at: path).get()
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: reply.body) as? [String: Bool])?["ok"], true)
    }

    func testTheHandlerSeesTheRequestAndThePeer() throws {
        let path = shortPath()
        let seen = expectation(description: "handler")
        var got: (LocalAPIRequest, LocalAPIPeer)?
        _ = make(.unix(path: path)) { r, p, done in got = (r, p); seen.fulfill(); done(.json([:])) }.start()
        _ = try LocalAPIClient.send(method: "PUT", path: "/v1/x?a=1", body: Data("{}".utf8), socketPath: path).get()
        wait(for: [seen], timeout: 5)
        XCTAssertEqual(got?.0.method, "PUT")
        XCTAssertEqual(got?.0.path, "/v1/x")
        XCTAssertEqual(got?.0.query, ["a": "1"])
        XCTAssertEqual(got?.1.pid, getpid(), "the peer is this test's own process")
        XCTAssertNotNil(got?.1.name)
    }

    func testTheSocketFileIsMode0600AndStopRemovesIt() throws {
        let path = shortPath()
        let l = make(.unix(path: path), handler: ok)
        XCTAssertEqual(l.start(), .started)
        let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600)
        l.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testNothingListeningIsNotRunning() {
        XCTAssertEqual(get("/v1", at: shortPath()), .failure(.notRunning))
    }

    func testAnExtraConnectionBeyondTheLimitGets503() throws {
        let path = shortPath()
        let hold = DispatchSemaphore(value: 0)
        let entered = expectation(description: "two in the handler")
        entered.expectedFulfillmentCount = 2
        // Only the first two are held: the requests made after the places are given back must be answered at once.
        let seen = NSLock()
        var count = 0
        _ = make(.unix(path: path), maxConnections: 2) { _, _, done in
            seen.lock(); count += 1; let mine = count; seen.unlock()
            if mine <= 2 { entered.fulfill(); hold.wait() }
            done(.json([:]))
        }.start()
        let request = "GET /v1 HTTP/1.1\r\nHost: x\r\n\r\n"
        let a = connectUnix(path), b = connectUnix(path)
        _ = FanSocketIO.writeAll(a, Data(request.utf8)); _ = FanSocketIO.writeAll(b, Data(request.utf8))
        wait(for: [entered], timeout: 5)
        let refused = try get("/v1", at: path).get()
        XCTAssertEqual(refused.status, 503)
        hold.signal(); hold.signal()
        XCTAssertEqual(statusOf(readAll(a)), 200)
        XCTAssertEqual(statusOf(readAll(b)), 200)
        close(a); close(b)
        // The places are given back when the server has closed its end, a moment after the client's reads end.
        var back = false
        for _ in 0..<40 where !back {
            back = (try? get("/v1", at: path).get().status) == 200
            if !back { Thread.sleep(forTimeInterval: 0.05) }
        }
        XCTAssertTrue(back, "places come back")
    }

    func testAClientThatSaysNothingIsClosedAndTheNextOneIsServed() throws {
        let path = shortPath()
        _ = make(.unix(path: path), readTimeout: 0.5, handler: ok).start()
        let quiet = connectUnix(path)
        let started = Date()
        let data = readAll(quiet, timeout: 4)
        XCTAssertTrue(data.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        close(quiet)
        XCTAssertEqual(try get("/v1", at: path).get().status, 200)
    }

    func testABytePerHalfSecondDoesNotHoldAPlaceForever() throws {
        let path = shortPath()
        _ = make(.unix(path: path), readTimeout: 1, handler: ok).start()
        let slow = connectUnix(path)
        let started = Date()
        for byte in Array("GET /v1 HTTP/1.1\r\n".utf8) {
            if write(slow, [byte], 1) != 1 { break }
            Thread.sleep(forTimeInterval: 0.3)
            if Date().timeIntervalSince(started) > 3 { break }
        }
        let reply = readAll(slow, timeout: 2)
        XCTAssertNotEqual(statusOf(reply), 200, "a request that took longer than the deadline is not answered")
        close(slow)
    }

    func testOversizedAndGarbageRequestsAreRefusedAndTheNextIsStillServed() throws {
        let path = shortPath()
        _ = make(.unix(path: path), handler: ok).start()
        let big = connectUnix(path)
        // Just over the limit, so everything sent has been read when the server answers and closes (a close with bytes unread
        // can reset the connection before the client reads the 431).
        _ = FanSocketIO.writeAll(big, Data(("GET /v1 HTTP/1.1\r\nX: " + String(repeating: "a", count: 17_000)).utf8))
        XCTAssertEqual(statusOf(readAll(big)), 431)
        close(big)
        let junk = connectUnix(path)
        _ = FanSocketIO.writeAll(junk, Data((0..<400).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 200) }) + Data("\r\n\r\n".utf8))
        XCTAssertEqual(statusOf(readAll(junk)), 400)
        close(junk)
        XCTAssertEqual(try get("/v1", at: path).get().status, 200)
    }

    func testAHandlerThatNeverAnswersGets504() throws {
        let path = shortPath()
        _ = make(.unix(path: path), replyTimeout: 0.3) { _, _, _ in }.start()
        XCTAssertEqual(try get("/v1", at: path).get().status, 504)
    }

    func testAStaleSocketFileIsReplaced() throws {
        let path = shortPath()
        // A socket file with nobody behind it, as a crash leaves.
        var addr = FanSocketIO.address(path)!
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertEqual(FanSocketIO.withAddress(&addr) { Darwin.bind(s, $0, $1) }, 0)
        close(s)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(make(.unix(path: path), handler: ok).start(), .started)
        XCTAssertEqual(try get("/v1", at: path).get().status, 200)
    }

    func testALiveSocketIsNeverTakenOver() throws {
        let path = shortPath()
        let first = make(.unix(path: path), handler: ok)
        XCTAssertEqual(first.start(), .started)
        let second = make(.unix(path: path), handler: { _, _, done in done(.json(["second": true])) })
        XCTAssertEqual(second.start(), .failed("another Anode is already using it"))
        let body = try get("/v1", at: path).get().body
        XCTAssertEqual((try JSONSerialization.jsonObject(with: body) as? [String: Bool])?["ok"], true, "the first still answers")
        second.stop()
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "a listener that never started removes nothing")
    }

    func testAFileThatIsNotASocketIsLeftAlone() throws {
        let path = shortPath()
        FileManager.default.createFile(atPath: path, contents: Data("mine".utf8))
        if case .failed = make(.unix(path: path), handler: ok).start() {} else { XCTFail("started over a regular file") }
        XCTAssertEqual(try String(contentsOfFile: path), "mine")
    }

    func testAPathTooLongForASocketIsReportedAndMakesNoFile() {
        let path = "/tmp/" + String(repeating: "x", count: 120)
        let result = make(.unix(path: path), handler: ok).start()
        XCTAssertEqual(result, .failed("the path is too long for a socket"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testALoopbackPortAlreadyTakenIsReported() throws {
        let first = make(.loopback(port: 0), handler: ok)
        XCTAssertEqual(first.start(), .started)
        let port = try XCTUnwrap(first.boundPort)
        XCTAssertNotEqual(port, LocalAPI.webPort)
        let second = make(.loopback(port: port), handler: ok)
        XCTAssertEqual(second.start(), .failed("port \(port) is in use"))
    }

    func testTheLoopbackListenerAnswersOverTCP() throws {
        let l = make(.loopback(port: 0), handler: ok)
        XCTAssertEqual(l.start(), .started)
        let fd = connectTCP(try XCTUnwrap(l.boundPort))
        defer { close(fd) }
        let reply = try LocalAPIClient.exchange(fd: fd, method: "GET", path: "/v1", headers: ["Host": "127.0.0.1"], body: nil, timeout: 5).get()
        XCTAssertEqual(reply.status, 200)
    }

    // ── The dispatcher ──────────────────────────────────────────────────────

    private final class FakeBackend: LocalAPIBackend {
        var reads: [LocalAPIRoute] = []
        var changes: [LocalAPIRoute] = []
        var stillAllowed: (() -> Bool)?
        func handle(_ route: LocalAPIRoute, caller: LocalAPIPeer, completion: @escaping (LocalAPIResponse) -> Void) {
            reads.append(route); completion(.json(["read": true]))
        }
        func handleChange(_ route: LocalAPIRoute, caller: LocalAPIPeer, stillAllowed: @escaping () -> Bool,
                          completion: @escaping (LocalAPIResponse) -> Void) {
            changes.append(route); self.stillAllowed = stillAllowed; completion(.json(["changed": true]))
        }
    }

    private func dispatch(_ d: LocalAPIDispatcher, _ r: LocalAPIRequest) -> LocalAPIResponse {
        var out: LocalAPIResponse?
        d.handle(r, from: LocalAPIPeer()) { out = $0 }
        return out!
    }

    private func put(_ path: String, _ body: String) -> LocalAPIRequest {
        LocalAPIRequest(method: "PUT", path: path, body: Data(body.utf8))
    }

    func testAGateRefusalNeverReachesTheBackend() {
        let backend = FakeBackend()
        let gate = LocalAPIGate(port: 48620, key: { "k" })
        let d = LocalAPIDispatcher(backend: backend, writesAllowed: { true }, gate: gate)
        XCTAssertEqual(dispatch(d, LocalAPIRequest(method: "GET", path: "/v1/status")).status, 403)
        XCTAssertTrue(backend.reads.isEmpty && backend.changes.isEmpty)
    }

    func testAChangeWithTheSwitchOffIs403AndTheBackendIsNotCalled() {
        let backend = FakeBackend()
        let d = LocalAPIDispatcher(backend: backend, writesAllowed: { false }, gate: nil)
        let r = dispatch(d, put("/v1/charge/limit", #"{"percent":80}"#))
        XCTAssertEqual(r.status, 403)
        XCTAssertTrue(String(data: r.body, encoding: .utf8)?.contains("changes_off") == true)
        XCTAssertTrue(backend.changes.isEmpty)
    }

    func testReadsAreServedWithTheSwitchOff() {
        let backend = FakeBackend()
        let d = LocalAPIDispatcher(backend: backend, writesAllowed: { false }, gate: nil)
        XCTAssertEqual(dispatch(d, LocalAPIRequest(method: "GET", path: "/v1/battery")).status, 200)
        XCTAssertEqual(backend.reads, [.battery])
    }

    func testAnAllowedChangeReachesTheBackendWithALiveSwitch() {
        let backend = FakeBackend()
        var allowed = true
        let d = LocalAPIDispatcher(backend: backend, writesAllowed: { allowed }, gate: nil)
        XCTAssertEqual(dispatch(d, put("/v1/charge/limit", #"{"percent":80}"#)).status, 200)
        XCTAssertEqual(backend.changes, [.setChargeLimit(percent: 80)])
        XCTAssertEqual(backend.stillAllowed?(), true)
        allowed = false
        XCTAssertEqual(backend.stillAllowed?(), false, "the backend asks the switch again, not a copy of its answer")
    }

    func testRefusalsMadeBeforeTheBackendAreLoggedWithTheCallersName() {
        var lines: [String] = []
        let backend = FakeBackend()
        let off = LocalAPIDispatcher(backend: backend, writesAllowed: { false }, gate: nil, log: { lines.append($0) })
        let caller = LocalAPIPeer(pid: 77, name: "curl")
        off.handle(put("/v1/charge/limit", #"{"percent":80}"#), from: caller) { _ in }
        off.handle(LocalAPIRequest(method: "GET", path: "/v1/nope"), from: caller) { _ in }
        let gated = LocalAPIDispatcher(backend: backend, writesAllowed: { true },
                                       gate: LocalAPIGate(port: 48620, key: { "k" }), log: { lines.append($0) })
        gated.handle(LocalAPIRequest(method: "GET", path: "/v1/status", headers: ["origin": "https://evil.example"]),
                     from: LocalAPIPeer()) { _ in }
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains("curl(77)") && lines[0].contains("PUT /v1/charge/limit") && lines[0].contains("changes_off"), lines[0])
        XCTAssertTrue(lines[1].contains("404") && lines[1].contains("not_found"), lines[1])
        XCTAssertTrue(lines[2].contains("unknown(?)") && lines[2].contains("origin_refused"), lines[2])
        XCTAssertTrue(backend.reads.isEmpty && backend.changes.isEmpty)
    }

    func testAnAnsweredRequestIsNotLoggedAsARefusal() {
        var lines: [String] = []
        let d = LocalAPIDispatcher(backend: FakeBackend(), writesAllowed: { true }, gate: nil, log: { lines.append($0) })
        d.handle(LocalAPIRequest(method: "GET", path: "/v1/battery"), from: LocalAPIPeer()) { _ in }
        XCTAssertTrue(lines.isEmpty)
    }

    func testAnUnknownPathIs404AllTheWayThroughTheStack() throws {
        let path = shortPath()
        let d = LocalAPIDispatcher(backend: FakeBackend(), writesAllowed: { false }, gate: nil)
        _ = make(.unix(path: path)) { r, p, done in d.handle(r, from: p, completion: done) }.start()
        XCTAssertEqual(try get("/v1/nope", at: path).get().status, 404)
        XCTAssertEqual(try get("/v1/battery", at: path).get().status, 200)
    }

    func testTheWebAddressRefusesAPageAndAcceptsTheKey() throws {
        let d = LocalAPIDispatcher(backend: FakeBackend(), writesAllowed: { false },
                                   gate: LocalAPIGate(port: 48620, key: { "secret" }))
        let l = make(.loopback(port: 0)) { r, p, done in d.handle(r, from: p, completion: done) }
        XCTAssertEqual(l.start(), .started)
        let port = try XCTUnwrap(l.boundPort)
        func status(_ headers: [String: String]) throws -> Int {
            let fd = connectTCP(port)
            defer { close(fd) }
            return try LocalAPIClient.exchange(fd: fd, method: "GET", path: "/v1/battery", headers: headers, body: nil, timeout: 5).get().status
        }
        let good = ["Host": "127.0.0.1:48620", "Authorization": "Bearer secret"]
        XCTAssertEqual(try status(good), 200)
        XCTAssertEqual(try status(good.merging(["Origin": "https://evil.example"]) { $1 }), 403)
        XCTAssertEqual(try status(["Host": "127.0.0.1:48620"]), 401)
        XCTAssertEqual(try status(["Host": "evil.example", "Authorization": "Bearer secret"]), 403)
    }
}
