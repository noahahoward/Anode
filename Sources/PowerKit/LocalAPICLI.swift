import Foundation

// The `anode` command's words: what a line typed in Terminal means as a request to the local API, and what to print and
// which exit status to give for the reply. Pure, so the whole grammar is tested without a socket.
//
//   anode info | status | battery | charger | system | metrics | charge | keep-awake | settings
//   anode apps [--limit N]
//   anode set charge-limit N
//   anode set charge-full on|off
//   anode set soft-drain on|off
//   anode set ready-by HH:MM|off
//   anode set keep-awake off|never-sleep [--minutes 15|60|240]
//   anode mcp
//
// Exit status: 0 done; 1 refused or failed (the reason is printed); 2 the line was not understood; 3 Anode is not running.

public struct LocalAPICall: Equatable {
    public var method: String
    public var path: String
    public var body: Data?
    public init(method: String, path: String, body: Data? = nil) { self.method = method; self.path = path; self.body = body }
}

public enum LocalAPICommand: Equatable {
    case call(LocalAPICall)
    case mcp
    case help(String)
}

/// A line that was not understood, with the sentence to print.
public struct LocalAPICLIError: Error, Equatable {
    public let usage: String
    public init(_ usage: String) { self.usage = usage }
}

public enum LocalAPICLI {

    public static let usage = """
    Usage: anode <command>

      info | status | battery | charger | system | metrics | charge | keep-awake | settings
                                      print what Anode knows, as JSON
      apps [--limit N]                the apps using the most power
      set charge-limit N              the charge limit, 20 to 100
      set charge-full on|off          Charge to Full
      set soft-drain on|off           Soft Drain to Limit
      set ready-by HH:MM|off          Ready By, 24-hour
      set keep-awake off|never-sleep [--minutes 15|60|240]
      mcp                             run as a Claude (MCP) server on standard input and output

    Changes need "Let other programs change charge and Keep Awake settings" ticked in Anode's Beta Features.
    Anode has to be running. Always Stay Awake cannot be started or ended from here.
    """

    private static let reads: [String: String] = [
        "info": "/v1", "status": "/v1/status", "battery": "/v1/battery", "charger": "/v1/charger", "system": "/v1/system",
        "metrics": "/v1/metrics", "charge": "/v1/charge", "keep-awake": "/v1/keep-awake", "settings": "/v1/settings",
    ]

    public static func parse(_ args: [String]) -> Result<LocalAPICommand, LocalAPICLIError> {
        guard let first = args.first else { return .failure(LocalAPICLIError(usage)) }
        let rest = Array(args.dropFirst())
        switch first {
        case "-h", "--help", "help": return .success(.help(usage))
        case "mcp":
            return rest.isEmpty ? .success(.mcp) : .failure(LocalAPICLIError("anode mcp takes nothing more.\n\n" + usage))
        case "apps":
            if rest.isEmpty { return .success(.call(LocalAPICall(method: "GET", path: "/v1/apps"))) }
            guard rest.count == 2, rest[0] == "--limit", let n = Int(rest[1]), LocalAPIRouter.appsLimitRange.contains(n) else {
                return .failure(LocalAPICLIError("anode apps [--limit N], with N from 1 to 100."))
            }
            return .success(.call(LocalAPICall(method: "GET", path: "/v1/apps?limit=\(n)")))
        case "set":
            return parseSet(rest)
        default:
            if let path = reads[first], rest.isEmpty { return .success(.call(LocalAPICall(method: "GET", path: path))) }
            return .failure(LocalAPICLIError("I do not know “\(args.joined(separator: " "))”.\n\n" + usage))
        }
    }

    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    private static func onOff(_ words: ArraySlice<String>, what: String) -> Result<Bool, LocalAPICLIError> {
        guard words.count == 1, let w = words.first, w == "on" || w == "off" else {
            return .failure(LocalAPICLIError("anode set \(what) on|off"))
        }
        return .success(w == "on")
    }

