import Foundation

/// The `anode` command's link: `~/.local/bin/anode` pointing at the command inside the app.
///
/// In the person's own folder, so nothing here needs a password (a link in /usr/local/bin would). It is only ever made, or
/// removed, when the person presses the button for it, and it never replaces or removes anything that is not exactly Anode's own
/// link: a real file there, or a link to something else, is somebody's and is left alone. Uninstalling removes it, and only when
/// it points into the app being uninstalled, so the test copy's uninstall can never take the link of the person's own install.
public enum LocalAPICommandLinkError: Error, Equatable {
    case somethingElseIsThere
    case cannotWrite
}

public enum LocalAPICommandLink {

    public enum State: Equatable {
        case notAdded
        case added
        /// What is at the link's path instead: where a link of another program points, or "a file".
        case somethingElseIsThere(String)
    }

    public static func linkPath(home: String) -> String { home + "/.local/bin/anode" }

    /// The command inside an app bundle.
    public static func bundleCommand(bundlePath: String) -> String { bundlePath + "/Contents/MacOS/anode" }

    public static func state(home: String, bundleCommand: String) -> State {
        let path = linkPath(home: home)
        guard let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType else { return .notAdded }
        guard type == .typeSymbolicLink, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else {
            return .somethingElseIsThere("a file")
        }
        return target == bundleCommand ? .added : .somethingElseIsThere(target)
    }

    /// Makes the link (and `~/.local/bin` if it is missing). Already there is success.
    public static func add(home: String, bundleCommand: String) -> Result<Void, LocalAPICommandLinkError> {
        switch state(home: home, bundleCommand: bundleCommand) {
        case .added: return .success(())
        case .somethingElseIsThere: return .failure(.somethingElseIsThere)
        case .notAdded:
            let fm = FileManager.default
            do {
                try fm.createDirectory(atPath: (linkPath(home: home) as NSString).deletingLastPathComponent,
                                       withIntermediateDirectories: true)
                try fm.createSymbolicLink(atPath: linkPath(home: home), withDestinationPath: bundleCommand)
                return .success(())
            } catch {
                return .failure(.cannotWrite)
            }
        }
    }

    /// Removes the link if it is this app's. True when it removed one.
    @discardableResult
    public static func remove(home: String, bundleCommand: String) -> Bool {
        guard state(home: home, bundleCommand: bundleCommand) == .added else { return false }
        return unlink(linkPath(home: home)) == 0
    }

    /// What uninstalling does: removes the link if it points anywhere inside `bundle` (the app being removed). True when it did.
    @discardableResult
    public static func removeIfPointsInto(bundle: String, home: String) -> Bool {
        let path = linkPath(home: home)
        guard let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType,
              type == .typeSymbolicLink, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path),
              target.hasPrefix(bundle.hasSuffix("/") ? bundle : bundle + "/") else { return false }
        return unlink(path) == 0
    }

    /// Is `~/.local/bin` one of the folders in `path` (a PATH)? If not, the command may not be found by name.
    public static func isOnPath(home: String, path: String) -> Bool {
        let want = home + "/.local/bin"
        return path.split(separator: ":").contains { entry in
            let e = String(entry)
            return e == want || e == want + "/" || e == "~/.local/bin" || e == "$HOME/.local/bin"
        }
    }
}
