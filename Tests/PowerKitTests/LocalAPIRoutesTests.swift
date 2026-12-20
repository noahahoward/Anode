import XCTest
@testable import PowerKit

/// Every path the API answers and what each is allowed to carry: nothing else gets past the router.
final class LocalAPIRoutesTests: XCTestCase {

    private func route(_ method: String, _ path: String, query: [String: String] = [:], body: String = "")
        -> Result<LocalAPIRoute, LocalAPIResponse> {
        LocalAPIRouter.route(LocalAPIRequest(method: method, path: path, query: query, body: Data(body.utf8)))
    }

    private func succeeds(_ r: Result<LocalAPIRoute, LocalAPIResponse>, file: StaticString = #filePath, line: UInt = #line) -> LocalAPIRoute? {
        if case .success(let route) = r { return route }
        XCTFail("refused: \(r)", file: file, line: line)
        return nil
    }

    private func refusal(_ r: Result<LocalAPIRoute, LocalAPIResponse>, file: StaticString = #filePath, line: UInt = #line)
        -> (status: Int, code: String, message: String)? {
        guard case .failure(let res) = r,
              let obj = (try? JSONSerialization.jsonObject(with: res.body)) as? [String: [String: String]],
              let e = obj["error"] else { XCTFail("not refused: \(r)", file: file, line: line); return nil }
        return (res.status, e["code"] ?? "", e["message"] ?? "")
    }

    func testEveryReadMapsToItsRoute() {
        XCTAssertEqual(succeeds(route("GET", "/v1")), .index)
        XCTAssertEqual(succeeds(route("GET", "/v1/status")), .status)
        XCTAssertEqual(succeeds(route("GET", "/v1/battery")), .battery)
        XCTAssertEqual(succeeds(route("GET", "/v1/charger")), .charger)
        XCTAssertEqual(succeeds(route("GET", "/v1/system")), .system)
        XCTAssertEqual(succeeds(route("GET", "/v1/metrics")), .metrics)
        XCTAssertEqual(succeeds(route("GET", "/v1/charge")), .charge)
        XCTAssertEqual(succeeds(route("GET", "/v1/keep-awake")), .keepAwake)
        XCTAssertEqual(succeeds(route("GET", "/v1/settings")), .settings)
        XCTAssertEqual(succeeds(route("GET", "/v1/apps")), .apps(limit: 10))
        XCTAssertEqual(succeeds(route("GET", "/v1/apps", query: ["limit": "5"])), .apps(limit: 5))
    }

    func testEveryChangeMapsToItsRoute() {
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/limit", body: #"{"percent":80}"#)), .setChargeLimit(percent: 80))
        XCTAssertEqual(succeeds(route("POST", "/v1/charge/full", body: #"{"on":true}"#)), .setChargeFull(on: true))
        XCTAssertEqual(succeeds(route("POST", "/v1/charge/soft-drain", body: #"{"on":false}"#)), .setSoftDrain(on: false))
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/ready-by", body: #"{"on":true,"time":"07:00"}"#)),
                       .setReadyBy(on: true, minutesAfterMidnight: 420))
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/ready-by", body: #"{"on":false}"#)),
                       .setReadyBy(on: false, minutesAfterMidnight: nil))
        XCTAssertEqual(succeeds(route("PUT", "/v1/keep-awake", body: #"{"mode":"never-sleep","minutes":60}"#)),
                       .setKeepAwake(on: true, minutes: 60))
        XCTAssertEqual(succeeds(route("PUT", "/v1/keep-awake", body: #"{"mode":"never-sleep"}"#)), .setKeepAwake(on: true, minutes: nil))
        XCTAssertEqual(succeeds(route("PUT", "/v1/keep-awake", body: #"{"mode":"off"}"#)), .setKeepAwake(on: false, minutes: nil))
    }

    func testOnlyTheFiveSetRoutesAreChanges() {
        let changes: [LocalAPIRoute] = [.setChargeLimit(percent: 80), .setChargeFull(on: true), .setSoftDrain(on: true),
                                        .setReadyBy(on: true, minutesAfterMidnight: nil), .setKeepAwake(on: true, minutes: nil)]
        XCTAssertTrue(changes.allSatisfy(\.isChange))
        let reads: [LocalAPIRoute] = [.index, .status, .battery, .charger, .system, .metrics, .charge, .keepAwake, .settings, .apps(limit: 3)]
        XCTAssertTrue(reads.allSatisfy { !$0.isChange })
    }

    func testBadAppsLimitsAreRefused() {
        for limit in ["0", "101", "x", "-1", "2.5"] {
            XCTAssertEqual(refusal(route("GET", "/v1/apps", query: ["limit": limit]))?.code, "bad_request", limit)
        }
    }

    func testUnknownPathIs404AndWrongMethodIs405() {
        XCTAssertEqual(refusal(route("GET", "/v1/nope"))?.status, 404)
        XCTAssertEqual(refusal(route("GET", "/v1/nope"))?.code, "not_found")
        let wrong = refusal(route("POST", "/v1/battery"))
        XCTAssertEqual(wrong?.status, 405)
        XCTAssertEqual(wrong?.code, "method_not_allowed")
        XCTAssertEqual(refusal(route("GET", "/v1/charge/limit"))?.status, 405)
        XCTAssertEqual(refusal(route("DELETE", "/v1/keep-awake"))?.status, 405)
    }

    func testAlwaysAwakeIsRefusedByName() {
        let r = refusal(route("PUT", "/v1/keep-awake", body: #"{"mode":"always-awake"}"#))
        XCTAssertEqual(r?.status, 400)
        XCTAssertEqual(r?.code, "not_offered")
        XCTAssertTrue(r?.message.contains("Always Stay Awake") == true)
    }

    func testBadKeepAwakeBodiesAreRefused() {
        for body in [#"{"mode":"never-sleep","minutes":30}"#, #"{"mode":"sleepy"}"#, #"{}"#, "not json", #"{"mode":5}"#] {
            XCTAssertEqual(refusal(route("PUT", "/v1/keep-awake", body: body))?.status, 400, body)
        }
    }

    func testBadLimitsAreRefused() {
        for body in [#"{"percent":19}"#, #"{"percent":49}"#, #"{"percent":101}"#, #"{"percent":"80"}"#, #"{"percent":80.5}"#,
                     #"{"percent":true}"#, #"{}"#, "[80]", ""] {
            XCTAssertEqual(refusal(route("PUT", "/v1/charge/limit", body: body))?.code, "bad_request", body)
        }
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/limit", body: #"{"percent":50}"#)), .setChargeLimit(percent: 50))
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/limit", body: #"{"percent":100}"#)), .setChargeLimit(percent: 100))
    }

    func testOnMustBeABoolean() {
        for body in [#"{"on":"yes"}"#, #"{"on":1}"#, #"{}"#] {
            XCTAssertEqual(refusal(route("POST", "/v1/charge/full", body: body))?.code, "bad_request", body)
            XCTAssertEqual(refusal(route("POST", "/v1/charge/soft-drain", body: body))?.code, "bad_request", body)
        }
    }

    func testReadyByTimes() {
        for time in ["7:00", "24:00", "07:60", "0700", "+7:00", "07:0", "ab:cd", ""] {
            XCTAssertEqual(refusal(route("PUT", "/v1/charge/ready-by", body: #"{"on":true,"time":"\#(time)"}"#))?.code,
                           "bad_request", time)
        }
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/ready-by", body: #"{"on":true,"time":"23:59"}"#)),
                       .setReadyBy(on: true, minutesAfterMidnight: 1439))
        XCTAssertEqual(succeeds(route("PUT", "/v1/charge/ready-by", body: #"{"on":true,"time":"00:00"}"#)),
                       .setReadyBy(on: true, minutesAfterMidnight: 0))
    }

    /// The table is the list the command and the connector are held to.
    func testTheTableListsEveryRouteOnce() {
        let keys = LocalAPIRouter.table.map { "\($0.method) \($0.path)" }
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(keys.count, 15)
    }
}
