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
              let quit = position(of: "to quit' >/dev/null", in: s) else { return XCTFail("staging or the quit is missing from build-app.sh") }
        XCTAssertLessThan(staged, quit, "the bundle is still an app, at the build folder, while the old copy quits")
    }

    /// LaunchServices follows a registered bundle through `mv` and takes the newest build when MenuBarAgent restarts the
    /// old copy (measured 2026-12-03), so the staged bundle's registration is removed before the quit.
    func testTheStagedBundleIsUnregisteredBeforeTheRunningCopyQuits() throws {
        let s = try script()
        XCTAssertTrue(s.contains("LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/"
                                 + "LaunchServices.framework/Support/lsregister"))
        guard let staged = position(of: "mv \"$APP\" \"$STAGED\"", in: s),
              let unregister = position(of: "\"$LSREGISTER\" -u \"$SOURCE_PATH/$STAGED\"", in: s),
              let unregisterBuild = position(of: "\"$LSREGISTER\" -u \"$SOURCE_PATH/$APP\"", in: s),
              let quit = position(of: "to quit' >/dev/null", in: s) else {
            return XCTFail("staging, its unregistering or the quit is missing from build-app.sh")
        }
        XCTAssertLessThan(staged, unregister)
        XCTAssertLessThan(unregister, quit, "the staged bundle is still registered while the old copy quits")
        XCTAssertLessThan(unregisterBuild, quit)
    }

    func testWhatCameBackIsStoppedFromBothPlacesBeforeTheInstall() throws {
        let s = try script()
        guard let quit = position(of: "to quit' >/dev/null", in: s),
              let installed = position(of: "stop_anodes_from \"$INSTALL_DIR/Anode.app\"", in: s),
              let build = position(of: "stop_anodes_from \"$SOURCE_PATH/$APP\"", in: s),
              let staged = position(of: "stop_anodes_from \"$SOURCE_PATH/$STAGED\"", in: s),
              let copy = position(of: "cp -R \"$STAGED\" \"$INSTALL_DIR/Anode.app\"", in: s),
              let launch = position(of: "echo \"› launching…\"", in: s) else {
            return XCTFail("a step of the install is missing from build-app.sh")
        }
        XCTAssertLessThan(quit, installed)
        XCTAssertLessThan(installed, copy)
        XCTAssertLessThan(build, copy)
        // macOS started the staged bundle itself as the old copy quit (measured 2026-12-03): that copy is stopped too.
        XCTAssertLessThan(quit, staged)
        XCTAssertLessThan(staged, copy)
        XCTAssertLessThan(copy, launch)
    }

    /// The script's own `anode_pids_in` and `anode_pids`, run by bash with `body` after them; what it printed.
    private func runSearch(_ body: String, input: String = "") throws -> String {
        let s = try script()
        func function(_ name: String) -> String? {
            guard let start = s.range(of: "\n\(name)() {\n"),
                  let end = s.range(of: "\n}\n", range: start.upperBound..<s.endIndex) else { return nil }
            return String(s[start.lowerBound..<end.upperBound])
        }
        let inFn = try XCTUnwrap(function("anode_pids_in"), "build-app.sh has no anode_pids_in")
        let fn = try XCTUnwrap(function("anode_pids"), "build-app.sh has no anode_pids")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", inFn + fn + body]
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        try p.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: out, as: UTF8.self)
    }

    /// 1.30.3's search matched its own awk, whose arguments hold the path: every update "stopped an Anode that macOS
    /// started again" from both places, where nothing ran, and waited 5 s for each.
    func testTheSearchDoesNotFindItselfWhereNothingRuns() throws {
        let nowhere = NSTemporaryDirectory() + "nothing-runs-here-\(UUID().uuidString.prefix(8))/Anode.app"
        XCTAssertEqual(try runSearch("anode_pids '\(nowhere)'"), "")
    }

    /// Only the app is stopped. Its watchdogs put back what a stopped Anode was holding, and Hard Drain's workers and
    /// the charge restore are the same binary started for a job of their own; a staged bundle or another copy elsewhere
    /// is not this bundle.
    func testOnlyTheAppItselfIsFound() throws {
        let exe = "/x y/Anode.app/Contents/MacOS/AnodeApp"
        let lines = [
            "  101 \(exe)",
            "102 \(exe) --opened-at-login",
            "103 \(exe) --charge-watchdog 101",
            "104 \(exe) --ultra-watchdog 101",
            "105 \(exe) --hard-drain-worker 101 cpu full",
            "106 \(exe) --restore-charge-settings",
            "107 awk -v exe=\(exe) {...}",
            "108 /x y/Anode.app.staged/Contents/MacOS/AnodeApp",
            "109 /other/Anode.app/Contents/MacOS/AnodeApp",
        ]
        XCTAssertEqual(try runSearch("anode_pids_in '/x y/Anode.app'", input: lines.joined(separator: "\n") + "\n"),
                       "101\n102\n")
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
