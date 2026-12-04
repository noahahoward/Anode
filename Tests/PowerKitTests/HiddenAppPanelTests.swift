import AppKit
import XCTest
@testable import AnodeApp

/// Anode hidden with ⌘H stays hidden when one of its pop-ups opens. Ordering front a window that can be hidden un-hides the app a moment
/// later, and the main window comes back with it (measured 2026-11-30, macOS 27.3; nothing in a test process can show it, as the app
/// there is never hidden): so every pop-up says it cannot be hidden, and so do the menu bar's strip and covers, which go back up by
/// themselves around a full-screen app.
final class HiddenAppPanelTests: XCTestCase {

    override func setUp() { _ = NSApplication.shared }

    func testThePopUpsThatCanBeMadeHereCannotBeHidden() {
        XCTAssertFalse(ClipboardPanel().canHide)
        XCTAssertFalse(SoundMenuPanel().canHide)
        XCTAssertFalse(BatteryMenuPanel().canHide)
        XCTAssertFalse(GameHUDWindow().makeWindow().canHide)
    }

    /// The others make their window privately, and only to show it: read from their text.
    func testTheOthersSayItToo() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["WindowSwitcher", "DesktopSwitcher", "DockPreviews", "UltraConfirmPanel", "BarPillWindow", "WindowDragSnapping",
                     "SystemPanelDriver", "PanelFade", "MenuBarBackdrop", "BarCoverWindows", "MenuBarHold"] {
            let text = try String(contentsOf: root.appendingPathComponent("Sources/AnodeApp/\(name).swift"), encoding: .utf8)
            let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
            XCTAssertTrue(lines.contains { $0.hasPrefix("panel.canHide = false") || $0.hasPrefix("p.canHide = false") || $0.hasPrefix("w.canHide = false") },
                          "\(name): its window would un-hide Anode when it is shown")
        }
    }
}
