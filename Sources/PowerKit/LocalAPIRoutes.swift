import Foundation

// The local API's paths, and what each one is allowed to carry. A request that is not exactly one of these is refused here,
// before anything in the app is asked: a path that is not listed, a method it does not take, a body that is not what the
// route reads. The rest of the API only ever sees a `LocalAPIRoute` that already passed.
//
// The changes are the short list the owner agreed to (charge limit, Charge to Full, Soft Drain, Ready By, Keep Awake), and
// no more. Always Stay Awake is not on it, and asking for it is refused by name.

public enum LocalAPIRoute: Equatable {
    case index, status, battery, charger, system, metrics, charge, keepAwake, settings
    case apps(limit: Int)
    case setChargeLimit(percent: Int)
    case setChargeFull(on: Bool)
    case setSoftDrain(on: Bool)
    /// `minutesAfterMidnight` nil: keep the time Anode already has.
    case setReadyBy(on: Bool, minutesAfterMidnight: Int?)
    /// `on` is Never Sleep; `minutes` nil is until it is switched off.
    case setKeepAwake(on: Bool, minutes: Int?)

    /// A route that changes something, so it needs "Let other programs change charge and Keep Awake settings".
    public var isChange: Bool {
        switch self {
        case .setChargeLimit, .setChargeFull, .setSoftDrain, .setReadyBy, .setKeepAwake: return true
        default: return false
        }
    }
}

public enum LocalAPIRouter {

    public typealias Routed = Result<LocalAPIRoute, LocalAPIResponse>

    public static let defaultAppsLimit = 10
    public static let appsLimitRange = 1...100
    /// The durations Keep Awake offers, in minutes (`KeepAwakeDuration`, without "until I turn it off").
    public static let keepAwakeMinutes = [15, 60, 240]

    /// Every path the API answers, with the one method each takes. Kept as data so the command and the Claude connector can
    /// be checked against it: nothing the router accepts may be out of their reach.
    public static let table: [(method: String, path: String)] = [
        ("GET", "/v1"), ("GET", "/v1/status"), ("GET", "/v1/battery"), ("GET", "/v1/charger"), ("GET", "/v1/system"),
        ("GET", "/v1/apps"), ("GET", "/v1/metrics"), ("GET", "/v1/charge"), ("GET", "/v1/keep-awake"),
        ("GET", "/v1/settings"),
        ("PUT", "/v1/charge/limit"), ("POST", "/v1/charge/full"), ("POST", "/v1/charge/soft-drain"),
        ("PUT", "/v1/charge/ready-by"), ("PUT", "/v1/keep-awake"),
    ]

