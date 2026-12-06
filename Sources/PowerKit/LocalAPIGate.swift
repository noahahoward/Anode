import Foundation
import Security

// What stands between a web page and Anode's web address.
//
// The socket needs none of this: only this user's own programs can open it. The web address is a TCP port on 127.0.0.1,
// and a page open in any browser on this Mac can try to reach a port there. Three checks, each of which stops a different
// attack, and each refuses even when the others pass:
//
//   · an `Origin` header: a browser sends one on every cross-site request, and a program never needs to. Any Origin at
//     all is refused, including `null`.
//   · a `Host` that is not this address: a page can point its own name at 127.0.0.1 (DNS rebinding), and then the
//     browser sends that name as Host.
//   · the key: 32 random bytes only a program that can read the owner's files has.
//
// No CORS headers are ever sent, so a browser would not hand a reply to a page even if the three let a request through.

public struct LocalAPIGate {

    private let port: UInt16
    private let key: () -> String?

    /// `key` is asked on every request: "New Key" must stop the old one at once.
    public init(port: UInt16, key: @escaping () -> String?) {
        self.port = port
        self.key = key
    }

    /// nil: let it through. Otherwise the reply to send instead.
    public func check(_ r: LocalAPIRequest) -> LocalAPIResponse? {
        if r.headers["origin"] != nil {
            return .failure(status: 403, code: "origin_refused", message: "Requests from a web page are not accepted.")
        }
        let host = r.headers["host"]
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else {
            return .failure(status: 403, code: "host_refused", message: "This address answers only as 127.0.0.1:\(port).")
        }
        guard let expected = key() else {
            return .failure(status: 503, code: "no_key", message: "Anode has no key for the web address yet. Turn it off and on in Beta Features.")
        }
        guard let given = r.headers["authorization"], Self.constantTimeEquals(given, "Bearer " + expected) else {
            return .failure(status: 401, code: "key_required", message: "Send the key as Authorization: Bearer <key>. Anode's Beta Features section has it.")
        }
        return nil
    }

    /// Time that does not say how many leading characters were right, and does not assume equal lengths.
    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff: UInt8 = x.count == y.count ? 0 : 1
        for i in 0..<max(x.count, y.count) {
            diff |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)
        }
        return diff == 0
    }
}

/// The web address's key, in a file only this user can read, in Anode's own folder (uninstalling removes the folder).
public enum LocalAPIKey {

    public static func path(support: String) -> String { support + "/api-key" }

    /// The key, or nil when there is none or it is not a key (not 64 hex characters).
    public static func load(support: String) -> String? {
        guard let text = try? String(contentsOfFile: path(support: support), encoding: .utf8) else { return nil }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return isKey(key) ? key : nil
    }

    /// The key, made if there is none.
    public static func loadOrCreate(support: String) -> String? {
        load(support: support) ?? replace(support: support)
    }

    /// A new key, written whole or not at all: to a file of its own with the right mode, then moved into place.
    public static func replace(support: String) -> String? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        let fm = FileManager.default
        do { try fm.createDirectory(atPath: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { return nil }
        let final = path(support: support)
        let temp = final + ".\(getpid()).tmp"
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return nil }
        let wrote = Array((key + "\n").utf8).withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) } == key.utf8.count + 1
        close(fd)
        guard wrote, rename(temp, final) == 0 else { unlink(temp); return nil }
        return key
    }

    private static func isKey(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }
}
