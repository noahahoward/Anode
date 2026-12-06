import XCTest
@testable import PowerKit

/// The `anode` command's link: made and removed only by Anode's own hand, and never over what is somebody else's.
final class LocalAPICommandLinkTests: XCTestCase {

    private var home: String!
    private let command = "/Applications/Anode.app/Contents/MacOS/anode"
    private let otherCommand = "/Users/x/Other/Anode.app/Contents/MacOS/anode"

    override func setUpWithError() throws {
        home = NSTemporaryDirectory() + "anode-link-test-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: home) }

    private var link: String { LocalAPICommandLink.linkPath(home: home) }

    func testAddMakesTheFolderAndTheLink() throws {
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .notAdded)
        XCTAssertNoThrow(try LocalAPICommandLink.add(home: home, bundleCommand: command).get())
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .added)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), command)
        XCTAssertTrue(link.hasSuffix("/.local/bin/anode"))
    }

    func testAddingAgainIsNotAnError() throws {
        _ = try LocalAPICommandLink.add(home: home, bundleCommand: command).get()
        XCTAssertNoThrow(try LocalAPICommandLink.add(home: home, bundleCommand: command).get())
    }

    func testARegularFileIsNeverReplaced() throws {
        try FileManager.default.createDirectory(atPath: (link as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "mine".write(toFile: link, atomically: true, encoding: .utf8)
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .somethingElseIsThere("a file"))
        XCTAssertThrowsError(try LocalAPICommandLink.add(home: home, bundleCommand: command).get()) {
            XCTAssertEqual($0 as? LocalAPICommandLinkError, .somethingElseIsThere)
        }
        XCTAssertFalse(LocalAPICommandLink.remove(home: home, bundleCommand: command))
        XCTAssertEqual(try String(contentsOfFile: link), "mine")
    }

    func testALinkToSomethingElseIsNeverReplacedOrRemoved() throws {
        _ = try LocalAPICommandLink.add(home: home, bundleCommand: otherCommand).get()
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .somethingElseIsThere(otherCommand))
        XCTAssertThrowsError(try LocalAPICommandLink.add(home: home, bundleCommand: command).get())
        XCTAssertFalse(LocalAPICommandLink.remove(home: home, bundleCommand: command))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), otherCommand)
    }

    func testRemoveTakesOnlyThisAppsLink() throws {
        _ = try LocalAPICommandLink.add(home: home, bundleCommand: command).get()
        XCTAssertTrue(LocalAPICommandLink.remove(home: home, bundleCommand: command))
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .notAdded)
        XCTAssertFalse(LocalAPICommandLink.remove(home: home, bundleCommand: command), "nothing left to remove")
    }

    /// The test copy's uninstall runs for a bundle of its own: the link of the person's own install must survive it.
    func testUninstallRemovesALinkIntoItsBundleAndLeavesALinkIntoAnotherOne() throws {
        _ = try LocalAPICommandLink.add(home: home, bundleCommand: command).get()
        XCTAssertFalse(LocalAPICommandLink.removeIfPointsInto(bundle: "/Users/x/Other/Anode.app", home: home))
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .added)
        XCTAssertFalse(LocalAPICommandLink.removeIfPointsInto(bundle: "/Applications/Anode.ap", home: home), "a prefix of the name is not the bundle")
        XCTAssertTrue(LocalAPICommandLink.removeIfPointsInto(bundle: "/Applications/Anode.app", home: home))
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .notAdded)
    }

    func testUninstallNeverRemovesAFile() throws {
        try FileManager.default.createDirectory(atPath: (link as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "mine".write(toFile: link, atomically: true, encoding: .utf8)
        XCTAssertFalse(LocalAPICommandLink.removeIfPointsInto(bundle: "/Applications/Anode.app", home: home))
        XCTAssertTrue(FileManager.default.fileExists(atPath: link))
    }

    func testIsOnPath() {
        XCTAssertTrue(LocalAPICommandLink.isOnPath(home: "/Users/x", path: "/usr/bin:/Users/x/.local/bin:/bin"))
        XCTAssertTrue(LocalAPICommandLink.isOnPath(home: "/Users/x", path: "/Users/x/.local/bin/"))
        XCTAssertFalse(LocalAPICommandLink.isOnPath(home: "/Users/x", path: "/usr/bin:/bin"))
        XCTAssertFalse(LocalAPICommandLink.isOnPath(home: "/Users/x", path: "/Users/y/.local/bin"))
        XCTAssertFalse(LocalAPICommandLink.isOnPath(home: "/Users/x", path: ""))
    }
}
