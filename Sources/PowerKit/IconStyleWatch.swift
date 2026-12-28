import Foundation

/// Notices that the person changed macOS's icon style (default, dark, clear, tinted and its colour) or the light/dark appearance,
/// so pictures kept from before can be dropped and asked for again. It looks at most once a second: the style is read from the
/// global preferences, and a bar that redraws often must not read them every time.
public struct IconStyleWatch {
    public static let interval: TimeInterval = 1
    private var token: String?
    private var lastLook = Date.distantPast

    public init() {}

    /// True when `token()` differs from the one last seen. The first look only remembers it (nothing was kept before it).
    public mutating func changed(now: Date = Date(), token current: () -> String) -> Bool {
        guard now.timeIntervalSince(lastLook) >= Self.interval else { return false }
        lastLook = now
        let value = current()
        defer { token = value }
        guard let token else { return false }
        return token != value
    }

    /// The icon style as macOS keeps it: the theme, the tint colour and the appearance, from the global preferences.
    public static func currentToken() -> String {
        let keys = ["AppleIconAppearanceTheme", "AppleIconAppearanceTintColor", "AppleInterfaceStyle", "AppleAccentColor"]
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return keys.map { key in
            let value = CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            return "\(key)=\(value.map { "\($0)" } ?? "-")"
        }.joined(separator: ";")
    }
}
