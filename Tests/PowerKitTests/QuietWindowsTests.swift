import AppKit
import QuietWindows
import XCTest
@testable import AnodeApp

/// The tests can run while the Mac is in use: no window of theirs is seen, none takes the focus, and the real pointer and
/// keys do not reach them (Tests/QuietWindows).
@MainActor
final class QuietWindowsTests: XCTestCase {

    override func setUp() async throws {
        try XCTSkipUnless(QuietWindowsIsOn(), "ANODE_TEST_SHOW_WINDOWS is set")
        _ = NSApplication.shared
    }

    private func window(_ kind: NSWindow.Type = NSWindow.self) -> NSWindow {
        let w = kind.init(contentRect: NSRect(x: 40, y: 40, width: 120, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        return w
    }

    /// The opacity of each of this process's windows that is on screen, by its number: what the window server itself has, not
    /// what AppKit says.
    private func onScreen() -> [Int: Double] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var found: [Int: Double] = [:]
        for w in list where w[kCGWindowOwnerPID as String] as? pid_t == ProcessInfo.processInfo.processIdentifier {
            if let number = w[kCGWindowNumber as String] as? Int { found[number] = w[kCGWindowAlpha as String] as? Double }
        }
        return found
    }

    func testAWindowIsOnScreenButCannotBeSeen() {
        for kind in [NSWindow.self, NSPanel.self] {
            let w = window(kind); defer { w.close() }
            w.hidesOnDeactivate = false   // (a panel does by default, and this process is never the active one)
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertTrue(w.isVisible)
            XCTAssertEqual(onScreen()[w.windowNumber], 0, "\(kind): on screen for the window server, and transparent")
        }
    }

    func testTheCodeUnderTestReadsTheOpacityItSet_AndTheWindowStaysUnseen() throws {
        let w = window(); defer { w.close() }
        XCTAssertEqual(w.alphaValue, 1)
        w.alphaValue = 0.4
        w.orderFrontRegardless()
        XCTAssertEqual(w.alphaValue, 0.4, accuracy: 0.001)
        XCTAssertEqual(QuietWindowsRealAlpha(w), 0)
    }

    func testAnodesOwnWayOfShowingAWindowDoesNotTakeTheFocus() {
        let w = window(); defer { w.close() }
        w.bringForward()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertTrue(w.isVisible)
        XCTAssertFalse(NSApp.isActive)
        XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, ProcessInfo.processInfo.processIdentifier)
    }

    /// AppKit brings the app forward by itself for a modal alert when another window is open.
    func testAModalAlertCannotBeSeenAndDoesNotTakeTheFocus() {
        let policy = NSApp.activationPolicy()
        defer { NSApp.setActivationPolicy(policy) }
        NSApp.setActivationPolicy(.regular)
        let w = window(); defer { w.close() }
        w.orderFrontRegardless()
        let alert = NSAlert()
        alert.messageText = "A test's alert"
        alert.addButton(withTitle: "OK")
        var shown: [Int: Double] = [:], cameForward: Bool?
        let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
            shown = self.onScreen()
            cameForward = NSApp.isActive
            alert.buttons[0].performClick(nil)
        }
        RunLoop.main.add(timer, forMode: .common)
        XCTAssertEqual(alert.runModal(), .alertFirstButtonReturn)
        XCTAssertGreaterThan(shown.count, 1, "the window and the alert (which macOS 27 draws in a window of its own)")
        XCTAssertTrue(shown.values.allSatisfy { $0 == 0 }, "\(shown)")
        XCTAssertEqual(cameForward, false)
    }

    func testTheRealPointerAndKeysDoNotReachTheTests() {
        let w = window(); defer { w.close() }
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.contains(NSEvent.mouseLocation) })
        XCTAssertFalse(w.frame.contains(w.convertPoint(toScreen: w.mouseLocationOutsideOfEventStream)))
        XCTAssertTrue(NSEvent.modifierFlags.isEmpty)
        XCTAssertEqual(NSEvent.pressedMouseButtons, 0)
    }
}
