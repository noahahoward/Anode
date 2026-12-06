import XCTest
import AppKit
@testable import AnodeApp
@testable import PowerKit

/// The "Programs & Claude" section: it is in the list, its two boxes are the two settings and both start off, the command's
/// button follows the link, the key is copied as a secret, and the test copy cannot add the command.
final class LocalAPIFeatureTests: XCTestCase {

    private final class QuietBackend: LocalAPIBackend {
        func handle(_ route: LocalAPIRoute, caller: LocalAPIPeer, completion: @escaping (LocalAPIResponse) -> Void) { completion(.json([:])) }
        func handleChange(_ route: LocalAPIRoute, caller: LocalAPIPeer, stillAllowed: @escaping () -> Bool,
                          completion: @escaping (LocalAPIResponse) -> Void) { completion(.json([:])) }
    }

    private var settings: Settings!
    private var home: String!
    private var support: String!
    private var runtime: LocalAPIRuntime?
    private let command = "/Applications/Anode.app/Contents/MacOS/anode"
    private var copied: [(String, Bool)] = []

    override func setUpWithError() throws {
        settings = try throwawaySettings(owner: "LocalAPIFeature", test: name)
        home = NSTemporaryDirectory() + "anode-feature-home-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        support = "/tmp/anode-ft-\(UUID().uuidString.prefix(8))"
        copied = []
    }

    override func tearDownWithError() throws {
        runtime?.stop()
        runtime = nil
        try? FileManager.default.removeItem(atPath: home)
        try? FileManager.default.removeItem(atPath: support)
    }

    private func feature(sandboxed: Bool = false, path: String = "/usr/bin") -> LocalAPIFeature {
        let f = LocalAPIFeature(settings: settings, runtime: { [unowned self] in runtime }, home: home, bundleCommand: command,
                                sandboxed: sandboxed, path: { path }, copy: { [unowned self] in copied.append(($0, $1)) })
        _ = f.makeView()
        return f
    }

    private func startRuntime() -> LocalAPIRuntime {
        let r = LocalAPIRuntime(backend: QuietBackend(), settings: settings, support: support, sandboxed: false, webPort: 0, log: { _ in })
        runtime = r
        r.start()
        return r
    }

    func testTheSectionIsInTheDefaultListAndBothBoxesStartOff() throws {
        let list = BetaFeaturesWindowController.defaultFeatures(hasLidSensor: false, settings: settings)
        let f = try XCTUnwrap(list.first { $0 is LocalAPIFeature } as? LocalAPIFeature)
        XCTAssertEqual(f.title, "Programs & Claude")
        _ = f.makeView()
        XCTAssertEqual(f.changesCheckbox.state, .off)
        XCTAssertEqual(f.webCheckbox.state, .off)
    }

    func testEachBoxIsItsSettingBothWays() {
        let f = feature()
        f.changesCheckbox.performClick(nil)
        XCTAssertTrue(settings.localAPIChangesAllowed)
        f.webCheckbox.performClick(nil)
        XCTAssertTrue(settings.localAPIWebEnabled)
        settings.localAPIChangesAllowed = false
        f.refresh()
        XCTAssertEqual(f.changesCheckbox.state, .off, "read back from the setting, not remembered")
    }

    func testTheClaudeLineQuotesTheCommandAndEndsInMCP() {
        let f = feature()
        XCTAssertEqual(f.claudeCommandLine, "claude mcp add anode -- \"\(command)\" mcp")
        XCTAssertEqual(f.claudeLine.stringValue, f.claudeCommandLine)
        f.copyClaudeButton.performClick(nil)
        XCTAssertEqual(copied.last?.0, f.claudeCommandLine)
        XCTAssertEqual(copied.last?.1, false)
    }

    func testTheCommandButtonAddsThenRemovesTheLinkAndSaysWhenItIsNotOnThePath() {
        let f = feature(path: "/usr/bin")
        XCTAssertEqual(f.commandButton.title, "Add the anode Command")
        f.commandButton.performClick(nil)
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .added)
        XCTAssertEqual(f.commandButton.title, "Remove the anode Command")
        XCTAssertTrue(f.commandStatusLabel.stringValue.contains("PATH"))
        f.commandButton.performClick(nil)
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .notAdded)
    }

    func testOnThePathItJustSaysAdded() {
        let f = feature(path: "/usr/bin:\(home!)/.local/bin")
        f.commandButton.performClick(nil)
        XCTAssertEqual(f.commandStatusLabel.stringValue, "Added.")
    }

    func testSomethingElseAtTheLinkDisablesTheButtonAndIsLeftAlone() throws {
        let dir = LocalAPICommandLink.linkPath(home: home) as NSString
        try FileManager.default.createDirectory(atPath: dir.deletingLastPathComponent, withIntermediateDirectories: true)
        try "mine".write(toFile: dir as String, atomically: true, encoding: .utf8)
        let f = feature()
        XCTAssertFalse(f.commandButton.isEnabled)
        XCTAssertTrue(f.commandStatusLabel.stringValue.contains("leaves it alone"))
        XCTAssertEqual(try String(contentsOfFile: dir as String), "mine")
    }

    func testTheTestCopyCannotAddTheCommandAndSaysItOpensNothing() {
        let f = feature(sandboxed: true)
        XCTAssertFalse(f.commandButton.isEnabled)
        f.commandButton.performClick(nil)
        XCTAssertEqual(LocalAPICommandLink.state(home: home, bundleCommand: command), .notAdded)
        XCTAssertTrue(f.socketStatusLabel.stringValue.contains("test copy"))
    }

    func testTheKeyIsCopiedAsASecretAndNewKeyReplacesIt() throws {
        let r = startRuntime()
        let f = feature()
        XCTAssertFalse(f.copyKeyButton.isEnabled, "no web address, no key")
        settings.localAPIWebEnabled = true
        f.refresh()
        XCTAssertTrue(f.copyKeyButton.isEnabled)
        let old = try XCTUnwrap(r.webKey)
        f.copyKeyButton.performClick(nil)
        XCTAssertEqual(copied.last?.0, old)
        XCTAssertEqual(copied.last?.1, true, "marked concealed, so a clipboard history leaves it out")
        f.newKeyButton.performClick(nil)
        XCTAssertNotEqual(r.webKey, old)
        XCTAssertNotNil(r.webKey)
    }

    func testTheStatusLinesFollowTheRuntime() {
        let f = feature()
        XCTAssertEqual(f.socketStatusLabel.stringValue, "Not running.")
        _ = startRuntime()
        f.refresh()
        XCTAssertTrue(f.socketStatusLabel.stringValue.hasPrefix("Ready"))
        XCTAssertEqual(f.webStatusLabel.stringValue, "Closed.")
    }
}
