import XCTest
@testable import AnodeApp
@testable import PowerKit

/// The runtime over real sockets: the sandbox copy opens nothing, the socket answers whatever the switches say, the web
/// address follows its switch and refuses what a page could send, and a taken port is reported without taking the socket down.
final class LocalAPIRuntimeTests: XCTestCase {

    private final class FakeBackend: LocalAPIBackend {
        var changes: [LocalAPIRoute] = []
        func handle(_ route: LocalAPIRoute, caller: LocalAPIPeer, completion: @escaping (LocalAPIResponse) -> Void) {
            completion(.json(["route": "\(route)"]))
        }
        func handleChange(_ route: LocalAPIRoute, caller: LocalAPIPeer, stillAllowed: @escaping () -> Bool,
                          completion: @escaping (LocalAPIResponse) -> Void) {
            changes.append(route); completion(.json(["result": "done"]))
        }
    }

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: Settings!
    private var backend: FakeBackend!
    private var support: String!
    private var runtimes: [LocalAPIRuntime] = []
    private var blockers: [LocalAPIListener] = []

    override func setUpWithError() throws {
        (defaults, suiteName) = try TestDefaults.make(owner: "LocalAPIRuntime", test: name)
        settings = Settings(defaults: defaults)
        backend = FakeBackend()
        // Short, because a socket path has to fit `sun_path`.
        support = "/tmp/anode-rt-\(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        runtimes.forEach { $0.stop() }
        blockers.forEach { $0.stop() }
        try? FileManager.default.removeItem(atPath: support)
        TestDefaults.destroy(defaults, suiteName)
    }

    private func runtime(sandboxed: Bool = false, webPort: UInt16 = 0) -> LocalAPIRuntime {
        let r = LocalAPIRuntime(backend: backend, settings: settings, support: support, sandboxed: sandboxed, webPort: webPort, log: { _ in })
        runtimes.append(r)
        return r
    }

    /// The client blocks, and the backend answers on main: so the client runs off it while the test spins the run loop.
    private func offMain<T>(_ work: @escaping () -> T) -> T {
        let done = expectation(description: "client")
        var out: T?
        DispatchQueue.global().async { out = work(); done.fulfill() }
        wait(for: [done], timeout: 10)
        return out!
    }

    private func viaSocket(_ method: String, _ path: String, body: String? = nil) -> LocalAPIClient.Reply? {
        let socket = LocalAPI.socketPath(support: support)
        return offMain { try? LocalAPIClient.send(method: method, path: path, body: body.map { Data($0.utf8) }, socketPath: socket, timeout: 5).get() }
    }

