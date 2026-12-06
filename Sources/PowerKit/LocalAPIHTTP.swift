import Foundation

// The local API: programs on this Mac read Anode's readings and change a short list of things.
//
// This file is the wire: a small HTTP/1.1 reader and writer, bounded on every side, and the JSON helper every reply goes
// through. Nothing here touches the Mac, so every rule in it is tested without one. The socket and the web address both
// speak this (`LocalAPIListener`), so there is one thing to get right.
//
// Why hand-written and not a networking framework: the request is one short line, a few headers and a small body; what
// matters is what is REFUSED (too big, too slow, malformed, an unsupported framing), and that is clearest written out.

/// What the API's pieces agree on.
public enum LocalAPI {
    /// `/v1` in every path. Within it fields are added and never renamed or repurposed.
    public static let version = 1
    /// The web address's port. If it is taken no other is picked: a developer's script has to know where to look.
    public static let webPort: UInt16 = 48620
    /// How long a request may wait for Anode to answer before the caller is told it timed out.
    public static let replyTimeout: TimeInterval = 15

    /// A rate (CPU, network, disk) needs two readings. A reading older than this is stale, and a request that finds it so
    /// takes one, waits `primeGap`, and takes another.
    public static let ratesStaleAfter: TimeInterval = 10
    public static let primeGap: TimeInterval = 1

    /// The socket, in Anode's own folder (uninstalling removes the folder, and with it the socket).
    public static func socketPath(support: String) -> String { support + "/api.sock" }
}

/// Who is on the other end of a connection, where the system says. The name goes in `api.log` beside what they changed.
public struct LocalAPIPeer: Equatable {
    public var pid: Int32?
    public var name: String?
    public init(pid: Int32? = nil, name: String? = nil) { self.pid = pid; self.name = name }
}

public struct LocalAPIRequest: Equatable {
    /// Upper case.
    public var method: String
    /// The path without its query.
    public var path: String
    public var query: [String: String]
    /// Names in lower case.
    public var headers: [String: String]
    public var body: Data

    public init(method: String, path: String, query: [String: String] = [:],
                headers: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
    }
}

public struct LocalAPIResponse: Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) { self.status = status; self.body = body }

    /// A JSON reply. Every value goes through `LocalAPIJSON.sanitised`, so a reading that is not a number is `null` and
    /// the reply is still valid JSON.
    public static func json(_ object: Any, status: Int = 200) -> LocalAPIResponse {
        LocalAPIResponse(status: status, body: LocalAPIJSON.data(object))
    }

    /// The short code of an error reply, nil for any other.
    public var errorCode: String? {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]).flatMap { ($0["error"] as? [String: Any])?["code"] as? String }
    }

    /// `{"error":{"code":…,"message":…}}`: a short code for a program and a plain sentence for a person.
    public static func failure(status: Int, code: String, message: String) -> LocalAPIResponse {
        json(["error": ["code": code, "message": message]], status: status)
    }
}

/// A refusal travels as the failure half of a `Result` (the router's), so it is an `Error`.
extension LocalAPIResponse: Error {}

public enum LocalAPIParse: Equatable {
    /// Not all of it has arrived.
    case needMore
    case request(LocalAPIRequest)
    /// Cannot be a request, and never will be: answer with this and close.
    case reject(LocalAPIResponse)
}

public enum LocalAPIHTTP {
    public static let maxHeaderBytes = 16_384
    public static let maxBodyBytes = 16_384

    private static let separator = Data("\r\n\r\n".utf8)

