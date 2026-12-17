import Foundation

/// The key the Mac uses to open Spotlight, read from the person's own keyboard shortcuts so the bar's Search button does
/// what their shortcut does.
public struct SearchHotKey: Equatable {
    public var keyCode: UInt16
    /// The modifier flags as the system stores them (the same bits `NSEvent.ModifierFlags` and `CGEventFlags` use).
    public var modifiers: UInt64

    public init(keyCode: UInt16, modifiers: UInt64) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Command-Space: what macOS ships with.
    public static let standard = SearchHotKey(keyCode: 49, modifiers: 0x100000)

    /// The shortcut for Spotlight (id 64), else the one for the Finder search window (id 65), from the
    /// `AppleSymbolicHotKeys` table of `com.apple.symbolichotkeys`. No table, or no entry for 64, is the standard
    /// Command-Space; a shortcut the person switched off is skipped; with both off there is no key to press (nil).
    public static func resolve(_ table: [String: Any]?) -> SearchHotKey? {
        guard let table else { return .standard }
        for id in ["64", "65"] {
            guard let entry = table[id] as? [String: Any] else {
                if id == "64" { return .standard }
                continue
            }
            if (entry["enabled"] as? Bool) == false || (entry["enabled"] as? Int) == 0 { continue }
            guard let value = entry["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [Any], parameters.count >= 3,
                  let code = (parameters[1] as? NSNumber)?.intValue, let mods = (parameters[2] as? NSNumber)?.uint64Value,
                  code >= 0, code < 0xFFFF else { continue }
            return SearchHotKey(keyCode: UInt16(code), modifiers: mods)
        }
        return nil
    }
}

/// Facts about the Trash that need no Trash to test.
public enum TaskbarTrash {
    /// The Trash folder is full when its directory entry is bigger than an empty one (64 bytes on APFS, growing by 32 for
    /// each item): the folder's contents cannot be listed without a permission, but its size can be read.
    public static func isFull(directorySize: Int64) -> Bool { directorySize > 64 }

    public static func symbolName(isFull: Bool) -> String { isFull ? "trash.fill" : "trash" }
}

/// What the red count on a bar icon says. The Dock hands over the count as text ("2", "1,234", or a word or a dot for apps that
/// use those); the pill is small, so a long count is shortened to a form that still says how many, never cut mid-number.
public enum TaskbarBadge {
    public static func text(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let n = Int(digits) else { return String(trimmed.prefix(3)) }
        switch n {
        case ..<1000: return String(n)
        case ..<10_000: let tenths = n / 100; return tenths % 10 == 0 ? "\(tenths / 10)k" : "\(tenths / 10).\(tenths % 10)k"
        case ..<100_000: return "\(n / 1000)k"
        default: return "99k+"
        }
    }
}
