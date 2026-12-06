import Foundation

/// The other end of the socket, for the `anode` command, its Claude connector and the tests: one request, one reply.
public enum LocalAPIClient {

    public struct Reply: Equatable {
        public var status: Int
        public var body: Data
        public init(status: Int, body: Data) { self.status = status; self.body = body }
    }

    public enum Failure: Error, Equatable {
        /// Nothing is listening: Anode is not running, or is an older one.
        case notRunning
        case timedOut
        case malformed
    }

    public static func send(method: String, path: String, body: Data?, socketPath: String,
                            timeout: TimeInterval = 20) -> Result<Reply, Failure> {
        guard var addr = FanSocketIO.address(socketPath) else { return .failure(.notRunning) }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return .failure(.notRunning) }
        defer { close(s) }
        FanSocketIO.configure(s, timeout: timeout)
        guard FanSocketIO.withAddress(&addr, { connect(s, $0, $1) }) == 0 else { return .failure(.notRunning) }
        return exchange(fd: s, method: method, path: path, headers: ["Host": "anode"], body: body, timeout: timeout)
    }

    /// Write a request on a connected socket and read the whole reply (the server closes after it).
    static func exchange(fd: Int32, method: String, path: String, headers: [String: String], body: Data?,
                         timeout: TimeInterval) -> Result<Reply, Failure> {
        var head = "\(method) \(path) HTTP/1.1\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body?.count ?? 0)\r\nConnection: close\r\n\r\n"
        guard FanSocketIO.writeAll(fd, Data(head.utf8) + (body ?? Data())) else { return .failure(.notRunning) }
        let deadline = Date().addingTimeInterval(timeout)
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return .failure(.timedOut) }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&p, 1, Int32(min(remaining * 1000, 60_000)))
            if ready == 0 { return .failure(.timedOut) }
            if ready < 0 { if errno == EINTR { continue }; return .failure(.malformed) }
            let n = read(fd, &chunk, chunk.count)
            if n < 0 { return .failure(.malformed) }
            if n == 0 { break }
            received.append(chunk, count: n)
        }
        guard let end = received.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: received[received.startIndex..<end.lowerBound], encoding: .utf8),
              let first = head.components(separatedBy: "\r\n").first else { return .failure(.malformed) }
        let parts = first.split(separator: " ")
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let status = Int(parts[1]) else { return .failure(.malformed) }
        return .success(Reply(status: status, body: Data(received[end.upperBound...])))
    }
}
