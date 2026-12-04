import XCTest
import CoreGraphics
@testable import AnodeApp

/// An auto-hiding menu bar stays down while Anode's Sound or Battery menu is open, and is always let go again.
final class MenuBarHoldTests: XCTestCase {

    private final class FakeOverride: MenuBarOverriding {
        var works = true
        var calls: [(Bool, CGDirectDisplayID)] = []
        var held: Set<CGDirectDisplayID> = []
        func set(_ on: Bool, display: CGDirectDisplayID) -> Bool {
            calls.append((on, display))
            guard works else { return false }
            if on { held.insert(display) } else { held.remove(display) }
            return true
        }
    }

    private final class FakeRecord: MenuBarHoldRecord {
        var heldDisplays: [CGDirectDisplayID] = []
    }

    /// MenuBarAgent's hold: answers when the test says.
    private final class FakeAgent: MenuBarAgentHolding {
        var onLost: (() -> Void)?
        var starts = 0, stops = 0
        var pending: ((Bool) -> Void)?
        func start(_ done: @escaping (Bool) -> Void) { starts += 1; pending = done }
        func stop() { stops += 1 }
        func answer(_ holds: Bool) { let d = pending; pending = nil; d?(holds) }
    }

    private func agentHold(_ o: FakeOverride, _ r: FakeRecord, _ a: FakeAgent, mayShow: Bool = true) -> MenuBarHold {
        MenuBarHold(override: o, record: r, agent: a, agentMayShow: { mayShow }, agentDisplay: { 1 })
    }

    func testOpeningAMenuHoldsTheBarAndClosingItLetsGo() {
        let o = FakeOverride(), r = FakeRecord()
        let hold = MenuBarHold(override: o, record: r)
        let token = hold.begin(display: 1)
        XCTAssertEqual(token, 1)
        XCTAssertEqual(o.held, [1])
        XCTAssertEqual(r.heldDisplays, [1], "written down, so a crash can be cleaned up after")
        hold.end(token)
        XCTAssertEqual(o.held, [])
        XCTAssertEqual(r.heldDisplays, [])
    }

    /// The Sound menu opening as the Battery one closes: the bar is let go only when the last menu has closed.
    func testTwoMenusLetGoOnlyWhenBothHaveClosed() {
        let o = FakeOverride(), r = FakeRecord()
        let hold = MenuBarHold(override: o, record: r)
        let a = hold.begin(display: 1)
        let b = hold.begin(display: 1)
        XCTAssertEqual(o.calls.count, 1, "asked once")
        hold.end(a)
        XCTAssertEqual(o.held, [1])
        hold.end(b)
        XCTAssertEqual(o.held, [])
        XCTAssertEqual(r.heldDisplays, [])
    }

    func testWithoutTheSwitchNothingIsHeldOrWrittenDown() {
        let o = FakeOverride(), r = FakeRecord()
        o.works = false
        let hold = MenuBarHold(override: o, record: r)
        XCTAssertNil(hold.begin(display: 1))
        XCTAssertEqual(r.heldDisplays, [])
        hold.end(nil)
        XCTAssertEqual(o.calls.count, 1, "nothing to let go")
    }

    func testEndingTwiceOrWithNoTokenDoesNothing() {
        let o = FakeOverride(), r = FakeRecord()
        let hold = MenuBarHold(override: o, record: r)
        let t = hold.begin(display: 2)
        hold.end(t)
        hold.end(t)
        hold.end(nil)
        XCTAssertEqual(o.calls.map(\.0), [true, false])
    }

    func testQuittingLetsGoOfEveryBar() {
        let o = FakeOverride(), r = FakeRecord()
        let hold = MenuBarHold(override: o, record: r)
        _ = hold.begin(display: 1)
        _ = hold.begin(display: 2)
        hold.endAll()
        XCTAssertEqual(o.held, [])
        XCTAssertEqual(r.heldDisplays, [])
    }

    /// The window server keeps the hold after Anode has gone (measured): the next launch lets go of what the last run wrote down.
    func testALaunchLetsGoOfAHoldTheLastRunLeft() {
        let o = FakeOverride(), r = FakeRecord()
        r.heldDisplays = [3]
        o.held = [3]
        MenuBarHold(override: o, record: r).releaseLeftover()
        XCTAssertEqual(o.held, [])
        XCTAssertEqual(r.heldDisplays, [])
    }

