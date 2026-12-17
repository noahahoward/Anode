import Foundation

/// The Dock's list of pinned apps (`persistent-apps` in `com.apple.dock`), read and written. A protocol so reordering is
/// tested without a Dock.
public protocol DockPinnedStore: AnyObject {
    /// The pinned entries as the Dock stores them, in order; nil when they cannot be read.
    func pinnedApps() -> [[String: Any]]?
    func savePinnedApps(_ apps: [[String: Any]])
    /// A copy of the list as it was, kept before every change so the person's own arrangement can always be brought back.
    func backUp(_ apps: [[String: Any]])
    func restartDock()
}

/// Reordering the bar reorders the real Dock: the pinned apps are moved within the Dock's own list. Entries are only ever
/// moved, never built or dropped, so nothing the person pinned can be lost by a drag.
public enum TaskbarReorder {

    static let finderPath = "/System/Library/CoreServices/Finder.app"

    /// The path of the app a pinned entry names, or nil for an entry with no file behind it (a spacer, a folder stack with
    /// no URL, anything the Dock stores differently).
    public static func path(of entry: [String: Any]) -> String? {
        guard let tile = entry["tile-data"] as? [String: Any], let file = tile["file-data"] as? [String: Any],
              let raw = file["_CFURLString"] as? String, !raw.isEmpty else { return nil }
        return normalized(raw)
    }

    static func normalized(_ raw: String) -> String {
        if raw.hasPrefix("file:"), let url = URL(string: raw) { return url.standardizedFileURL.path }
        return URL(fileURLWithPath: raw).standardizedFileURL.path
    }

    /// Where the app `moving` goes in a list whose entries have these `paths`: `to` is a place in the list as it is now (0 is
    /// the front, `paths.count` the end) and is the place just before the app `before` names, or the end when `before` is nil
    /// or is not pinned (the running apps that are not pinned cannot be placed). Nil when nothing would change: `moving` is
    /// not pinned, or it already sits there.
    public static func placement(paths: [String?], moving: String, before: String?) -> (from: Int, to: Int)? {
        guard let from = paths.firstIndex(where: { $0 == moving }) else { return nil }
        // The Finder is always the first thing on the Dock and is not one of the pinned apps: before it is the very front.
        let to = before == finderPath ? 0 : before.flatMap { target in paths.firstIndex(where: { $0 == target }) } ?? paths.count
        if to == from || to == from + 1 { return nil }
        return (from, to)
    }

    /// `array` with the element at `from` taken out and put at the place `to` named in the original list.
    public static func moved<T>(_ array: [T], from: Int, to: Int) -> [T] {
        var copy = array
        let item = copy.remove(at: from)
        copy.insert(item, at: to > from ? to - 1 : to)
        return copy
    }

    /// Move the pinned app at `app` to just before the pinned app at `before` (the end when nil): back the list up, write it
    /// in its new order, and restart the Dock, which reads it only when it starts. False when there was nothing to do.
    @discardableResult
    public static func move(app: URL, before: URL?, in store: DockPinnedStore) -> Bool {
        guard let pinned = store.pinnedApps() else { return false }
        let paths = pinned.map(path(of:))
        guard let place = placement(paths: paths, moving: normalized(app.path), before: before.map { normalized($0.path) })
        else { return false }
        store.backUp(pinned)
        store.savePinnedApps(moved(pinned, from: place.from, to: place.to))
        store.restartDock()
        return true
    }

    /// The same move applied to a list of items the bar holds, so the bar shows the new order at once without waiting for
    /// the Dock to restart. `urls` is each item's app path (nil for items that are not apps).
    public static func reordered<T>(_ items: [T], urls: [URL?], moving: URL, before: URL?) -> [T] {
        let paths = urls.map { $0.map { normalized($0.path) } }
        guard let place = placement(paths: paths, moving: normalized(moving.path), before: before.map { normalized($0.path) })
        else { return items }
        return moved(items, from: place.from, to: place.to)
    }

    // ── Pinning ─────────────────────────────────────────────────────────────

    /// The entry the Dock keeps for an app or a folder: what the Dock writes itself (`file-tile` for an app, `directory-tile` for a
    /// folder), with the file's address and its name. The Dock fills in the rest when it restarts.
    public static func entry(for url: URL, label: String, isFolder: Bool) -> [String: Any] {
        let address = url.standardizedFileURL.absoluteString
        var tile: [String: Any] = [
            "file-data": ["_CFURLString": address.hasSuffix("/") ? address : address + "/", "_CFURLStringType": 15] as [String: Any],
            "file-label": label,
            "file-type": isFolder ? 2 : 41,
        ]
        if isFolder {
            tile["arrangement"] = 1; tile["displayas"] = 0; tile["showas"] = 0; tile["preferreditemsize"] = -1
        }
        return ["tile-data": tile, "tile-type": isFolder ? "directory-tile" : "file-tile"]
    }

    /// `pinned` with the app at `app` added just before the pinned app at `before` (the end when nil or not pinned). Unchanged when
    /// it is already pinned: the Dock never holds an app twice.
    public static func pinned(_ pinned: [[String: Any]], adding app: URL, label: String, before: URL?) -> [[String: Any]] {
        let paths = pinned.map(path(of:))
        guard !paths.contains(where: { $0 == normalized(app.path) }) else { return pinned }
        var copy = pinned
        let at = before.flatMap { target in paths.firstIndex(where: { $0 == normalized(target.path) }) } ?? copy.count
        copy.insert(entry(for: app, label: label, isFolder: false), at: at)
        return copy
    }

    /// Pin an app: back the list up, write it with the app added, and restart the Dock. False when it was pinned already.
    @discardableResult
    public static func pin(app: URL, label: String, before: URL?, in store: DockPinnedStore) -> Bool {
        guard let current = store.pinnedApps() else { return false }
        let next = pinned(current, adding: app, label: label, before: before)
        guard next.count != current.count else { return false }
        store.backUp(current)
        store.savePinnedApps(next)
        store.restartDock()
        return true
    }

    /// `pinned` without the app at `app`. Unchanged when it is not pinned.
    public static func pinned(_ pinned: [[String: Any]], removing app: URL) -> [[String: Any]] {
        let target = normalized(app.path)
        return pinned.filter { path(of: $0) != target }
    }

    /// Take an app off the Dock's pinned list: back the list up, write it without the app, and restart the Dock. False when
    /// the app was not pinned (a recent or running-only app, or a folder), so nothing was changed.
    @discardableResult
    public static func unpin(app: URL, in store: DockPinnedStore) -> Bool {
        guard let current = store.pinnedApps() else { return false }
        let next = pinned(current, removing: app)
        guard next.count != current.count else { return false }
        store.backUp(current)
        store.savePinnedApps(next)
        store.restartDock()
        return true
    }
}
