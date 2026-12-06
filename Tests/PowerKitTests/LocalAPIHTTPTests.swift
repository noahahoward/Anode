import XCTest
@testable import PowerKit

/// The wire: what is read as a request and what is refused, one byte at a time and all at once, and that nothing written
/// invites a web page.
final class LocalAPIHTTPTests: XCTestCase {

    private func data(_ s: String) -> Data { Data(s.utf8) }

    private func request(_ r: LocalAPIParse, file: StaticString = #filePath, line: UInt = #line) -> LocalAPIRequest? {
        guard case .request(let req) = r else { XCTFail("not a request: \(r)", file: file, line: line); return nil }
        return req
    }

    private func rejected(_ r: LocalAPIParse, file: StaticString = #filePath, line: UInt = #line) -> Int? {
        guard case .reject(let res) = r else { XCTFail("not a rejection: \(r)", file: file, line: line); return nil }
        return res.status
    }

    func testACompleteGetParsesWithQueryAndLowercasedHeaders() {
        let r = request(LocalAPIHTTP.parse(data("GET /v1/status?x=1&y=a%20b HTTP/1.1\r\nHost: 127.0.0.1:48620\r\nX-Thing:  yes \r\n\r\n")))
        XCTAssertEqual(r?.method, "GET")
        XCTAssertEqual(r?.path, "/v1/status")
        XCTAssertEqual(r?.query, ["x": "1", "y": "a b"])
        XCTAssertEqual(r?.headers["host"], "127.0.0.1:48620")
        XCTAssertEqual(r?.headers["x-thing"], "yes")
    }

    func testARequestSplitAtEveryByteWaitsUntilCompleteThenParses() {
        let whole = data("PUT /v1/charge/limit HTTP/1.1\r\nContent-Length: 14\r\n\r\n{\"percent\":80}")
        for cut in 0..<whole.count {
            XCTAssertEqual(LocalAPIHTTP.parse(whole.prefix(cut)), .needMore, "cut at \(cut)")
        }
        let r = request(LocalAPIHTTP.parse(whole))
        XCTAssertEqual(r?.method, "PUT")
        XCTAssertEqual(String(data: r?.body ?? Data(), encoding: .utf8), "{\"percent\":80}")
    }

    func testABodyShorterThanItsLengthIsNotYetARequest() {
        XCTAssertEqual(LocalAPIHTTP.parse(data("POST /v1/charge/full HTTP/1.1\r\nContent-Length: 10\r\n\r\n{\"on\"")), .needMore)
    }

    func testAnOverlongHeaderIsRefusedWith431() {
        let long = "GET /v1 HTTP/1.1\r\nX: " + String(repeating: "a", count: 20_000)
        XCTAssertEqual(rejected(LocalAPIHTTP.parse(data(long))), 431)
        XCTAssertEqual(rejected(LocalAPIHTTP.parse(data(long + "\r\n\r\n"))), 431)
    }

    func testAnOverlongBodyIsRefusedBeforeItArrives() {
        XCTAssertEqual(rejected(LocalAPIHTTP.parse(data("PUT /v1/charge/limit HTTP/1.1\r\nContent-Length: 20000\r\n\r\n"))), 413)
    }

    func testMalformedRequestsAreRefusedWith400() {
        for bad in ["GET /v1 HTTP/1.1\r\nContent-Length: abc\r\n\r\n",
                    "GET /v1\r\n\r\n",
                    "GET v1 HTTP/1.1\r\n\r\n",
                    "GET /v1 HTTP/1.1\r\nNoColonHere\r\n\r\n",
                    "GET /v1 HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n",
                    "GET /v1 HTTP/1.1\r\nContent-Length: -1\r\n\r\n"] {
            XCTAssertEqual(rejected(LocalAPIHTTP.parse(data(bad))), 400, bad)
        }
        var withNUL = data("GET /v1 HTTP/1.1\r\n\r\n")
        withNUL.insert(0, at: 5)
        XCTAssertEqual(rejected(LocalAPIHTTP.parse(withNUL)), 400)
    }

    func testBinaryGarbageIsRefusedOrWaited_neverARequest() {
        let garbage = Data((0..<300).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 200) }) + Data("\r\n\r\n".utf8)
        if case .request = LocalAPIHTTP.parse(garbage) { XCTFail("garbage was read as a request") }
    }

    func testSerializeHasTheHeadersTheAPIPromisesAndNoCORS() {
        let out = String(data: LocalAPIHTTP.serialize(.json(["a": 1])), encoding: .utf8) ?? ""
        XCTAssertTrue(out.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(out.contains("Content-Type: application/json\r\n"))
        XCTAssertTrue(out.contains("Content-Length: \(Data(#"{"a":1}"#.utf8).count)\r\n"))
        XCTAssertTrue(out.contains("Connection: close\r\n"))
        XCTAssertFalse(out.lowercased().contains("access-control-"))
        XCTAssertTrue(out.hasSuffix(#"{"a":1}"#))
    }

    func testFailureBodyHasCodeAndMessage() throws {
        let res = LocalAPIResponse.failure(status: 403, code: "changes_off", message: "No.")
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: res.body) as? [String: [String: String]])
        XCTAssertEqual(obj["error"], ["code": "changes_off", "message": "No."])
        XCTAssertEqual(res.status, 403)
    }

    /// What a developer reads: 78.6, not 78.599999999999994. And still the same number to a program that parses it.
    func testNumbersAreWrittenInTheirShortestForm() throws {
        let body = LocalAPIResponse.json(["a": 78.6, "b": 6.1, "c": 0.67, "d": 100.0, "e": 12, "f": 0.00001, "g": 1_234_567.891, "h": true]).body
        let text = try XCTUnwrap(String(data: body, encoding: .utf8))
        XCTAssertTrue(text.contains("\"a\":78.6"), text)
        XCTAssertTrue(text.contains("\"b\":6.1"), text)
        XCTAssertTrue(text.contains("\"c\":0.67"), text)
        XCTAssertTrue(text.contains("\"e\":12"), text)
        XCTAssertTrue(text.contains("\"h\":true"), text)
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(back["a"] as? Double, 78.6)
        XCTAssertEqual(back["d"] as? Double, 100)
        XCTAssertEqual(try XCTUnwrap(back["f"] as? Double), 0.00001, accuracy: 1e-12)
        XCTAssertEqual(back["g"] as? Double, 1_234_567.891)
        XCTAssertEqual(back["h"] as? Bool, true)
    }

    func testJSONNeverRaisesOnNotANumber() throws {
        let res = LocalAPIResponse.json(["nan": Double.nan, "inf": Double.infinity, "nested": ["x": Float.nan, "ok": 2.5],
                                         "list": [1.0, Double.nan], "nil": Optional<Int>.none as Any, "yes": true])
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: res.body) as? [String: Any])
        XCTAssertTrue(obj["nan"] is NSNull)
        XCTAssertTrue(obj["inf"] is NSNull)
        XCTAssertTrue((obj["nested"] as? [String: Any])?["x"] is NSNull)
        XCTAssertEqual((obj["nested"] as? [String: Any])?["ok"] as? Double, 2.5)
        XCTAssertTrue((obj["list"] as? [Any])?.last is NSNull)
        XCTAssertTrue(obj["nil"] is NSNull)
        XCTAssertEqual(obj["yes"] as? Bool, true)
    }
}
