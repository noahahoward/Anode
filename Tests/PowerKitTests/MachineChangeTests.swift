import XCTest
@testable import PowerKit

final class MachineChangeTests: XCTestCase {
    private var support: URL!
    private var settings: UserDefaults!
    private var app: UserDefaults!
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        support = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("machinechange.\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        settings = VolatileDefaults.named("machinechange.settings.\(UUID().uuidString)")
        app = VolatileDefaults.named("machinechange.app.\(UUID().uuidString)")
    }

    override func tearDown() {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: support.path)
        try? fm.removeItem(at: support)
        super.tearDown()
    }

    private func touch(_ name: String) { fm.createFile(atPath: support.appendingPathComponent(name).path, contents: Data("x".utf8)) }
    private func exists(_ name: String) -> Bool { fm.fileExists(atPath: support.appendingPathComponent(name).path) }
    private func run(_ id: String?, now: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> MachineChange.Outcome {
        MachineChange.check(supportDirectory: support, machineID: id, settingsDefaults: settings, appDefaults: app, now: now)
    }
    private func fill() {
        for name in MachineChange.machineFiles + ["run.log", "keepawake.log"] { touch(name) }
        settings.set("record", forKey: "anode.chargerSpeedRecord")
        settings.set("record", forKey: "anode.chargeRateRecord")
        settings.set(80, forKey: "anode.chargeLimit")
        app.set(["bytes": 5], forKey: "com.anode.storage.writeAnchor.v1")
        app.set(["Card Reader": 3.0], forKey: "com.anode.usb.deviceWatts.v2")
        app.set(0.8, forKey: "com.anode.charge.limitPercent.v1.Mac17,9")
        app.set("keep", forKey: "anode.taskbarDockRecord")
    }

    func testAFolderWithNoRecordIsTakenAsThisMacsAndRecordsIt() {
        fill()
        XCTAssertEqual(run("AAAA"), .recorded)
        XCTAssertTrue(exists("history.sqlite"), "an install from before this cannot be told, so its history stays")
        XCTAssertEqual(try? String(contentsOf: support.appendingPathComponent("machine-id"), encoding: .utf8), "AAAA\n")
    }

    func testTheSameMacChangesNothing() {
        fill(); _ = run("AAAA")
        XCTAssertEqual(run("AAAA"), .sameMac)
        XCTAssertTrue(exists("history.sqlite"))
        XCTAssertNotNil(settings.object(forKey: "anode.chargerSpeedRecord"))
    }

    func testAnotherMacsRecordsAreMovedAsideAndKept() {
        fill(); _ = run("AAAA")
        let outcome = run("BBBB")
        guard case let .putAside(folder, moved, cleared) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(folder.hasPrefix("From another Mac "))
        XCTAssertEqual(Set(moved), Set(MachineChange.machineFiles))
        for name in MachineChange.machineFiles {
            XCTAssertFalse(exists(name))
            XCTAssertTrue(fm.fileExists(atPath: support.appendingPathComponent(folder).appendingPathComponent(name).path), name)
        }
        XCTAssertEqual(cleared, ["anode.chargeRateRecord", "anode.chargerSpeedRecord", "com.anode.charge.limitPercent.v1.Mac17,9",
                                 "com.anode.storage.writeAnchor.v1", "com.anode.usb.deviceWatts.v2"])
        XCTAssertEqual(try? String(contentsOf: support.appendingPathComponent("machine-id"), encoding: .utf8), "BBBB\n")
    }

    func testThePersonsOwnThingsAreLeftAlone() {
        fill(); _ = run("AAAA"); _ = run("BBBB")
        XCTAssertTrue(exists("run.log"))
        XCTAssertTrue(exists("keepawake.log"))
        XCTAssertEqual(settings.integer(forKey: "anode.chargeLimit"), 80)
        XCTAssertEqual(app.string(forKey: "anode.taskbarDockRecord"), "keep")
    }

    func testAMoveThatFailsRecordsNothingSoTheNextLaunchTriesAgain() {
        fill(); _ = run("AAAA")
        // A folder that cannot be written to: the archive cannot be made.
        try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: support.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: support.path) }
        guard case let .incomplete(failed) = run("BBBB") else { return XCTFail("expected an incomplete move") }
        XCTAssertFalse(failed.isEmpty)
        XCTAssertTrue(exists("history.sqlite"))
        XCTAssertNotNil(settings.object(forKey: "anode.chargerSpeedRecord"), "nothing is cleared until everything is moved")
        XCTAssertEqual(try? String(contentsOf: support.appendingPathComponent("machine-id"), encoding: .utf8), "AAAA\n")
    }

    func testAMacThatCannotBeNamedIsLeftAlone() {
        fill()
        XCTAssertEqual(run(nil), .sameMac)
        XCTAssertEqual(run(""), .sameMac)
        XCTAssertTrue(exists("history.sqlite"))
        XCTAssertFalse(exists("machine-id"))
    }

    func testTwoMigrationsInOneMinuteDoNotCollide() {
        fill(); _ = run("AAAA")
        _ = run("BBBB")
        fill()
        guard case let .putAside(folder, _, _) = run("CCCC") else { return XCTFail() }
        XCTAssertTrue(folder.hasSuffix(" 2"))
    }

    func testTheRealMacHasAnIdentity() {
        XCTAssertNotNil(MachineIdentity.current())
    }
}
