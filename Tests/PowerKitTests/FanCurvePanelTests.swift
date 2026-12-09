import AppKit
import XCTest
@testable import PowerKit
@testable import AnodeApp

/// The hold in the Fans tab: where it appears, what switching it on does, and that a manual write turns it off.
/// The helper is a recording fake and the settings are throwaway: nothing here reaches the real helper or fans.
final class FanCurvePanelTests: XCTestCase {

    private var settings: Settings!
    private var env: FakeCurveEnvironment!
    private var host: FanCurveHost!
    private var panel: FanControlPanel!
    private let fans = [FanInfo(index: 0, currentRPM: 2400, minRPM: 2317, maxRPM: 7826, targetRPM: nil)]

    override func setUpWithError() throws {
        _ = NSApplication.shared
        settings = try throwawaySettings(owner: "FanCurvePanel")
        settings.fanControlEnabled = true
        settings.fanDisclosureSeen = true              // no consent sheet in a test
        env = FakeCurveEnvironment()
        host = FanCurveHost(settings: settings, makeEnvironment: { [unowned self] in self.env })
        panel = FanControlPanel(frame: NSRect(x: 0, y: 0, width: 420, height: 400), settings: settings,
                                link: HelperConnection(wire: UnusedWire()), curve: host)
        panel.helperInstalledCheck = { true }
        panel.update(fans: fans)
    }

    func testTheBlockAppearsOnlyWithTheHelperAndAFan() {
        XCTAssertFalse(panel.curveBlockIsHidden)

        panel.helperInstalledCheck = { false }
        panel.update(fans: fans)
        XCTAssertTrue(panel.curveBlockIsHidden, "no helper: nothing to offer but the install button")

        panel.helperInstalledCheck = { true }
        panel.update(fans: [])
        XCTAssertTrue(panel.curveBlockIsHidden, "no fan to drive")
    }

    func testNothingRunsUntilTheCurveIsSwitchedOn() {
        XCTAssertNil(host.controller)
        XCTAssertTrue(env.timers.isEmpty)
        XCTAssertEqual(env.fakeWire.connectCalls, 0)
        XCTAssertFalse(settings.fanCurveEnabled)
    }

    func testSwitchingItOnStartsTheLoopAndSwitchingItOffGivesTheFansBack() {
        panel.setCurve(on: true)
        XCTAssertNotNil(host.controller)
        XCTAssertTrue(settings.fanCurveEnabled)
        XCTAssertEqual(env.fakeWire.connectCalls, 1)
        XCTAssertFalse(env.fakeWire.leased.isEmpty, "the first look should have taken the fans")

        panel.setCurve(on: false)
        XCTAssertNil(host.controller)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertEqual(env.fakeWire.releases, 1)
        XCTAssertEqual(env.fakeWire.releaseAlls, 0)
        XCTAssertTrue(env.timers.allSatisfy { $0.token.cancelled })
    }

    func testSwitchingItOnWithoutTheHelperDoesNothing() {
        panel.helperInstalledCheck = { false }
        panel.update(fans: fans)
        panel.setCurve(on: true)
        XCTAssertNil(host.controller)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertEqual(env.fakeWire.connectCalls, 0)
    }

    // Review Focus 5, at the panel: handing the fans back by hand (the Hardware tab's chip) turns the curve off first,
    // giving back what it held with a fans-only release.
    func testAManualHandBackTurnsTheCurveOffWithAFansOnlyRelease() {
        panel.setCurve(on: true)
        let sent = env.fakeWire.sent.count
        panel.hardwareViewFan(index: 0, rpm: nil, fans: fans)
        XCTAssertNil(host.controller)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertEqual(Array(env.fakeWire.sent.dropFirst(sent)), [.releaseFans])
        XCTAssertEqual(env.fakeWire.releaseAlls, 0)
    }

    // The helper on disk is older than this app: the curve cannot work, and the panel must say so beside the switch and
    // put the fix right there, instead of leaving a switch that is on and does nothing.
    func testAnOldHelperShowsTheUpdateButtonBesideTheCurveSwitch() {
        XCTAssertTrue(panel.curveUpdateButtonIsHidden)
        env.fakeWire.version = 6
        panel.setCurve(on: true)
        XCTAssertFalse(panel.curveUpdateButtonIsHidden, "an old helper needs the update button under the curve")
        XCTAssertEqual(env.fakeWire.leased.count, 0, "nothing may be sent to a helper that cannot stop a fan")

        panel.setCurve(on: false)
        XCTAssertTrue(panel.curveUpdateButtonIsHidden)
    }

    // The helper on disk is not the one in this app: the switch does not go on, nothing starts, and the fix is shown.
    func testTheCurveCannotBeSwitchedOnWhileTheHelperIsOutOfDate() {
        panel.helperBuildMatches = { false }
        panel.setCurve(on: true)
        XCTAssertNil(host.controller)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertEqual(env.fakeWire.connectCalls, 0, "nothing may be sent to an old helper")
        XCTAssertFalse(panel.curveUpdateButtonIsHidden)

        panel.helperBuildMatches = { true }              // updated
        panel.setCurve(on: true)
        XCTAssertNotNil(host.controller)
        XCTAssertTrue(panel.curveUpdateButtonIsHidden)
    }