    /// The status of the answer; -1 when the connection was refused (the port is closed); nil when it was made and never answered.
    /// `expectOpen`: the port is meant to be open, so a refused connection is tried again a few times (it can be refused for a
    /// moment on a busy Mac) before it counts as -1; when it is meant to be closed the first refusal is the answer.
    private func viaWeb(_ port: UInt16, headers: [String: String], path: String = "/v1/battery", expectOpen: Bool = true) -> Int? {
        offMain {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)
            var s = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(s) }
            var connected = false
            for _ in 0..<(expectOpen ? 5 : 1) {
                let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                if rc == 0 { connected = true; break }
                close(s)
                Thread.sleep(forTimeInterval: 0.1)
                s = socket(AF_INET, SOCK_STREAM, 0)
            }
            guard connected else { return -1 }
            FanSocketIO.configure(s, timeout: 5)
            return (try? LocalAPIClient.exchange(fd: s, method: "GET", path: path, headers: headers, body: nil, timeout: 5).get())?.status
        }
    }

    // ── The sandbox copy ────────────────────────────────────────────────────

    func testTheSandboxCopyOpensNothingAndMakesNoFile() {
        XCTAssertFalse(LocalAPIRuntime.shouldRun(sandboxed: true))
        XCTAssertTrue(LocalAPIRuntime.shouldRun(sandboxed: false))
        settings.localAPIWebEnabled = true
        let r = runtime(sandboxed: true)
        r.start()
        XCTAssertEqual(r.socketStatus, .off)
        XCTAssertEqual(r.webStatus, .off)
        XCTAssertFalse(FileManager.default.fileExists(atPath: support), "not even the folder")
    }

    // ── The socket ──────────────────────────────────────────────────────────

    func testTheSocketAnswersReadsWithEveryChangeSwitchOff() throws {
        let r = runtime()
        r.start()
        XCTAssertEqual(r.socketStatus, .running)
        let reply = try XCTUnwrap(viaSocket("GET", "/v1/battery"))
        XCTAssertEqual(reply.status, 200)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: reply.body) as? [String: Any])
    }

    func testAChangeWithTheSwitchOffIs403AndWithItOnIsDone() throws {
        runtime().start()
        let off = try XCTUnwrap(viaSocket("PUT", "/v1/charge/limit", body: #"{"percent":80}"#))
        XCTAssertEqual(off.status, 403)
        XCTAssertTrue(backend.changes.isEmpty)
        settings.localAPIChangesAllowed = true
        let on = try XCTUnwrap(viaSocket("PUT", "/v1/charge/limit", body: #"{"percent":80}"#))
        XCTAssertEqual(on.status, 200)
        XCTAssertEqual(backend.changes, [.setChargeLimit(percent: 80)])
    }

    func testAlwaysAwakeIsRefusedBeforeAnythingIsAsked() throws {
        runtime().start()
        settings.localAPIChangesAllowed = true
        let r = try XCTUnwrap(viaSocket("PUT", "/v1/keep-awake", body: #"{"mode":"always-awake"}"#))
        XCTAssertEqual(r.status, 400)
        XCTAssertTrue(backend.changes.isEmpty)
    }

    func testQuittingRemovesTheSocketFile() {
        let r = runtime()
        r.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: LocalAPI.socketPath(support: support)))
        r.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: LocalAPI.socketPath(support: support)))
    }

    // ── The web address ─────────────────────────────────────────────────────

    func testTheWebAddressFollowsItsSwitchAndRefusesWhatAPageCouldSend() throws {
        let r = runtime()
        r.start()
        XCTAssertEqual(r.webStatus, .off, "off until it is turned on")
        XCTAssertNil(r.webKey)

        settings.localAPIWebEnabled = true
        XCTAssertEqual(r.webStatus, .running)
        let port = try XCTUnwrap(URL(string: r.webAddress)?.port).magnitude
        let key = try XCTUnwrap(r.webKey)
        let host = "127.0.0.1:\(port)"
        XCTAssertEqual(viaWeb(UInt16(port), headers: ["Host": host]), 401)
        XCTAssertEqual(viaWeb(UInt16(port), headers: ["Host": host, "Authorization": "Bearer " + key]), 200)
        XCTAssertEqual(viaWeb(UInt16(port), headers: ["Host": host, "Authorization": "Bearer " + key, "Origin": "https://evil.example"]), 403)
        XCTAssertEqual(viaWeb(UInt16(port), headers: ["Host": "evil.example", "Authorization": "Bearer " + key]), 403)


        settings.localAPIWebEnabled = false
        XCTAssertEqual(r.webStatus, .off)
        XCTAssertEqual(viaWeb(UInt16(port), headers: ["Host": host, "Authorization": "Bearer " + key], expectOpen: false), -1, "the port is closed")
    }

    func testANewKeyStopsTheOldOneAtOnce() throws {
        let r = runtime()
        r.start()
        settings.localAPIWebEnabled = true
        let port = UInt16(try XCTUnwrap(URL(string: r.webAddress)?.port))
        let old = try XCTUnwrap(r.webKey)
        let host = "127.0.0.1:\(port)"
        XCTAssertEqual(viaWeb(port, headers: ["Host": host, "Authorization": "Bearer " + old]), 200)
        let new = try XCTUnwrap(r.replaceKey())
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(viaWeb(port, headers: ["Host": host, "Authorization": "Bearer " + old]), 401)
        XCTAssertEqual(viaWeb(port, headers: ["Host": host, "Authorization": "Bearer " + new]), 200)
    }

    func testSwitchingTheWebAddressOffAndOnAgainReopensItAtOnce() throws {
        let r = runtime()
        r.start()
        for _ in 0..<5 {
            settings.localAPIWebEnabled = true
            XCTAssertEqual(r.webStatus, .running)
            settings.localAPIWebEnabled = false
            XCTAssertEqual(r.webStatus, .off)
        }
    }

    func testATakenPortIsReportedAndTheSocketKeepsWorking() throws {
        let blocker = LocalAPIListener(endpoint: .loopback(port: 0)) { _, _, done in done(.json([:])) }
        XCTAssertEqual(blocker.start(), .started)
        blockers.append(blocker)
        let taken = try XCTUnwrap(blocker.boundPort)
        let r = runtime(webPort: taken)
        r.start()
        settings.localAPIWebEnabled = true
        XCTAssertEqual(r.webStatus, .failed("port \(taken) is in use"))
        XCTAssertEqual(r.socketStatus, .running)
        XCTAssertEqual(viaSocket("GET", "/v1/battery")?.status, 200)
    }
}