    private static func parseSet(_ rest: [String]) -> Result<LocalAPICommand, LocalAPICLIError> {
        guard let what = rest.first else { return .failure(LocalAPICLIError("anode set <charge-limit|charge-full|soft-drain|ready-by|keep-awake> …")) }
        let tail = rest.dropFirst()
        func call(_ method: String, _ path: String, _ body: [String: Any]) -> Result<LocalAPICommand, LocalAPICLIError> {
            .success(.call(LocalAPICall(method: method, path: path, body: json(body))))
        }
        switch what {
        case "charge-limit":
            guard tail.count == 1, let n = Int(tail.first!) else { return .failure(LocalAPICLIError("anode set charge-limit N, a whole number such as 80.")) }
            return call("PUT", "/v1/charge/limit", ["percent": n])
        case "charge-full":
            return onOff(tail, what: what).flatMap { call("POST", "/v1/charge/full", ["on": $0]) }
        case "soft-drain":
            return onOff(tail, what: what).flatMap { call("POST", "/v1/charge/soft-drain", ["on": $0]) }
        case "ready-by":
            guard tail.count == 1, let word = tail.first else { return .failure(LocalAPICLIError("anode set ready-by HH:MM|off, such as 07:00.")) }
            if word == "off" { return call("PUT", "/v1/charge/ready-by", ["on": false]) }
            guard LocalAPIRouter.minutesAfterMidnight(word) != nil else {
                return .failure(LocalAPICLIError("anode set ready-by HH:MM|off: the time is 24-hour with two digits each, such as 07:00."))
            }
            return call("PUT", "/v1/charge/ready-by", ["on": true, "time": word])
        case "keep-awake":
            guard let mode = tail.first else { return .failure(LocalAPICLIError("anode set keep-awake off|never-sleep [--minutes 15|60|240]")) }
            guard mode == "off" || mode == "never-sleep" else {
                return .failure(LocalAPICLIError("anode set keep-awake takes off or never-sleep. Always Stay Awake cannot be started or ended from here."))
            }
            let more = Array(tail.dropFirst())
            if more.isEmpty { return call("PUT", "/v1/keep-awake", ["mode": mode]) }
            guard mode == "never-sleep", more.count == 2, more[0] == "--minutes", let n = Int(more[1]),
                  LocalAPIRouter.keepAwakeMinutes.contains(n) else {
                return .failure(LocalAPICLIError("anode set keep-awake never-sleep [--minutes \(LocalAPIRouter.keepAwakeMinutes.map(String.init).joined(separator: "|"))]"))
            }
            return call("PUT", "/v1/keep-awake", ["mode": mode, "minutes": n])
        default:
            return .failure(LocalAPICLIError("I do not know “set \(what)”.\n\n" + usage))
        }
    }

    // ── What the reply means ────────────────────────────────────────────────

    public struct Outcome: Equatable {
        public var exitCode: Int32
        public var out: String?
        public var err: String?
    }

    /// What to print, and where, for what came back.
    public static func outcome(for result: Result<LocalAPIClient.Reply, LocalAPIClient.Failure>) -> Outcome {
        switch result {
        case .failure(.notRunning): return Outcome(exitCode: 3, out: nil, err: "Anode isn't running.")
        case .failure(.timedOut): return Outcome(exitCode: 1, out: nil, err: "Anode did not answer in time.")
        case .failure(.malformed): return Outcome(exitCode: 1, out: nil, err: "Anode's answer could not be read.")
        case .success(let reply):
            if (200..<300).contains(reply.status) { return Outcome(exitCode: 0, out: pretty(reply.body), err: nil) }
            return Outcome(exitCode: 1, out: nil, err: errorMessage(reply.body) ?? "Anode answered \(reply.status).")
        }
    }

    /// The reply's `error.message`, or nil if it has none.
    public static func errorMessage(_ body: Data) -> String? {
        guard let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let e = o["error"] as? [String: Any], let m = e["message"] as? String else { return nil }
        return m
    }

    /// The reply laid out for a person. The text is re-indented, not parsed and written again: `JSONSerialization` writes a
    /// Double with seventeen digits, and 78.6 would come back as 78.599999999999994.
    private static func pretty(_ body: Data) -> String {
        guard (try? JSONSerialization.jsonObject(with: body)) != nil, let text = String(data: body, encoding: .utf8) else {
            return String(data: body, encoding: .utf8) ?? ""
        }
        return indented(text)
    }

    /// Valid JSON text with two-space indentation and `": "` after each key. Strings are copied as they are; an empty `{}` or
    /// `[]` stays on one line.
    static func indented(_ json: String) -> String {
        var out = ""
        var level = 0
        var inString = false, escaped = false
        // After an opening bracket the line break waits for the next character: a closing one means the container is empty.
        var pendingOpen = false
        func newline() { out += "\n" + String(repeating: "  ", count: level) }
        for ch in json {
            if inString {
                out.append(ch)
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                continue
            }
            if ch == " " || ch == "\n" || ch == "\t" || ch == "\r" { continue }
            if pendingOpen {
                pendingOpen = false
                if ch == "}" || ch == "]" { out.append(ch); continue }
                level += 1
                newline()
            }
            switch ch {
            case "\"": inString = true; out.append(ch)
            case "{", "[": out.append(ch); pendingOpen = true
            case "}", "]": level -= 1; newline(); out.append(ch)
            case ",": out.append(ch); newline()
            case ":": out += ": "
            default: out.append(ch)
            }
        }
        return out
    }
}
