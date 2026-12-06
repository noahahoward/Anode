import XCTest
@testable import PowerKit

/// The Claude connector's messages: the handshake, the tools, a forwarded request, and what comes back when it is refused or
/// Anode is not running.
final class LocalAPIMCPTests: XCTestCase {

    private var sent: [LocalAPICall] = []
    private var answer: Result<LocalAPIClient.Reply, LocalAPIClient.Failure> = .success(.init(status: 200, body: Data(#"{"percent":61}"#.utf8)))

    override func setUp() { sent = []; answer = .success(.init(status: 200, body: Data(#"{"percent":61}"#.utf8))) }

    private func respond(_ line: String) -> [String: Any]? {
        guard let out = LocalAPIMCP.respond(to: line, call: { [unowned self] in sent.append($0); return answer }),
              let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return nil }
        return obj
    }

    private func toolResult(_ name: String, _ arguments: String = "{}") -> (text: String, isError: Bool)? {
        let r = respond(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#)
        guard let result = r?["result"] as? [String: Any], let content = (result["content"] as? [[String: Any]])?.first else { return nil }
        return (content["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    func testInitializeEchoesTheClientsVersionAndNamesTheServer() {
        let r = respond(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{}}}"#)
        let result = r?["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2025-03-26")
        XCTAssertEqual((result?["serverInfo"] as? [String: Any])?["name"] as? String, "anode")
        XCTAssertNotNil((result?["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual(r?["id"] as? Int, 1)
    }

    func testToolsListHasEveryToolWithAnObjectSchema() throws {
        let r = respond(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = try XCTUnwrap((r?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 15)
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }).count, 15)
        for t in tools {
            XCTAssertEqual((t["inputSchema"] as? [String: Any])?["type"] as? String, "object", "\(t["name"] ?? "")")
            XCTAssertFalse((t["description"] as? String ?? "").isEmpty)
        }
        XCTAssertFalse(tools.contains { ($0["name"] as? String)?.contains("always") == true })
    }

    func testACallForwardsTheRequestAndReturnsTheBody() {
        let r = toolResult("anode_battery")
        XCTAssertEqual(r?.text.contains("61"), true)
        XCTAssertEqual(r?.isError, false)
        XCTAssertEqual(sent, [LocalAPICall(method: "GET", path: "/v1/battery")])
    }

    func testAChangeSendsItsBody() throws {
        _ = toolResult("anode_set_charge_limit", #"{"percent":85}"#)
        XCTAssertEqual(sent.first?.method, "PUT")
        XCTAssertEqual(sent.first?.path, "/v1/charge/limit")
        let body = try XCTUnwrap(sent.first?.body)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: body) as? [String: Int])?["percent"], 85)
    }

    func testARefusalIsAToolErrorWithTheSameSentence() {
        answer = .success(.init(status: 403, body: Data(#"{"error":{"code":"changes_off","message":"Turn it on."}}"#.utf8)))
        let r = toolResult("anode_set_charge_full", #"{"on":true}"#)
        XCTAssertEqual(r?.text, "Turn it on.")
        XCTAssertEqual(r?.isError, true)
    }

    func testNotRunningIsAToolError() {
        answer = .failure(.notRunning)
        let r = toolResult("anode_status")
        XCTAssertEqual(r?.text, "Anode isn't running.")
        XCTAssertEqual(r?.isError, true)
    }

    func testBadArgumentsNeverReachAnode() {
        let r = toolResult("anode_set_keep_awake", #"{"mode":"always-awake"}"#)
        XCTAssertEqual(r?.isError, true)
        XCTAssertTrue(r?.text.contains("Always Stay Awake") == true)
        XCTAssertEqual(toolResult("anode_set_charge_full", #"{"on":"yes"}"#)?.isError, true)
        XCTAssertEqual(toolResult("anode_apps", #"{"limit":500}"#)?.isError, true)
        XCTAssertTrue(sent.isEmpty)
    }

    /// A limit that was not asked for must never be set: 80.5 is not 80, and true is not 1.
    func testNumbersAreNotRoundedOrCoerced() {
        XCTAssertEqual(toolResult("anode_set_charge_limit", #"{"percent":80.5}"#)?.isError, true)
        XCTAssertEqual(toolResult("anode_set_charge_limit", #"{"percent":true}"#)?.isError, true)
        XCTAssertEqual(toolResult("anode_set_charge_limit", #"{"percent":"80"}"#)?.isError, true)
        XCTAssertEqual(toolResult("anode_apps", #"{"limit":2.5}"#)?.isError, true)
        XCTAssertEqual(toolResult("anode_set_keep_awake", #"{"mode":"never-sleep","minutes":60.5}"#)?.isError, true)
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(toolResult("anode_set_charge_limit", #"{"percent":80}"#)?.isError, false)
        XCTAssertEqual(sent.count, 1)
    }

    func testAnUnreadableLineIsAParseErrorAndTheLoopGoesOn() {
        let r = respond("not json at all")
        XCTAssertEqual((r?["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertTrue(r?["id"] is NSNull)
        XCTAssertNotNil(respond(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#))
    }

    func testANotificationGetsNoAnswer() {
        XCTAssertNil(LocalAPIMCP.respond(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, call: { _ in .failure(.notRunning) }))
    }

    func testUnknownMethodsAndToolsAreErrors() {
        XCTAssertEqual(((respond(#"{"jsonrpc":"2.0","id":4,"method":"resources/list"}"#)?["error"]) as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual(((respond(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"nope"}}"#)?["error"]) as? [String: Any])?["code"] as? Int, -32602)
    }

    func testPingIsAnswered() {
        XCTAssertEqual(respond(#"{"jsonrpc":"2.0","id":"abc","method":"ping"}"#)?["id"] as? String, "abc")
    }
}
