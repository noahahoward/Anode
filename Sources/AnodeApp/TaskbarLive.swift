import AppKit
import LocalAuthentication
import PowerKit

// ── Taskbar: the real Dock's preferences, the record, the prompt and the small system helpers ───────────────────────
//
// The Dock's preferences are `com.apple.dock` in the person's own preferences; the Dock reads them when it starts, so a
// change takes effect with a restart of the Dock (`killall Dock`; macOS starts it again by itself and no app or window is
// touched). After a restart the Dock reports a wrong layout for about 15 seconds (measured), which is why the bar waits
// for the Dock's list to settle before it draws.

/// `com.apple.dock`, read and written through CFPreferences.
final class LiveDockSettings: DockSettingsStore {
    private static let domain = "com.apple.dock" as CFString

    private func value(_ key: String) -> CFPropertyList? {
        CFPreferencesAppSynchronize(Self.domain)
        return CFPreferencesCopyAppValue(key as CFString, Self.domain)
    }

    var autohide: Bool? { value("autohide") as? Bool }
    var autohideDelay: Double? { (value("autohide-delay") as? NSNumber)?.doubleValue }

    func apply(autohide: Bool?, autohideDelay: Double?) {
        func set(_ key: String, _ value: CFPropertyList?) {
            CFPreferencesSetAppValue(key as CFString, value, Self.domain)
        }
        set("autohide", autohide.map { $0 as CFBoolean })
        set("autohide-delay", autohideDelay.map { $0 as CFNumber })
        CFPreferencesAppSynchronize(Self.domain)
    }

    /// Does not wait for the command: the main run loop must not turn inside a restart.
    func restartDock() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        p.terminationHandler = { process in FeatureLog.append("taskbar.log", "Dock restarted (status \(process.terminationStatus))") }
        do { try p.run() } catch { FeatureLog.append("taskbar.log", "Dock restart failed: \(error.localizedDescription)") }
    }
}

/// `com.apple.dock` as the Dock replica reads the person's settings.
final class LiveDockPreferenceSource: DockPreferenceSource {
    private static let domain = "com.apple.dock" as CFString

    func value(forKey key: String) -> Any? {
        CFPreferencesAppSynchronize(Self.domain)
        return CFPreferencesCopyAppValue(key as CFString, Self.domain)
    }
}

/// Writes the person's other Dock choices the divider's menu offers (magnification, position, minimize effect). The Dock reads them
/// when it starts, so it is restarted, as it is for the real Dock's own menu.
enum DockPreferenceWriter {
    static func set(_ key: String, _ value: CFPropertyList) {
        let domain = "com.apple.dock" as CFString
        CFPreferencesSetAppValue(key as CFString, value, domain)
        CFPreferencesAppSynchronize(domain)
        LiveDockSettings().restartDock()
    }
}

/// The record, in the app's own preferences (the domain uninstall clears with the rest of the settings, after it has put the
/// Dock back).
final class DefaultsTaskbarRecords: TaskbarRecordStore {
    static let key = "anode.taskbarDockRecord"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> TaskbarDockRecord? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return TaskbarDockRecord.decode(data)
    }

    func save(_ record: TaskbarDockRecord?) {
        if let data = record?.encoded() { defaults.set(data, forKey: Self.key) } else { defaults.removeObject(forKey: Self.key) }
        defaults.synchronize()
    }
}

/// Touch ID or the password, through the system's own prompt. False for anything but a success: a cancel, no way to
/// authenticate on this Mac, an error.
final class LAAuthenticator: Authenticator {
    func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }
}

/// The Dock's pinned apps (`persistent-apps`) as the person's own preferences hold them, for reordering from the bar.
final class LiveDockPinned: DockPinnedStore {
    private static let domain = "com.apple.dock" as CFString
    private static let keepBackups = 5

    func pinnedApps() -> [[String: Any]]? {
        CFPreferencesAppSynchronize(Self.domain)
        return CFPreferencesCopyAppValue("persistent-apps" as CFString, Self.domain) as? [[String: Any]]
    }

    /// The folders and files pinned beside the Trash (`persistent-others`), for their stack settings.
    func pinnedOthers() -> [[String: Any]] {
        CFPreferencesAppSynchronize(Self.domain)
        return (CFPreferencesCopyAppValue("persistent-others" as CFString, Self.domain) as? [[String: Any]]) ?? []
    }

    func savePinnedApps(_ apps: [[String: Any]]) {
        CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFArray, Self.domain)
        CFPreferencesAppSynchronize(Self.domain)
    }

    /// The list as it was, in a file next to Anode's other data, the latest few kept.
    func backUp(_ apps: [[String: Any]]) {
        let fm = FileManager.default
        guard let support = AnodeFiles.applicationSupport?.appendingPathComponent("Anode"),
              let data = try? PropertyListSerialization.data(fromPropertyList: apps, format: .xml, options: 0) else { return }
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let file = support.appendingPathComponent("dock-pinned-apps-\(stamp).plist")
        do { try data.write(to: file) } catch { FeatureLog.append("taskbar.log", "pinned-apps backup failed: \(error.localizedDescription)") }
        let old = ((try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("dock-pinned-apps-") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for stale in old.dropFirst(Self.keepBackups) { try? fm.removeItem(at: stale) }
    }

    func restartDock() { LiveDockSettings().restartDock() }
}
