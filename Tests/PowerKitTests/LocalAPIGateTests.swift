import XCTest
@testable import PowerKit

/// What a hostile web page could try against the web address, each refused even when everything else is right; and the key
/// file.
final class LocalAPIGateTests: XCTestCase {

    private let port: UInt16 = 48620
    private let key = String(repeating: "ab", count: 32)

    private func request(host: String? = "127.0.0.1:48620", authorization: String? = nil, origin: String? = nil,
                         useKey: Bool = true) -> LocalAPIRequest {
        var headers: [String: String] = [:]
        if let host { headers["host"] = host }
        if let origin { headers["origin"] = origin }
        if let authorization { headers["authorization"] = authorization } else if useKey { headers["authorization"] = "Bearer " + key }
        return LocalAPIRequest(method: "GET", path: "/v1/status", headers: headers)
    }

    private func gate(_ key: String?) -> LocalAPIGate { LocalAPIGate(port: port, key: { key }) }

    private func code(_ r: LocalAPIResponse?) -> String? {
        guard let r, let o = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: [String: String]] else { return nil }
        return o["error"]?["code"]
    }

    func testTheRightHostAndKeyPass() {
        XCTAssertNil(gate(key).check(request()))
        XCTAssertNil(gate(key).check(request(host: "localhost:48620")))
    }

    func testAnyOriginIsRefusedEvenWithTheRightKey() {
        for origin in ["https://evil.example", "null", "http://127.0.0.1:48620", ""] {
            let r = gate(key).check(request(origin: origin))
            XCTAssertEqual(r?.status, 403, origin)
            XCTAssertEqual(code(r), "origin_refused", origin)
        }
    }

    func testAWrongHostIsRefusedEvenWithTheRightKey() {
        for host in ["evil.example:48620", "127.0.0.1", "127.0.0.1:48621", "localhost", "127.0.0.1:48620.evil.example", nil] {
            let r = gate(key).check(request(host: host))
            XCTAssertEqual(r?.status, 403, host ?? "nil")
            XCTAssertEqual(code(r), "host_refused", host ?? "nil")
        }
    }

    func testAMissingOrWrongKeyIs401() {
        let wrongOne = String(repeating: "ab", count: 31) + "ac"
        for auth in [nil, "Basic " + key, "Bearer " + wrongOne, "Bearer " + key + " ", "Bearer " + String(key.dropLast()),
                     "Bearer " + key + "00", "bearer " + key, key] as [String?] {
            let r = gate(key).check(request(authorization: auth, useKey: false))
            XCTAssertEqual(r?.status, 401, auth ?? "nil")
            XCTAssertEqual(code(r), "key_required", auth ?? "nil")
        }
    }

    func testNoKeyOnDiskIs503() {
        let r = gate(nil).check(request())
        XCTAssertEqual(r?.status, 503)
        XCTAssertEqual(code(r), "no_key")
    }

    func testANewKeyStopsTheOldOneAtOnce() {
        var current = key
        let g = LocalAPIGate(port: port, key: { current })
        XCTAssertNil(g.check(request()))
        current = String(repeating: "cd", count: 32)
        XCTAssertEqual(g.check(request())?.status, 401)
    }

    // ── The key file ────────────────────────────────────────────────────────

    private func temp() throws -> String {
        let dir = NSTemporaryDirectory() + "anode-key-test-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: dir) }
        return dir
    }

    func testLoadOrCreateMakesA64HexKeyWithMode0600AndKeepsIt() throws {
        let dir = try temp()
        let k = try XCTUnwrap(LocalAPIKey.loadOrCreate(support: dir))
        XCTAssertEqual(k.count, 64)
        XCTAssertTrue(k.allSatisfy { "0123456789abcdef".contains($0) })
        let attrs = try FileManager.default.attributesOfItem(atPath: LocalAPIKey.path(support: dir))
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(LocalAPIKey.loadOrCreate(support: dir), k)
        XCTAssertEqual(LocalAPIKey.load(support: dir), k)
    }

    func testReplaceMakesADifferentKeyAndTheFileHoldsIt() throws {
        let dir = try temp()
        let first = try XCTUnwrap(LocalAPIKey.loadOrCreate(support: dir))
        let second = try XCTUnwrap(LocalAPIKey.replace(support: dir))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(LocalAPIKey.load(support: dir), second)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir)
        XCTAssertEqual(left, ["api-key"], "no temporary file is left behind")
    }

    func testLoadOfAMissingOrDamagedFileIsNil() throws {
        let dir = try temp()
        XCTAssertNil(LocalAPIKey.load(support: dir))
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try "not a key".write(toFile: LocalAPIKey.path(support: dir), atomically: true, encoding: .utf8)
        XCTAssertNil(LocalAPIKey.load(support: dir))
    }

    func testAFolderThatCannotBeWrittenGivesNilAndNoPartialFile() throws {
        // A regular file where the folder should be.
        let blocker = NSTemporaryDirectory() + "anode-key-blocker-\(UUID().uuidString)"
        FileManager.default.createFile(atPath: blocker, contents: Data())
        addTeardownBlock { try? FileManager.default.removeItem(atPath: blocker) }
        XCTAssertNil(LocalAPIKey.loadOrCreate(support: blocker + "/inside"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: blocker + "/inside/api-key"))
    }
}
