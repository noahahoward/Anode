import AppKit
import PowerKit

protocol SearchOpener { func open() }
protocol TrashRecycler { func recycle(_ urls: [URL]) -> Bool }

/// What a click or a drop on the bar does, with the system parts behind protocols and closures so it is tested with fakes.
final class TaskbarActions {
    private let search: SearchOpener
    private let trash: TrashRecycler
    private let openWith: ([URL], URL) -> Void

    init(search: SearchOpener = LiveSearchOpener(), trash: TrashRecycler = LiveTrashRecycler(),
         openWith: @escaping ([URL], URL) -> Void = TaskbarActions.liveOpenWith) {
        self.search = search
        self.trash = trash
        self.openWith = openWith
    }

    func searchPressed() { search.open() }

    /// Files dropped on `item`: on the Trash they are moved to it; on an app they are opened with it. Anywhere else, not
    /// taken.
    func drop(_ urls: [URL], on item: TaskbarItem?) -> Bool {
        guard let item, !urls.isEmpty else { return false }
        switch item.kind {
        case .trash: return trash.recycle(urls)
        case .app:
            guard let app = item.url else { return false }
            openWith(urls, app)
            return true
        default: return false
        }
    }

    static func liveOpenWith(_ urls: [URL], _ app: URL) {
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Presses the person's own Spotlight shortcut, as typed: the system's search has no app to open or call.
final class LiveSearchOpener: SearchOpener {
    func open() {
        let defaults = UserDefaults(suiteName: "com.apple.symbolichotkeys")
        let table = defaults?.dictionary(forKey: "AppleSymbolicHotKeys")
        guard let key = SearchHotKey.resolve(table) else {
            FeatureLog.append("taskbar.log", "search: the Spotlight shortcuts are both switched off")
            return
        }
        let flags = CGEventFlags(rawValue: key.modifiers)
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key.keyCode, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}

final class LiveTrashRecycler: TrashRecycler {
    func recycle(_ urls: [URL]) -> Bool {
        NSWorkspace.shared.recycle(urls) { _, error in
            if let error { FeatureLog.append("taskbar.log", "recycle failed: \(error.localizedDescription)") }
        }
        return true
    }
}

/// Facts read from the system for the bar.
enum TaskbarSystem {
    /// Is the Trash holding anything? Its size, not its listing (listing it needs a permission).
    static func trashIsFull() -> Bool {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".Trash")
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber else { return false }
        return TaskbarTrash.isFull(directorySize: size.int64Value)
    }

    /// The titles of the minimized windows of these apps, read through Accessibility (the bar already has it), so which windows are a
    /// hidden app's does not depend on Screen Recording, which is what the window list's titles need.
    /// `complete` is false when any of those apps did not answer, so what is missing is not known to be absent.
    static func minimizedTitles(ofApps bundleIDs: Set<String>) -> (titles: Set<String>, complete: Bool) {
        guard !bundleIDs.isEmpty else { return ([], true) }
        var titles: Set<String> = []
        var complete = true
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, bundleIDs.contains(id) else { continue }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.3)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { complete = false; continue }
            for window in windows {
                var minimized: CFTypeRef?, title: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
                guard result == .success else {
                    // A window with no such attribute (a palette) is not minimized; any other failure is not known to be absent.
                    if result != .attributeUnsupported && result != .noValue { complete = false }
                    continue
                }
                guard (minimized as? Bool) == true else { continue }
                let read = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                if read == .success, let text = title as? String {
                    titles.insert(text)
                } else if read == .noValue || read == .attributeUnsupported {
                    titles.insert("")   // a window with no title is listed by the Dock with an empty one
                } else {
                    complete = false
                }
            }
        }
        return (titles, complete)
    }

    /// The app icon and the window number of each minimized window the Dock lists: those items have no URL, only the window's
    /// title, so the title is matched against the window list (one query for all). A window that is not on screen is preferred
    /// to a visible one of the same title ("Untitled" is in every document app).
    static func minimizedWindows(for items: [TaskbarItem]) -> [String: (icon: NSImage, id: CGWindowID, bundleID: String?, owners: Set<String>)] {
        let wanted = Set(items.filter { $0.kind == .minimizedWindow }.map(\.title))
        guard !wanted.isEmpty else { return [:] }
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [String: (icon: NSImage, id: CGWindowID, bundleID: String?, offScreen: Bool)] = [:]
        // Every app that has a window of that title, on screen or not: a title two apps share cannot tell whose tile it is.
        var owners: [String: Set<String>] = [:]
        for entry in info {
            guard let title = entry[kCGWindowName as String] as? String, wanted.contains(title),
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let number = entry[kCGWindowNumber as String] as? Int,
                  let app = NSRunningApplication(processIdentifier: pid), let icon = app.icon else { continue }
            if let id = app.bundleIdentifier { owners[title, default: []].insert(id) }
            let offScreen = (entry[kCGWindowIsOnscreen as String] as? Bool) != true
            if let have = out[title], have.offScreen || !offScreen { continue }
            out[title] = (icon, CGWindowID(number), app.bundleIdentifier, offScreen)
        }
        return out.reduce(into: [:]) { $0[$1.key] = ($1.value.icon, $1.value.id, $1.value.bundleID, owners[$1.key] ?? []) }
    }
}
