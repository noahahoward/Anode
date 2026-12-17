import Foundation

public enum DockOrientation: String, CaseIterable {
    case bottom, left, right
}

/// Where `com.apple.dock` is read from: the person's own preferences when live, a dictionary in the tests.
public protocol DockPreferenceSource {
    func value(forKey key: String) -> Any?
}

/// The person's own Dock settings, as the Dock replica follows them. A key that is not set has the real Dock's default,
/// so the replica looks like the Dock would on a Mac that never changed it.
public struct DockPreferences: Equatable {
    public var tileSize: Int
    public var largeSize: Int
    public var magnification: Bool
    public var orientation: DockOrientation
    public var showRecents: Bool
    public var minimizeEffect: String
    /// The person's own auto-hide and its delay in seconds: while Anode hides the real Dock these come from Anode's record
    /// of what the person had, not from the real Dock's preferences (which Anode has set to hidden).
    public var autohide: Bool
    public var autohideDelay: Double

    public static let defaultTileSize = 64
    public static let defaultLargeSize = 128

    public init(tileSize: Int = defaultTileSize, largeSize: Int = defaultLargeSize, magnification: Bool = false,
                orientation: DockOrientation = .bottom, showRecents: Bool = true, minimizeEffect: String = "genie",
                autohide: Bool = false, autohideDelay: Double = 0) {
        self.tileSize = tileSize
        self.largeSize = largeSize
        self.magnification = magnification
        self.orientation = orientation
        self.showRecents = showRecents
        self.minimizeEffect = minimizeEffect
        self.autohide = autohide
        self.autohideDelay = autohideDelay
    }

    /// Tile sizes the real Dock accepts.
    public static let tileRange: ClosedRange<Int> = 16...128

    public static func read(from source: DockPreferenceSource, record: TaskbarDockRecord?) -> DockPreferences {
        func number(_ key: String) -> Double? { (source.value(forKey: key) as? NSNumber)?.doubleValue }
        func flag(_ key: String, _ fallback: Bool) -> Bool { (source.value(forKey: key) as? NSNumber)?.boolValue ?? fallback }
        var p = DockPreferences()
        if let t = number("tilesize") { p.tileSize = min(max(Int(t.rounded()), tileRange.lowerBound), tileRange.upperBound) }
        if let l = number("largesize") { p.largeSize = min(max(Int(l.rounded()), tileRange.lowerBound), tileRange.upperBound) }
        p.magnification = flag("magnification", false)
        p.orientation = (source.value(forKey: "orientation") as? String).flatMap(DockOrientation.init(rawValue:)) ?? .bottom
        p.showRecents = flag("show-recents", true)
        p.minimizeEffect = (source.value(forKey: "mineffect") as? String) ?? "genie"
        if let record {
            p.autohide = record.autohide ?? false
            p.autohideDelay = record.autohideDelay ?? 0
        } else {
            p.autohide = flag("autohide", false)
            p.autohideDelay = number("autohide-delay") ?? 0
        }
        return p
    }
}