    func testALaunchWithNothingLeftTouchesNothing() {
        let o = FakeOverride(), r = FakeRecord()
        MenuBarHold(override: o, record: r).releaseLeftover()
        XCTAssertTrue(o.calls.isEmpty)
    }

    /// MenuBarAgent's hold is the one kept: the window server's holds the bar only until MenuBarAgent's is made, so no shield comes.
    func testMenuBarAgentsHoldTakesOverFromTheWindowServers() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a)
        let token = hold.begin(display: 1)
        XCTAssertEqual(o.held, [1], "held at once")
        XCTAssertEqual(a.starts, 1)
        a.answer(true)
        XCTAssertEqual(o.held, [], "the window server's hold is let go")
        XCTAssertEqual(r.heldDisplays, [], "nothing outlives Anode now")
        hold.end(token)
        XCTAssertEqual(a.stops, 1)
        XCTAssertEqual(o.held, [])
    }

    func testWhenMenuBarAgentsHoldCannotBeMadeTheWindowServersStays() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a)
        let token = hold.begin(display: 1)
        a.answer(false)
        XCTAssertEqual(o.held, [1])
        hold.end(token)
        XCTAssertEqual(o.held, [])
        XCTAssertEqual(r.heldDisplays, [])
    }

    /// Hidden with ⌘H, Anode shows no popover: it would turn macOS's record of Anode to "not hidden" while Anode stays hidden, and
    /// another app's Show All could not bring it back. The window server holds the bar.
    func testWhileAnodeIsHiddenOnlyTheWindowServerHolds() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a, mayShow: false)
        hold.end(hold.begin(display: 1))
        XCTAssertEqual(a.starts, 0)
        XCTAssertEqual(o.calls.map(\.0), [true, false])
    }

    func testAMenuOnAnotherDisplayIsHeldByTheWindowServer() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a)
        hold.end(hold.begin(display: 2))
        XCTAssertEqual(a.starts, 0)
        XCTAssertEqual(o.calls.map(\.0), [true, false])
    }

    /// The menu closed before MenuBarAgent answered: the late answer changes nothing.
    func testALateAnswerAfterTheMenuClosedIsIgnored() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a)
        hold.end(hold.begin(display: 1))
        XCTAssertEqual(a.stops, 1)
        a.answer(false)
        XCTAssertEqual(o.held, [], "not held again")
        XCTAssertEqual(r.heldDisplays, [])
    }

    /// macOS closed the popover with a menu still open: the window server holds the bar again.
    func testLosingMenuBarAgentsHoldFallsBackToTheWindowServers() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a)
        let token = hold.begin(display: 1)
        a.answer(true)
        a.onLost?()
        XCTAssertEqual(o.held, [1])
        hold.end(token)
        XCTAssertEqual(o.held, [])
        XCTAssertEqual(a.stops, 0, "nothing of MenuBarAgent's left to stop")
    }

    func testQuittingStopsMenuBarAgentsHold() {
        let o = FakeOverride(), r = FakeRecord(), a = FakeAgent()
        let hold = agentHold(o, r, a)
        _ = hold.begin(display: 1)
        a.answer(true)
        hold.endAll()
        XCTAssertEqual(a.stops, 1)
        XCTAssertEqual(o.held, [])
    }

    /// A test run never holds this Mac's real bar (the window server's switch is global and outlives the process).
    func testATestRunNeverHoldsTheRealBar() {
        let token = MenuBarHold.shared.begin(display: CGMainDisplayID())
        XCTAssertNil(token)
        XCTAssertFalse(MenuBarHold.isHoldingAny)
    }

    /// Both menus hold the bar while open and let go on close; reading the source, as the panels need a real window server.
    func testBothMenusHoldTheBarWhileOpen() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["SoundMenuPanel.swift", "BatteryMenuPanel.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent("Sources/AnodeApp/\(file)"), encoding: .utf8)
            XCTAssertTrue(text.contains("MenuBarHold.shared.begin("), file)
            XCTAssertTrue(text.contains("MenuBarHold.shared.end(barHold)"), file)
        }
        // A press on the shield MenuBarAgent keeps over a held bar is a press on macOS's icon (Battery, and Sound with macOS's icon).
        let icon = try String(contentsOf: root.appendingPathComponent("Sources/AnodeApp/NativeMenuExtraIcon.swift"), encoding: .utf8)
        XCTAssertTrue(icon.contains("MenuBarHold.isHoldingAny, Self.identifier(of: hit) == MenuBarHold.revealShieldIdentifier"))
    }
}