    // Fan control was off: the curve switches it on to work, and switching the curve off puts it back.
    func testSwitchingTheCurveOffTurnsFanControlOffAgainWhenTheCurveTurnedItOn() {
        settings.fanControlEnabled = false
        panel.setCurve(on: true)
        XCTAssertTrue(settings.fanControlEnabled, "the curve needs fan control")
        XCTAssertTrue(settings.fanCurveStartedFanControl)

        panel.setCurve(on: false)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertFalse(settings.fanControlEnabled, "it was off before the curve, so it is off after")
        XCTAssertFalse(settings.fanCurveStartedFanControl)
    }

    // Fan control was on before the curve: the curve going off leaves it on.
    func testSwitchingTheCurveOffLeavesFanControlOnWhenItWasOnBefore() {
        XCTAssertTrue(settings.fanControlEnabled)
        panel.setCurve(on: true)
        XCTAssertFalse(settings.fanCurveStartedFanControl)
        panel.setCurve(on: false)
        XCTAssertTrue(settings.fanControlEnabled)
    }

    // Moving a fan by hand while the curve was on is using fan control: it stays on when the curve ends.
    func testAManualWriteKeepsFanControlOnWhenTheCurveGoes() {
        settings.fanControlEnabled = false
        panel.setCurve(on: true)
        XCTAssertTrue(settings.fanCurveStartedFanControl)
        host.noteManualWrite()
        XCTAssertFalse(settings.fanCurveStartedFanControl)
        XCTAssertTrue(settings.fanControlEnabled)
    }

    // Handing the fans back by hand ends the curve, and fan control too when the curve was what turned it on.
    func testAHandBackEndsFanControlToWhenTheCurveHadTurnedItOn() {
        settings.fanControlEnabled = false
        panel.setCurve(on: true)
        panel.hardwareViewFan(index: 0, rpm: nil, fans: fans)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertFalse(settings.fanControlEnabled)
        XCTAssertFalse(settings.fanCurveStartedFanControl)
    }

    // A speed set by hand ends the curve but needs fan control: it stays on.
    func testASpeedSetByHandKeepsFanControlOn() {
        settings.fanControlEnabled = false
        panel.setCurve(on: true)
        panel.hardwareViewFan(index: 0, rpm: 4000, fans: fans)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertTrue(settings.fanControlEnabled)
    }

    // The hold's controls: the target, the maximum and how hard, kept; a maximum at the chip's own point is stored as
    // "the chip's".
    func testTheHoldControlsKeepTheTargetTheMaximumAndHowHard() {
        panel.setHold(targetC: 62, aggressiveness: .hard, maxC: 80)
        XCTAssertEqual(settings.fanHold, FanHold(targetC: 62, aggressiveness: .hard, maxC: 80))
        panel.setHold(targetC: 62, aggressiveness: .hard)           // the maximum back at the top
        XCTAssertNil(settings.fanHold.maxC, "at the chip's own point it follows the chip")
    }

    func testTheTargetSliderKeepsItsRoomUnderTheMaximum() {
        panel.setHold(targetC: 60, aggressiveness: .mid, maxC: 70)
        XCTAssertEqual(panel.holdSliderValues.targetMax, 65, "5 under the maximum")
        panel.setHold(targetC: 80, aggressiveness: .mid, maxC: 70)
        XCTAssertEqual(settings.fanHold.conformed(limitC: 90).targetC, 65)
    }

    func testSwitchingOnStartsTheLoopAndTheHoldChangesLive() {
        panel.setCurve(on: true)
        XCTAssertNotNil(host.controller)
        XCTAssertFalse(env.fakeWire.leased.isEmpty)
        panel.setHold(targetC: 80, aggressiveness: .gentle)            // changed while it runs: no restart
        XCTAssertNotNil(host.controller)
        XCTAssertEqual(env.fakeWire.connectCalls, 1)
    }

    func testTurningFanControlOffTurnsTheCurveOff() {
        panel.setCurve(on: true)
        XCTAssertNotNil(host.controller)
        host.disable()    // what the strip's Turn Off does first
        XCTAssertNil(host.controller)
        XCTAssertEqual(env.fakeWire.releases, 1)
    }
}

/// A helper that is not running: it answers every connect with "nothing is listening", and any command sent to it is a
/// failure. The strip is given this so it can never reach the real helper.
private final class UnusedWire: HelperWire {
    var onPeerClosed: (() -> Void)?
    func ensureConnected(_ done: @escaping (FanControlLink.Status, Bool) -> Void) { done(.notRunning, false) }
    func ping(_ done: @escaping (FanControlLink.Status) -> Void) { done(.notRunning) }
    func send(_ command: FanCommand, _ done: @escaping (FanReply) -> Void) {
        XCTFail("the strip sent \(command) to a helper that is not running")
        done(FanReply(ok: false, message: "unused"))
    }
    func sendWaiting(_ command: FanCommand, timeout: TimeInterval) -> FanReply? {
        XCTFail("the strip sent \(command) to a helper that is not running"); return nil
    }
    func drain(timeout: TimeInterval) -> Bool { true }
    func disconnect() {}
    func disconnectWithoutWaiting() {}
}
