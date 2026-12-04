import XCTest

/// macOS's MenuBarAgent can start Anode again 5-9 ms after it quits, and launchd starts whichever copy LaunchServices
/// resolves. On 2026-11-30 that was the build folder's new Anode.app: a second Anode ran beside the installed one and
/// the charge record was written down wrong. `build-app.sh` keeps the new bundle out of reach while the old copy quits,
/// and stops whatever came back, from either place, before installing.
final class BuildScriptStrayAnodeTests: XCTestCase {

    private func script() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("build-app.sh"), encoding: .utf8)
    }

    /// The offset of the first line (not a comment) that contains `text`.
    private func position(of text: String, in s: String, file: StaticString = #filePath, line: UInt = #line) -> Int? {
        var offset = 0
        for l in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if !l.trimmingCharacters(in: .whitespaces).hasPrefix("#"), l.contains(text) { return offset }
            offset += l.count + 1
        }
        XCTFail("build-app.sh has no line with \(text)", file: file, line: line)
        return nil
    }

    func testTheNewBundleIsOutOfReachBeforeTheRunningCopyQuits() throws {
        let s = try script()
        XCTAssertTrue(s.contains("STAGED=\"$APP.staged\""), "the staged name must not end in .app")
        guard let staged = position(of: "mv \"$APP\" \"$STAGED\"", in: s),
              let quit = position(of: "to quit' >/dev/null", in: s) else { return }
        XCTAssertLessThan(staged, quit, "the bundle is still an app, at the build folder, while the old copy quits")
    }

    func testWhatCameBackIsStoppedFromBothPlacesBeforeTheInstall() throws {
        let s = try script()
        guard let quit = position(of: "to quit' >/dev/null", in: s),
              let installed = position(of: "stop_anodes_from \"$INSTALL_DIR/Anode.app\"", in: s),
              let build = position(of: "stop_anodes_from \"$SOURCE_PATH/$APP\"", in: s),
              let copy = position(of: "cp -R \"$STAGED\" \"$INSTALL_DIR/Anode.app\"", in: s),
              let launch = position(of: "echo \"› launching…\"", in: s) else { return }
        XCTAssertLessThan(quit, installed)
        XCTAssertLessThan(installed, copy)
        XCTAssertLessThan(build, copy)
        XCTAssertLessThan(copy, launch)
    }

    /// Only the app is stopped, never its charge watchdog: that one puts back what a stopped Anode was holding.
    func testTheWatchdogsAreLeftToDoTheirWork() throws {
        let s = try script()
        XCTAssertTrue(s.contains("$0 !~ /--[a-z-]*watchdog/"), "the stray sweep would stop the charge watchdog too")
    }

    func testTheStagedBundleIsRemovedAndIgnoredByGit() throws {
        let s = try script()
        XCTAssertNotNil(position(of: "rm -rf \"$STAGED\"", in: s))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let ignore = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        XCTAssertTrue(ignore.split(separator: "\n").contains("*.app.staged/"),
                      "a build stopped halfway leaves the staged bundle, which update.sh would see as a change")
    }
}
