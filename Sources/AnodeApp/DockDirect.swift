import AppKit
import PowerKit

/// Carries out the Dock menu entries `DockDirectAction` names, without opening the real Dock's menu.
enum DockDirect {
    /// True when it was done; false when it could not be (the app is not running, no URL), and the caller falls back to the
    /// real menu.
    @discardableResult
    static func perform(_ action: DockDirectAction, for item: TaskbarItem) -> Bool {
        let app = item.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        switch action {
        case .quit:
            return app?.terminate() ?? false
        case .forceQuit:
            return app?.forceTerminate() ?? false
        case .hide:
            return app?.hide() ?? false
        case .hideOthers:
            guard let app else { return false }
            for other in NSWorkspace.shared.runningApplications
            where other.activationPolicy == .regular && other.processIdentifier != app.processIdentifier {
                other.hide()
            }
            return true
        case .open:
            // Only an app: a folder's or the Trash's "Open" is theirs, and an app already running has no such entry.
            guard item.kind == .app, app == nil, let url = item.url else { return false }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        case .raiseWindow(let title):
            guard let app, let window = windows(of: app).first(where: { $0.title == title }) else { return false }
            // As choosing it in the real menu does: bring the app forward, un-minimise the window, put it on top.
            AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            app.activate()
            AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            return true
        case .pin, .unpin:
            return false   // changes the Dock's pinned list; the bar does it, since it also redraws (see TaskbarSurface)
        case .showInFinder:
            guard let url = item.url else { return false }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return true
        }
    }

    /// The app's windows by title, through accessibility.
    private static func windows(of app: NSRunningApplication) -> [(title: String, element: AXUIElement)] {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw) == .success,
              let list = raw as? [AXUIElement] else { return [] }
        return list.compactMap { element in
            var title: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title) == .success,
                  let name = title as? String else { return nil }
            return (name, element)
        }
    }
}