    /// Read one request from what has arrived so far. Called again with more bytes while it says `needMore`.
    public static func parse(_ buffer: Data) -> LocalAPIParse {
        guard let end = buffer.range(of: separator) else {
            return buffer.count > maxHeaderBytes ? .reject(refusal(431, "headers_too_large", "The request's headers are too large."))
                                                 : .needMore
        }
        guard end.lowerBound <= maxHeaderBytes else {
            return .reject(refusal(431, "headers_too_large", "The request's headers are too large."))
        }
        let head = buffer[buffer.startIndex..<end.lowerBound]
        // A NUL has no place in a request line or a header, and is how a lazy reader gets two readings of one request.
        guard !head.contains(0), let text = String(data: head, encoding: .utf8) else {
            return .reject(refusal(400, "bad_request", "The request could not be read."))
        }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard requestLine.count == 3, requestLine[2] == "HTTP/1.1" || requestLine[2] == "HTTP/1.0",
              !requestLine[0].isEmpty, requestLine[1].hasPrefix("/") else {
            return .reject(refusal(400, "bad_request", "The request line could not be read."))
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else {
                return .reject(refusal(400, "bad_request", "A header could not be read."))
            }
            let name = line[line.startIndex..<colon].lowercased()
            // A name with a space in it is not a name; some readers skip it and others use it.
            guard !name.contains(" ") else { return .reject(refusal(400, "bad_request", "A header could not be read.")) }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // Chunked bodies are not supported, and a request that has both framings is how requests get smuggled.
        guard headers["transfer-encoding"] == nil else {
            return .reject(refusal(400, "bad_request", "Transfer-Encoding is not supported."))
        }
        var length = 0
        if let raw = headers["content-length"] {
            guard let n = Int(raw), n >= 0 else { return .reject(refusal(400, "bad_request", "Content-Length is not a number.")) }
            guard n <= maxBodyBytes else { return .reject(refusal(413, "body_too_large", "The request's body is too large.")) }
            length = n
        }
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return .needMore }
        let body = Data(buffer[bodyStart..<(bodyStart + length)])

        let target = String(requestLine[1])
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var query: [String: String] = [:]
        if parts.count == 2 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                query[key] = kv.count == 2 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            }
        }
        return .request(LocalAPIRequest(method: String(requestLine[0]).uppercased(), path: String(parts[0]),
                                        query: query, headers: headers, body: body))
    }

    /// The bytes to send. One reply per connection, and never a header that invites a web page: no CORS, ever.
    public static func serialize(_ r: LocalAPIResponse) -> Data {
        var head = "HTTP/1.1 \(r.status) \(statusText(r.status))\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(r.body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8) + r.body
    }

    private static func refusal(_ status: Int, _ code: String, _ message: String) -> LocalAPIResponse {
        .failure(status: status, code: code, message: message)
    }

    private static func statusText(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 431: return "Request Header Fields Too Large"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return "Status"
        }
    }
}

/// JSON out, safely. `JSONSerialization` RAISES on NaN and infinity, which a reading that is not a number (time left on the
/// charger, a rate with nothing under it) really is; the app would fall over answering a question. Unknown is `null`.
public enum LocalAPIJSON {

    /// `value` with every non-finite number and every nil replaced by `NSNull`, all the way down.
    public static func sanitised(_ value: Any) -> Any {
        if let d = value as? [String: Any] { return d.mapValues { sanitised($0) } }
        if let a = value as? [Any] { return a.map { sanitised($0) } }
        if value is NSNull { return value }
        // An Optional boxed in Any: its payload, or null.
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            guard let some = mirror.children.first?.value else { return NSNull() }
            return sanitised(some)
        }
        if let n = value as? NSNumber {
            // Booleans are NSNumbers too, and are never floats here.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n }
            guard CFNumberIsFloatType(n) else { return n }
            return n.doubleValue.isFinite ? shortest(n.doubleValue) : NSNull()
        }
        if let d = value as? Double { return d.isFinite ? shortest(d) : NSNull() }
        if let f = value as? Float { return f.isFinite ? shortest(Double(f)) : NSNull() }
        if let date = value as? Date { return ISO8601DateFormatter().string(from: date) }
        return value
    }

    /// A number written the way a person would: 78.6, not 78.599999999999994. `JSONSerialization` writes a Double with seventeen
    /// digits, so it goes through a decimal made from the shortest text that reads back as the same Double.
    private static func shortest(_ d: Double) -> Any {
        Decimal(string: "\(d)").map { NSDecimalNumber(decimal: $0) } ?? d
    }

    /// The bytes of `object` as JSON, keys sorted so a reply reads the same each time. An object JSON cannot hold gives an
    /// error body and not a crash.
    public static func data(_ object: Any) -> Data {
        let clean = sanitised(object)
        if JSONSerialization.isValidJSONObject(clean),
           let data = try? JSONSerialization.data(withJSONObject: clean, options: [.sortedKeys]) {
            return data
        }
        return Data(#"{"error":{"code":"internal","message":"The reply could not be written."}}"#.utf8)
    }
}
