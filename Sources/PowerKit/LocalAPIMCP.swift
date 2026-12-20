import Foundation

// Claude's way in: `anode mcp` is a Model Context Protocol server on standard input and output, one JSON-RPC message a line.
// Every tool is one request to the same local API the command uses, so Claude sees exactly what a script does, and a refusal
// comes back as a tool error with the same sentence.
//
// Only what a client needs is implemented: initialize, tools/list, tools/call and ping. Anything else with an id is answered
// "method not found"; anything without an id is a notification and gets no answer.

public struct LocalAPIMCPTool {
    public let name: String
    public let description: String
    public let inputSchema: [String: Any]
    /// The request this tool's arguments mean, or a sentence saying what is wrong with them.
    public let request: ([String: Any]) -> Result<LocalAPICall, LocalAPICLIError>
}

public enum LocalAPIMCP {

    private static func schema(_ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        var s: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { s["required"] = required }
        return s
    }

    private static func read(_ name: String, _ path: String, _ description: String) -> LocalAPIMCPTool {
        LocalAPIMCPTool(name: name, description: description, inputSchema: schema()) { _ in .success(LocalAPICall(method: "GET", path: path)) }
    }

    private static func body(_ method: String, _ path: String, _ object: [String: Any]) -> Result<LocalAPICall, LocalAPICLIError> {
        .success(LocalAPICall(method: method, path: path, body: try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])))
    }

    private static func bool(_ args: [String: Any], _ key: String) -> Bool? {
        guard let n = args[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    public static let tools: [LocalAPIMCPTool] = [
        read("anode_info", "/v1", "Anode's version, the API version, whether changes are allowed, and every path."),
        read("anode_status", "/v1/status", "A summary: battery, charger, CPU, memory, GPU, temperatures, charge control and Keep Awake."),
        read("anode_battery", "/v1/battery", "The battery: percent, state, minutes to empty or to the charge target, drain in %/hr, watts, health, temperature."),
        read("anode_charger", "/v1/charger", "The charger: connected, rated watts, watts coming in, watts the Mac is using."),
        read("anode_system", "/v1/system", "CPU, memory and swap, GPU, network, disk, temperatures, fan speeds and SSD wear."),
        LocalAPIMCPTool(name: "anode_apps", description: "The apps using the most power, in %/hr and watts, with modelled figures kept apart.",
                        inputSchema: schema(["limit": ["type": "integer", "minimum": 1, "maximum": 100, "description": "How many apps (default 10)."]])) { args in
            guard let raw = args["limit"] else { return .success(LocalAPICall(method: "GET", path: "/v1/apps")) }
            guard let n = LocalAPIRouter.whole(raw), LocalAPIRouter.appsLimitRange.contains(n) else {
                return .failure(LocalAPICLIError("limit must be a whole number from 1 to 100."))
            }
            return .success(LocalAPICall(method: "GET", path: "/v1/apps?limit=\(n)"))
        },
        read("anode_metrics", "/v1/metrics", "Every metric Anode keeps, by id, with its value, text and whether it is an estimate."),
        read("anode_charge", "/v1/charge", "Charge Control: the limit as set and in force and why, Charge to Full, Soft Drain, Ready By, and whether the helper is there."),
        read("anode_keep_awake", "/v1/keep-awake", "Keep Awake: the mode, when it ends, and whether a program started it."),
        read("anode_settings", "/v1/settings", "The settings that have been changed from their defaults."),
        LocalAPIMCPTool(name: "anode_set_charge_limit", description: "Set the charge limit (50 to 100). Limits other than 80, 85, 90, 95 and 100 need the Anode helper.",
                        inputSchema: schema(["percent": ["type": "integer", "minimum": Settings.chargeLimitRange.lowerBound,
                                                                 "maximum": Settings.chargeLimitRange.upperBound]], required: ["percent"])) { args in
            guard let n = LocalAPIRouter.whole(args["percent"]) else { return .failure(LocalAPICLIError("percent must be a whole number.")) }
            return body("PUT", "/v1/charge/limit", ["percent": n])
        },
        LocalAPIMCPTool(name: "anode_set_charge_full", description: "Turn Charge to Full on or off (needs the charger connected).",
                        inputSchema: schema(["on": ["type": "boolean"]], required: ["on"])) { args in
            guard let on = bool(args, "on") else { return .failure(LocalAPICLIError("on must be true or false.")) }
            return body("POST", "/v1/charge/full", ["on": on])
        },
        LocalAPIMCPTool(name: "anode_set_soft_drain", description: "Turn Soft Drain to Limit on or off (needs the Anode helper).",
                        inputSchema: schema(["on": ["type": "boolean"]], required: ["on"])) { args in
            guard let on = bool(args, "on") else { return .failure(LocalAPICLIError("on must be true or false.")) }
            return body("POST", "/v1/charge/soft-drain", ["on": on])
        },
        LocalAPIMCPTool(name: "anode_set_ready_by", description: "Turn Ready By on or off, and set its time (24-hour HH:MM). Needs the Anode helper, and the weekly schedule off.",
                        inputSchema: schema(["on": ["type": "boolean"], "time": ["type": "string", "description": "HH:MM, such as 07:00"]], required: ["on"])) { args in
            guard let on = bool(args, "on") else { return .failure(LocalAPICLIError("on must be true or false.")) }
            guard let time = args["time"] else { return body("PUT", "/v1/charge/ready-by", ["on": on]) }
            guard let text = time as? String, LocalAPIRouter.minutesAfterMidnight(text) != nil else {
                return .failure(LocalAPICLIError("time must be HH:MM, 24-hour, such as 07:00."))
            }
            return body("PUT", "/v1/charge/ready-by", ["on": on, "time": text])
        },
        LocalAPIMCPTool(name: "anode_set_keep_awake", description: "Keep the Mac from sleeping (never-sleep, optionally for 15, 60 or 240 minutes) or turn it off. Always Stay Awake is not available.",
                        inputSchema: schema(["mode": ["type": "string", "enum": ["off", "never-sleep"]],
                                             "minutes": ["type": "integer", "enum": [15, 60, 240]]], required: ["mode"])) { args in
            guard let mode = args["mode"] as? String, mode == "off" || mode == "never-sleep" else {
                return .failure(LocalAPICLIError("mode must be off or never-sleep. Always Stay Awake is not available through the API."))
            }
            guard let raw = args["minutes"] else { return body("PUT", "/v1/keep-awake", ["mode": mode]) }
            guard mode == "never-sleep", let n = LocalAPIRouter.whole(raw), LocalAPIRouter.keepAwakeMinutes.contains(n) else {
                return .failure(LocalAPICLIError("minutes must be 15, 60 or 240, and only with never-sleep."))
            }
            return body("PUT", "/v1/keep-awake", ["mode": mode, "minutes": n])
        },
    ]

    // ── Answering a line ────────────────────────────────────────────────────

    /// The line to write back for one line read, or nil when none is due (a notification).
    public static func respond(to line: String, call: (LocalAPICall) -> Result<LocalAPIClient.Reply, LocalAPIClient.Failure>) -> String? {
        guard let data = line.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data),
              let message = any as? [String: Any] else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        // No id: a notification, answered with nothing.
        guard let id = message["id"] else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        func result(_ r: [String: Any]) -> String? { encode(["jsonrpc": "2.0", "id": id, "result": r]) }
        func failure(_ code: Int, _ text: String) -> String? { encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]]) }

        switch message["method"] as? String {
        case "initialize":
            return result(["protocolVersion": params["protocolVersion"] as? String ?? "2024-11-05",
                           "capabilities": ["tools": [String: Any]()],
                           "serverInfo": ["name": "anode", "version": "1"]])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": tools.map { ["name": $0.name, "description": $0.description, "inputSchema": $0.inputSchema] as [String: Any] }])
        case "tools/call":
            guard let name = params["name"] as? String, let tool = tools.first(where: { $0.name == name }) else {
                return failure(-32602, "Unknown tool")
            }
            switch tool.request(params["arguments"] as? [String: Any] ?? [:]) {
            case .failure(let e):
                return result(content(e.usage, isError: true))
            case .success(let request):
                let outcome = LocalAPICLI.outcome(for: call(request))
                return result(content(outcome.out ?? outcome.err ?? "", isError: outcome.exitCode != 0))
            }
        default:
            return failure(-32601, "Method not found")
        }
    }

    private static func content(_ text: String, isError: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    private static func encode(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: LocalAPIJSON.sanitised(object), options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
