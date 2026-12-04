import Foundation

/// What this build is, read out of the bundle's Info.plist.
///
/// Settings, the About box and Developer Tools → Anode Stats all say which build
/// is running, and each reading the plist for itself is how three screens come to
/// disagree about it. Takes the dictionary rather than reading `Bundle.main` so it
/// can be tested, and so a `swift run` binary — which has no Info.plist at all —
/// is a case the type handles instead of one it crashes on.
public struct BuildInfo: Equatable {
    public let version: String
    public let build: String
    /// The short hash `build-app.sh` recorded, without the dirty marker. nil when
    /// it is absent or "unknown" — the value the script writes when git could not
    /// be read, and one that says less than not raising the subject.
    public let commit: String?
    /// `build-app.sh` appends "+" when the tree differed from HEAD, so the hash
    /// alone does not identify the build.
    public let isModified: Bool
    public let sourcePath: String?
    /// How many clones of the repository GitHub had counted when this build was made: `build-app.sh` adds up the clones
    /// column of `docs/clone-counts.csv` and writes it as `BSDownloadCount`. nil when the key is absent or not above zero.
    public let downloads: Int?

    public init(info: [String: Any]?) {
        version = info?["CFBundleShortVersionString"] as? String ?? "?"
        build = info?["CFBundleVersion"] as? String ?? "?"
        let raw = (info?["BSSourceCommit"] as? String) ?? ""
        isModified = raw.hasSuffix("+")
        let hash = isModified ? String(raw.dropLast()) : raw
        commit = hash.isEmpty || hash == "unknown" ? nil : hash
        let path = info?["BSSourcePath"] as? String
        sourcePath = (path?.isEmpty ?? true) ? nil : path
        let count = info?["BSDownloadCount"] as? Int
        downloads = (count ?? 0) > 0 ? count : nil
    }

    /// "Cloned from GitHub 1,270 times" — the line under the version in Settings. Clones, not people, so it says "times"; nil
    /// when there is nothing to say.
    public var downloadsLine: String? {
        guard let n = downloads else { return nil }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return "Cloned from GitHub \(f.string(from: NSNumber(value: n)) ?? String(n)) \(n == 1 ? "time" : "times")"
    }

    /// "1.0 (build 12) · abc1234+" — the line Settings has always shown.
    public var summary: String {
        "\(version) (build \(build)) · \(commit.map { $0 + (isModified ? "+" : "") } ?? "unknown")"
    }
}
