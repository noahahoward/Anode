import XCTest
@testable import PowerKit

/// What a line typed after `anode` means, what is printed for the answer, and that nothing the router accepts is out of the
/// command's and Claude's reach.
final class LocalAPICLITests: XCTestCase {

    private func call(_ args: [String], file: StaticString = #filePath, line: UInt = #line) -> LocalAPICall? {
        guard case .success(.call(let c)) = LocalAPICLI.parse(args) else { XCTFail("not a call: \(args)", file: file, line: line); return nil }
        return c
    }

    private func body(_ c: LocalAPICall?) -> [String: AnyHashable]? {
        guard let d = c?.body else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: AnyHashable]
    }

    private func usageError(_ args: [String], file: StaticString = #filePath, line: UInt = #line) -> String? {
        guard case .failure(let e) = LocalAPICLI.parse(args) else { XCTFail("understood: \(args)", file: file, line: line); return nil }
        return e.usage
    }

    func testEveryReadWord() {
        for (word, path) in [("info", "/v1"), ("status", "/v1/status"), ("battery", "/v1/battery"), ("charger", "/v1/charger"),
                             ("system", "/v1/system"), ("metrics", "/v1/metrics"), ("charge", "/v1/charge"),
                             ("keep-awake", "/v1/keep-awake"), ("settings", "/v1/settings"), ("apps", "/v1/apps")] {
            let c = call([word])
            XCTAssertEqual(c?.method, "GET", word)
            XCTAssertEqual(c?.path, path, word)
            XCTAssertNil(c?.body, word)
        }
        XCTAssertEqual(call(["apps", "--limit", "5"])?.path, "/v1/apps?limit=5")
    }

    func testEverySetLine() {
        XCTAssertEqual(call(["set", "charge-limit", "80"])?.method, "PUT")
        XCTAssertEqual(call(["set", "charge-limit", "80"])?.path, "/v1/charge/limit")
        XCTAssertEqual(body(call(["set", "charge-limit", "80"])), ["percent": 80])
        XCTAssertEqual(call(["set", "charge-full", "on"])?.path, "/v1/charge/full")
        XCTAssertEqual(call(["set", "charge-full", "on"])?.method, "POST")
        XCTAssertEqual(body(call(["set", "charge-full", "on"])), ["on": true])
        XCTAssertEqual(body(call(["set", "soft-drain", "off"])), ["on": false])
        XCTAssertEqual(call(["set", "soft-drain", "off"])?.path, "/v1/charge/soft-drain")
        XCTAssertEqual(body(call(["set", "ready-by", "07:00"])), ["on": true, "time": "07:00"])
        XCTAssertEqual(body(call(["set", "ready-by", "off"])), ["on": false])
        XCTAssertEqual(call(["set", "ready-by", "off"])?.path, "/v1/charge/ready-by")
        XCTAssertEqual(body(call(["set", "keep-awake", "off"])), ["mode": "off"])
        XCTAssertEqual(body(call(["set", "keep-awake", "never-sleep"])), ["mode": "never-sleep"])
        XCTAssertEqual(body(call(["set", "keep-awake", "never-sleep", "--minutes", "60"])), ["mode": "never-sleep", "minutes": 60])
        XCTAssertEqual(call(["set", "keep-awake", "off"])?.path, "/v1/keep-awake")
    }

    func testAlwaysAwakeIsAUsageErrorThatNamesWhatIsOffered() {
        let text = usageError(["set", "keep-awake", "always-awake"])
        XCTAssertTrue(text?.contains("off or never-sleep") == true)
        XCTAssertTrue(text?.contains("Always Stay Awake") == true)
    }

    func testWhatIsNotUnderstoodIsUsage() {
        for args in [[], ["bogus"], ["set"], ["set", "bogus", "1"], ["set", "charge-limit", "abc"], ["set", "charge-limit"],
                     ["set", "charge-full", "maybe"], ["set", "ready-by", "7:00"], ["set", "ready-by", "24:00"],
                     ["set", "keep-awake", "never-sleep", "--minutes", "30"], ["set", "keep-awake", "off", "--minutes", "60"],
                     ["apps", "--limit", "0"], ["apps", "--limit", "x"], ["battery", "extra"], ["mcp", "extra"]] {
            XCTAssertNotNil(usageError(args), "\(args)")
        }
    }

    func testHelpAndMCP() {
        XCTAssertEqual(LocalAPICLI.parse(["--help"]), .success(.help(LocalAPICLI.usage)))
        XCTAssertEqual(LocalAPICLI.parse(["mcp"]), .success(.mcp))
    }

    // ── What is printed ─────────────────────────────────────────────────────

    func testExitStatusAndWhereTheWordsGo() {
        let ok = LocalAPICLI.outcome(for: .success(.init(status: 200, body: Data(#"{"b":2,"a":1}"#.utf8))))
        XCTAssertEqual(ok.exitCode, 0)
        XCTAssertTrue(ok.out?.contains("\"a\": 1") == true)
        XCTAssertNil(ok.err)

        let refused = LocalAPICLI.outcome(for: .success(.init(status: 403, body: Data(#"{"error":{"code":"changes_off","message":"Turn it on."}}"#.utf8))))
        XCTAssertEqual(refused.exitCode, 1)
        XCTAssertEqual(refused.err, "Turn it on.")
        XCTAssertNil(refused.out)

        let nothing = LocalAPICLI.outcome(for: .failure(.notRunning))
        XCTAssertEqual(nothing.exitCode, 3)
        XCTAssertEqual(nothing.err, "Anode isn't running.")

        XCTAssertEqual(LocalAPICLI.outcome(for: .failure(.timedOut)).exitCode, 1)
        XCTAssertEqual(LocalAPICLI.outcome(for: .success(.init(status: 500, body: Data()))).err, "Anode answered 500.")
    }

    /// The long tail (78.599999999999994) came back when the reply was parsed and written again.
    func testThePrintedReplyKeepsTheNumbersAsTheServerWroteThem() throws {
        let body = #"{"a":78.6,"b":[],"c":{},"d":[1,2.5],"e":{"x":"he said \"hi\", ok: {[","y":null},"f":6.1}"#
        let out = try XCTUnwrap(LocalAPICLI.outcome(for: .success(.init(status: 200, body: Data(body.utf8)))).out)
        XCTAssertTrue(out.contains("\"a\": 78.6"), out)
        XCTAssertTrue(out.contains("\"f\": 6.1"), out)
        XCTAssertTrue(out.contains("\"b\": []"), out)
        XCTAssertTrue(out.contains("\"c\": {}"), out)
        XCTAssertTrue(out.contains(#""x": "he said \"hi\", ok: {[""#), out)
        XCTAssertTrue(out.contains("\n"), "laid out on several lines")
        // The same document: re-indenting changes nothing but white space.
        let a = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? NSDictionary
        let b = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? NSDictionary
        XCTAssertEqual(a, b)
        XCTAssertEqual(out.filter { !$0.isWhitespace }, body.filter { !$0.isWhitespace }.replacingOccurrences(of: ":", with: ":"))
    }

    func testIndentingTwoLevelsDeep() {
        XCTAssertEqual(LocalAPICLI.indented(#"{"a":{"b":[1,2]}}"#), "{\n  \"a\": {\n    \"b\": [\n      1,\n      2\n    ]\n  }\n}")
    }

    // ── Nothing the router accepts is out of reach ──────────────────────────

    private func stripped(_ path: String) -> String { path.components(separatedBy: "?")[0] }

    func testEveryRouteTheRouterAcceptsIsReachableFromTheCommandAndFromAClaudeTool() {
        let routes = Set(LocalAPIRouter.table.map { "\($0.method) \($0.path)" })

        let lines: [[String]] = [["info"], ["status"], ["battery"], ["charger"], ["system"], ["apps"], ["metrics"], ["charge"],
                                 ["keep-awake"], ["settings"], ["set", "charge-limit", "80"], ["set", "charge-full", "on"],
                                 ["set", "soft-drain", "on"], ["set", "ready-by", "07:00"], ["set", "keep-awake", "off"]]
        let fromCommand = Set(lines.compactMap { call($0) }.map { "\($0.method) \(stripped($0.path))" })
        XCTAssertEqual(fromCommand, routes)

        let arguments: [String: [String: Any]] = [
            "anode_set_charge_limit": ["percent": 80], "anode_set_charge_full": ["on": true], "anode_set_soft_drain": ["on": true],
            "anode_set_ready_by": ["on": true, "time": "07:00"], "anode_set_keep_awake": ["mode": "off"],
        ]
        let fromTools = Set(LocalAPIMCP.tools.compactMap { tool -> String? in
            guard case .success(let c) = tool.request(arguments[tool.name] ?? [:]) else { return nil }
            return "\(c.method) \(stripped(c.path))"
        })
        XCTAssertEqual(fromTools, routes)
        XCTAssertEqual(LocalAPIMCP.tools.count, routes.count)
    }
}