    public static func route(_ r: LocalAPIRequest) -> Result<LocalAPIRoute, LocalAPIResponse> {
        let onThisPath = table.filter { $0.path == r.path }
        guard !onThisPath.isEmpty else {
            return .failure(.failure(status: 404, code: "not_found", message: "There is no \(r.path). GET /v1 lists what there is."))
        }
        guard onThisPath.contains(where: { $0.method == r.method }) else {
            let takes = onThisPath.map(\.method).joined(separator: " or ")
            return .failure(.failure(status: 405, code: "method_not_allowed", message: "\(r.path) takes \(takes)."))
        }
        switch (r.method, r.path) {
        case ("GET", "/v1"): return .success(.index)
        case ("GET", "/v1/status"): return .success(.status)
        case ("GET", "/v1/battery"): return .success(.battery)
        case ("GET", "/v1/charger"): return .success(.charger)
        case ("GET", "/v1/system"): return .success(.system)
        case ("GET", "/v1/metrics"): return .success(.metrics)
        case ("GET", "/v1/charge"): return .success(.charge)
        case ("GET", "/v1/keep-awake"): return .success(.keepAwake)
        case ("GET", "/v1/settings"): return .success(.settings)
        case ("GET", "/v1/apps"):
            guard let raw = r.query["limit"] else { return .success(.apps(limit: defaultAppsLimit)) }
            guard let n = Int(raw), appsLimitRange.contains(n) else {
                return .failure(bad("limit must be a whole number from \(appsLimitRange.lowerBound) to \(appsLimitRange.upperBound)."))
            }
            return .success(.apps(limit: n))
        case ("PUT", "/v1/charge/limit"):
            return object(r).flatMap { (body: [String: Any]) -> Routed in
                guard let n = whole(body["percent"]), Settings.chargeLimitRange.contains(n) else {
                    return .failure(bad("percent must be a whole number from \(Settings.chargeLimitRange.lowerBound) "
                                        + "to \(Settings.chargeLimitRange.upperBound)."))
                }
                return .success(.setChargeLimit(percent: n))
            }
        case ("POST", "/v1/charge/full"):
            return object(r).flatMap { (body: [String: Any]) -> Routed in on(body).map { LocalAPIRoute.setChargeFull(on: $0) } }
        case ("POST", "/v1/charge/soft-drain"):
            return object(r).flatMap { (body: [String: Any]) -> Routed in on(body).map { LocalAPIRoute.setSoftDrain(on: $0) } }
        case ("PUT", "/v1/charge/ready-by"):
            return object(r).flatMap { (body: [String: Any]) -> Routed in
                on(body).flatMap { (isOn: Bool) -> Routed in
                    guard let time = body["time"] else { return .success(.setReadyBy(on: isOn, minutesAfterMidnight: nil)) }
                    guard let text = time as? String, let minutes = minutesAfterMidnight(text) else {
                        return .failure(bad("time must be HH:MM, 24-hour, such as \"07:00\"."))
                    }
                    return .success(.setReadyBy(on: isOn, minutesAfterMidnight: minutes))
                }
            }
        case ("PUT", "/v1/keep-awake"):
            return object(r).flatMap { (body: [String: Any]) -> Routed in
                guard let mode = body["mode"] as? String else { return .failure(bad("mode must be \"off\" or \"never-sleep\".")) }
                switch mode {
                case "off":
                    return .success(.setKeepAwake(on: false, minutes: nil))
                case "never-sleep":
                    guard let raw = body["minutes"] else { return .success(.setKeepAwake(on: true, minutes: nil)) }
                    guard let n = whole(raw), keepAwakeMinutes.contains(n) else {
                        return .failure(bad("minutes must be \(keepAwakeMinutes.map(String.init).joined(separator: ", ")), or left out."))
                    }
                    return .success(.setKeepAwake(on: true, minutes: n))
                case "always-awake":
                    return .failure(.failure(status: 400, code: "not_offered",
                                             message: "Always Stay Awake cannot be started or ended through the API."))
                default:
                    return .failure(bad("mode must be \"off\" or \"never-sleep\"."))
                }
            }
        default:
            return .failure(.failure(status: 404, code: "not_found", message: "There is no \(r.path)."))
        }
    }

    // ── Reading a body ──────────────────────────────────────────────────────

    private static func bad(_ message: String) -> LocalAPIResponse {
        .failure(status: 400, code: "bad_request", message: message)
    }

    private static func object(_ r: LocalAPIRequest) -> Result<[String: Any], LocalAPIResponse> {
        guard let any = try? JSONSerialization.jsonObject(with: r.body), let dict = any as? [String: Any] else {
            return .failure(bad("The body must be a JSON object."))
        }
        return .success(dict)
    }

    /// `"on": true|false`, and nothing else: not "yes", not 1.
    private static func on(_ body: [String: Any]) -> Result<Bool, LocalAPIResponse> {
        guard let n = body["on"] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            return .failure(bad("on must be true or false."))
        }
        return .success(n.boolValue)
    }

    /// A JSON number that is a whole number: not a string, not a boolean, not 80.5.
    static func whole(_ any: Any?) -> Int? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d == d.rounded(), abs(d) < 1_000_000 else { return nil }
        return Int(d)
    }

    /// "HH:MM", two digits each, 00:00 to 23:59.
    static func minutesAfterMidnight(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              parts[0].allSatisfy { $0.isASCII && $0.isNumber }, parts[1].allSatisfy { $0.isASCII && $0.isNumber },
              let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }
}
