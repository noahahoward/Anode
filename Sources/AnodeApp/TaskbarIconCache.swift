import AppKit
import PowerKit

/// The app and folder pictures the bar and the Dock replica draw. NSWorkspace gives each in the icon style the person has chosen
/// (tinted, dark, clear), so a picture kept from before a change of style is the wrong one: the cache is emptied when the style
/// changes, instead of living as long as the app does.
final class TaskbarIconCache {
    static let shared = TaskbarIconCache()
    private var images: [String: NSImage] = [:]
    private var watch = IconStyleWatch()

    func image(forFile path: String) -> NSImage {
        if let cached = images[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        images[path] = image
        return image
    }

    /// Looks at the icon style (at most once a second) and drops every picture when it changed. True when it did.
    @discardableResult
    func refreshIfStyleChanged() -> Bool {
        guard watch.changed(token: IconStyleWatch.currentToken) else { return false }
        images.removeAll()
        return true
    }
}
