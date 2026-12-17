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
        case .showInFinder:
            guard let url = item.url else { return false }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return true
        }
    }
}
