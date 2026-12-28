import Foundation
import IOKit

/// Which Mac this is, and what Anode does when the files it keeps were made on another one.
///
/// Migration Assistant, a Time Machine restore or a copied home folder bring Application Support and the preferences to a new
/// Mac as they were. Most of that is the person's own (their settings, wallpapers, clipboard history) and goes on being theirs.
/// Some of it is a record of the machine it was made on: the battery and per-app energy history, the discharge trend, the
/// lifetime drain, the charger speed it learned, the charge limit it learned, the write anchor of the old drive. On the new Mac
/// those would be read as this Mac's own past and skew every trend and forecast, so they are put aside, not trusted.
///
/// The Mac is told by its hardware UUID (`IOPlatformUUID`), which a migration does not carry over. Anode writes it in a
/// one-line file next to what it keeps; a file that says another Mac is the sign of a migration. A folder with no such file
/// (made before this existed) is taken as this Mac's: it cannot be told, and discarding a person's history on a guess is worse.
public enum MachineIdentity {
    /// The hardware UUID, or nil when the registry does not give one.
    public static func current() -> String? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        let value = IORegistryEntryCreateCFProperty(entry, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        guard let uuid = value as? String, !uuid.isEmpty else { return nil }
        return uuid
    }
}

public enum MachineChange {

    public enum Outcome: Equatable {
        /// The recorded Mac is this one, or this Mac's identity could not be read: nothing was touched.
        case sameMac
        /// Nothing recorded who made the files (an install from before this, or a first run): this Mac is recorded now.
        case recorded
        /// The files were made on another Mac: what was machine-specific is in `folder`, and this Mac is recorded.
        case putAside(folder: String, moved: [String], clearedSettings: [String])
        /// Something could not be moved: nothing is recorded, so the next launch tries again.
        case incomplete(failed: [String])
    }

    public static let idFileName = "machine-id"
    public static let archiveFolderPrefix = "From another Mac "

    /// The files in Anode's support folder that describe the machine they were made on.
    public static let machineFiles = ["history.sqlite", "history.sqlite-wal", "history.sqlite-shm",
                                      "discharge-trend.json", "lifetime-drain.json"]

    /// Settings of the app's own domain (`com.anode.settings`) that were learned from this Mac's charger and last shown readings.
    public static let settingsKeys = ["anode.chargeRateRecord", "anode.chargerSpeedRecord",
                                      "batteryMenuLastReading", "soundMenuLastReading"]

    /// Keys of the preferences domain `dev.anode.app`: the old drive's write anchor, the remembered USB watts, the learned
    /// charge limit (one key a Mac model).
    public static let appKeys = ["com.anode.storage.writeAnchor.v1", "com.anode.usb.deviceWatts.v1", "com.anode.usb.deviceWatts.v2"]
    public static let appKeyPrefixes = ["com.anode.charge.limitPercent.v1"]

    /// Look at whose files these are, and put the other Mac's machine-specific records aside. `supportDirectory` is Anode's own
    /// folder (`…/Application Support/Anode`). Call it once at launch, before the history is opened.
    @discardableResult
    public static func check(supportDirectory: URL, machineID: String?, settingsDefaults: UserDefaults?, appDefaults: UserDefaults,
                             now: Date = Date(), fileManager: FileManager = .default) -> Outcome {
        guard let machineID, !machineID.isEmpty else { return .sameMac }
        let idFile = supportDirectory.appendingPathComponent(idFileName)
        let recorded = (try? String(contentsOf: idFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)

        if recorded == machineID { return .sameMac }
        if recorded == nil || recorded?.isEmpty == true {
            try? fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            try? (machineID + "\n").write(to: idFile, atomically: true, encoding: .utf8)
            return .recorded
        }

        // Another Mac's files: the machine-specific ones go to a folder of their own, kept (the person may want them), not deleted.
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HHmm"
        var folder = supportDirectory.appendingPathComponent(archiveFolderPrefix + stamp.string(from: now), isDirectory: true)
        var n = 2
        while fileManager.fileExists(atPath: folder.path) {
            folder = supportDirectory.appendingPathComponent(archiveFolderPrefix + stamp.string(from: now) + " \(n)", isDirectory: true)
            n += 1
        }
        var moved: [String] = [], failed: [String] = []
        for name in machineFiles {
            let source = supportDirectory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                try fileManager.moveItem(at: source, to: folder.appendingPathComponent(name))
                moved.append(name)
            } catch { failed.append(name) }
        }
        guard failed.isEmpty else { return .incomplete(failed: failed) }

        var cleared: [String] = []
        if let settingsDefaults {
            for key in settingsKeys where settingsDefaults.object(forKey: key) != nil {
                settingsDefaults.removeObject(forKey: key); cleared.append(key)
            }
        }
        let appKeysHere = Array(appDefaults.dictionaryRepresentation().keys)
        for key in appKeysHere where appKeys.contains(key) || appKeyPrefixes.contains(where: { key.hasPrefix($0) }) {
            appDefaults.removeObject(forKey: key); cleared.append(key)
        }
        try? (machineID + "\n").write(to: idFile, atomically: true, encoding: .utf8)
        return .putAside(folder: folder.lastPathComponent, moved: moved, clearedSettings: cleared.sorted())
    }
}
