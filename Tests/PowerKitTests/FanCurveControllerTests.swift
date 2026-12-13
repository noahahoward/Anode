import XCTest
@testable import PowerKit
@testable import AnodeApp

// The curve's loop, with a fake clock, fake sensors and a recording helper. Nothing here touches the person's real
// settings, helper, sensors or fans.

final class FakeCurveToken: FanCurveCancellable {
    var cancelled = false
    func cancel() { cancelled = true }
}

final class FakeCurveWire: FanCurveWire {
    var version: Int? = 7
    var connectAnswers = true
    var replyOK = true
    private(set) var helperVersion: Int?
    private(set) var connectCalls = 0
    private(set) var disconnectCalls = 0
    private(set) var sent: [FanCommand] = []

    func connect(_ done: @escaping (Bool) -> Void) {
        connectCalls += 1
        helperVersion = connectAnswers ? version : nil
        done(connectAnswers)
    }

    func send(_ command: FanCommand, _ done: @escaping (FanReply) -> Void) {
        sent.append(command)
        done(FanReply(ok: replyOK, message: replyOK ? "ok" : "refused"))
    }

    func disconnect() { disconnectCalls += 1; helperVersion = nil }

    var leased: [(FanTarget, Double)] {
        sent.compactMap { if case .setLeasedTarget(let t, let l) = $0 { return (t, l) } else { return nil } }
    }
    var releases: Int { sent.filter { $0 == .releaseFans }.count }
    var releaseAlls: Int { sent.filter { $0 == .releaseAll }.count }
}

final class FakeCurveEnvironment: FanCurveEnvironment {
    var chip = "Apple M5 Pro"
    var helperInstalled = true
    var clock = Date(timeIntervalSince1970: 5_000_000)
    var dies: [(key: String, value: Double)] = [("Tp01", 65)]      // under the standard hold of 70: stopped
    var fanList = [FanInfo(index: 0, currentRPM: 0, minRPM: 2317, maxRPM: 7826, targetRPM: nil)]
    var pressureValue: FanThermalPressure = .nominal
    let fakeWire = FakeCurveWire()
    var wire: FanCurveWire { fakeWire }

    var timers: [(after: TimeInterval, leeway: TimeInterval, tick: () -> Void, token: FakeCurveToken)] = []
    var pressureWatchers: [(fire: () -> Void, token: FakeCurveToken)] = []
    var sleepWatchers: [(will: () -> Void, did: () -> Void, token: FakeCurveToken)] = []
    var evidence: [String] = []

    func now() -> Date { clock }
    func readDies() -> [(key: String, value: Double)] { dies }
    func fans() -> [FanInfo] { fanList }
    func pressure() -> FanThermalPressure { pressureValue }
    func run(_ work: @escaping () -> Void) { work() }
    func runSync(_ work: () -> Void) { work() }
    func notify(_ work: @escaping () -> Void) { work() }
    func appendEvidence(_ line: String) { evidence.append(line) }
    var traces: [String] = []
    func trace(_ line: String) { traces.append(line) }

    func schedule(after seconds: TimeInterval, leeway: TimeInterval, _ tick: @escaping () -> Void) -> FanCurveCancellable {
        let t = FakeCurveToken()
        timers.append((seconds, leeway, tick, t))
        return t
    }

    func observePressure(_ changed: @escaping () -> Void) -> FanCurveCancellable {
        let t = FakeCurveToken(); pressureWatchers.append((changed, t)); return t
    }

    func observeSleep(will: @escaping () -> Void, did: @escaping () -> Void) -> FanCurveCancellable {
        let t = FakeCurveToken(); sleepWatchers.append((will, did, t)); return t
    }

    var liveTimer: (after: TimeInterval, leeway: TimeInterval, tick: () -> Void, token: FakeCurveToken)? {
        timers.last { !$0.token.cancelled }
    }
    var observersLive: Int {
        pressureWatchers.filter { !$0.token.cancelled }.count + sleepWatchers.filter { !$0.token.cancelled }.count
    }

    /// Advance the clock and fire the pending timer once.
    func fire(after seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
        liveTimer?.tick()
    }
}

final class FanCurveControllerTests: XCTestCase {

    private var settings: Settings!
    private var env: FakeCurveEnvironment!
    private var controller: FanCurveController!

    private func make(fanControl: Bool = true, curveSensor: FanCurveSensor = .hottestDie) throws {
        settings = try throwawaySettings(owner: "FanCurveController")
        settings.fanControlEnabled = fanControl
        settings.fanCurveSensor = curveSensor
        env = FakeCurveEnvironment()
        controller = FanCurveController(settings: settings, env: env)
    }

    private func rpm(at percent: Double, _ min: Double = 2317, _ max: Double = 7826) -> Double {
        FanHold.rpm(forPercent: percent, limits: .init(minRPM: min, maxRPM: max)).rounded()
    }

    // MARK: Off costs nothing

    func testNothingExistsBeforeStart() throws {
        try make()
        XCTAssertTrue(env.timers.isEmpty)
        XCTAssertEqual(env.observersLive, 0)
        XCTAssertEqual(env.fakeWire.connectCalls, 0)
        XCTAssertTrue(env.fakeWire.sent.isEmpty)
        XCTAssertEqual(controller.state, .off)
    }

    func testTheHostCreatesNoControllerUntilTheCurveIsChosen() throws {
        let s = try throwawaySettings(owner: "FanCurveHost")
        s.fanControlEnabled = true
        var made = 0
        let host = FanCurveHost(settings: s, makeEnvironment: { made += 1; return FakeCurveEnvironment() })
        host.startIfChosen()
        XCTAssertNil(host.controller)
        XCTAssertEqual(made, 0)
        XCTAssertEqual(host.state, .off)

        host.enable()
        XCTAssertNotNil(host.controller)
        XCTAssertTrue(s.fanCurveEnabled)

        host.disable()
        XCTAssertNil(host.controller)
        XCTAssertFalse(s.fanCurveEnabled)
        XCTAssertEqual(host.state, .off)
    }

    func testTheHostStartsTheCurveAgainAtLaunchOnlyWhenItWasChosen() throws {
        let s = try throwawaySettings(owner: "FanCurveHostLaunch")
        s.fanControlEnabled = true
        s.fanCurveEnabled = true
        var made = 0
        let host = FanCurveHost(settings: s, makeEnvironment: { made += 1; return FakeCurveEnvironment() })
        host.startIfChosen()
        XCTAssertEqual(made, 1)
        XCTAssertNotNil(host.controller)
    }

    // MARK: Cannot run

    func testEachUnavailableCaseSendsNothingAndSchedulesNothing() throws {
        // No fan control.
        try make(fanControl: false)
        controller.start()
        XCTAssertEqual(controller.state, .unavailable(.fanControlOff))
        XCTAssertTrue(env.timers.isEmpty); XCTAssertEqual(env.fakeWire.connectCalls, 0)

        // No helper installed.
        try make(); env.helperInstalled = false
        controller.start()
        XCTAssertEqual(controller.state, .unavailable(.helperMissing))
        XCTAssertTrue(env.timers.isEmpty); XCTAssertEqual(env.fakeWire.connectCalls, 0)

        // No fans.
        try make(); env.fanList = []
        controller.start()
        XCTAssertEqual(controller.state, .unavailable(.noFans))
        XCTAssertTrue(env.timers.isEmpty); XCTAssertEqual(env.fakeWire.connectCalls, 0)

        // A helper that speaks 5: connected, then let go of, nothing sent, nothing scheduled.
        try make(); env.fakeWire.version = 5
        controller.start()
        XCTAssertEqual(controller.state, .unavailable(.helperTooOld))
        XCTAssertTrue(env.fakeWire.sent.isEmpty)
        XCTAssertTrue(env.timers.isEmpty)
        XCTAssertEqual(env.fakeWire.disconnectCalls, 1)
        XCTAssertEqual(env.observersLive, 0)
    }

    // MARK: Cadence and leases

    func testACoolSteadyRunLooksEveryFiveSecondsAndRenewsAFifteenSecondLease() throws {
        try make()
        env.dies = [("Tp01", 40)]                       // cool: the curve says off
        controller.start()
        XCTAssertEqual(controller.state, .running(percent: 0))
        let first = env.fakeWire.leased
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0].0, FanTarget(index: 0, rpm: 0))
        XCTAssertEqual(first[0].1, 15)
        XCTAssertEqual(env.liveTimer?.after, 5)
        XCTAssertEqual(env.liveTimer?.leeway ?? 0, 1.25, accuracy: 0.001)

        env.fire(after: 2)                              // too soon to renew an unchanged target
        XCTAssertEqual(env.fakeWire.leased.count, 1)
        env.fire(after: 5)                              // a third of the lease has passed
        XCTAssertEqual(env.fakeWire.leased.count, 2)
        XCTAssertEqual(env.fakeWire.leased[1].1, 15)
    }

    // The jump, at the controller: where the hold wants nothing the fans are STOPPED (a leased 0 rpm, so Anode freezing
    // still gives them back), and over the target they are on at the minimum or more.
    func testWhereTheHoldWantsNothingTheFansAreStoppedAndOverTheTargetTheyAreOn() throws {
        try make()
        env.dies = [("Tp01", 40)]
        controller.start()
        XCTAssertEqual(controller.state, .running(percent: 0))
        XCTAssertEqual(env.fakeWire.leased.first?.0, FanTarget(index: 0, rpm: 0))
        XCTAssertEqual(env.fakeWire.leased.first?.1, 15, "still leased: a frozen Anode hands the fan back to macOS")
        XCTAssertEqual(env.fakeWire.releases, 0)
        XCTAssertEqual(env.liveTimer?.after, 5)

        env.dies = [("Tp01", 74)]                       // 4 over the target of 70
        env.fire(after: 60)
        guard case .running(let p) = controller.state else { return XCTFail("\(controller.state)") }
        XCTAssertGreaterThan(p, 0)
        XCTAssertEqual(env.fakeWire.leased.last?.0, FanTarget(index: 0, rpm: rpm(at: p)))
        XCTAssertGreaterThan(env.fakeWire.leased.last!.0.rpm, 2316, "on: at least the minimum of 2317")
    }

    // A hot start is looked at every second on a ten-second lease, and the first step is a small one: the fans work up
    // to speed, they are not sent straight to it.
    func testAHotRunLooksAboutEverySecondOnATenSecondLeaseAndStartsWithASmallStep() throws {
        try make()
        env.dies = [("Tp01", 80)]
        controller.start()
        XCTAssertEqual(env.fakeWire.leased.first?.1, 10)
        let first = env.fakeWire.leased.first!.0.rpm
        XCTAssertGreaterThan(first, 2316)
        XCTAssertLessThan(first, rpm(at: 6), "a first small step")
        XCTAssertEqual(env.liveTimer?.after ?? 0, 1, accuracy: 0.001)
    }

    // Sent at once, and eased: a chip that heats up after the hold started rises at the normal limit, no more than 20
    // points in the second that passed (the slow start is only for a chip that was already hot when the hold began).
    func testAChangedTargetIsSentAtOnceAndEasedIn() throws {
        try make()
        controller.start()
        env.dies = [("Tp01", 84)]
        env.fire(after: 1)
        XCTAssertEqual(env.fakeWire.leased.count, 2)
        XCTAssertGreaterThan(env.fakeWire.leased[1].0.rpm, 2316)
        XCTAssertLessThanOrEqual(env.fakeWire.leased[1].0.rpm, rpm(at: 20.01))
    }

    func testTwoFansWithDifferentRangesGetTheirOwnRpmForTheSamePercent() throws {
        try make()
        env.fanList = [FanInfo(index: 0, currentRPM: 0, minRPM: 2317, maxRPM: 7826, targetRPM: nil),
                       FanInfo(index: 1, currentRPM: 0, minRPM: 2500, maxRPM: 6500, targetRPM: nil)]
        env.dies = [("Tp01", 80)]
        controller.start()
        guard case .running(let p) = controller.state else { return XCTFail("\(controller.state)") }
        let sent = env.fakeWire.leased.map(\.0)
        XCTAssertEqual(sent, [FanTarget(index: 0, rpm: rpm(at: p)),
                              FanTarget(index: 1, rpm: rpm(at: p, 2500, 6500))])
        XCTAssertGreaterThan(p, 0)
    }

    // The flight recorder: a start line, then one line for every look, with what was seen and why.
    func testEveryLookIsRecordedWithWhatWasSeen() throws {
        try make()
        env.dies = [("Tp01", 60), ("Tp02", 62), ("Tg01", 58)]
        controller.start()
        XCTAssertTrue(env.traces.first?.contains(" event start ") ?? false, "\(env.traces)")
        let looks = env.traces.filter { $0.contains(" look ") }
        XCTAssertEqual(looks.count, 1)
        let line = looks[0]
        XCTAssertTrue(line.contains("peak=62.0"), line)
        XCTAssertTrue(line.contains("top=Tp02:62.0,Tp01:60.0,Tg01:58.0"), line)
        XCTAssertTrue(line.contains("pressure=nominal"), line)
        env.fire(after: 5)
        XCTAssertEqual(env.traces.filter { $0.contains(" look ") }.count, 2)
        controller.stop(releasing: true)
        XCTAssertTrue(env.traces.last?.contains(" event stop ") ?? false, "\(env.traces)")
    }

    func testTheTraceFlagsALookThatCameLate() throws {
        try make()
        controller.start()
        env.fire(after: 40)                             // planned 5 s, came 40 s later
        XCTAssertTrue(env.traces.last?.contains("LATE+") ?? false, "\(env.traces)")
    }

    // The Fans tab must be able to say why the fans are loud while the held temperature is far off.
    func testTheHottestDieOverItsLimitIsNamedAsTheReasonForFullSpeed() throws {
        try make(curveSensor: .cpuAverage)
        env.dies = [("Tp01", 60), ("Tp02", 60), ("Tg01", 60)]
        controller.start()
        XCTAssertNil(controller.protection)
        env.dies = [("Tp01", 60), ("Tp02", 60), ("Tg01", 98)]
        env.fire(after: 1)
        XCTAssertEqual(controller.protection, .hotDie(peakC: 98))
        env.dies = [("Tp01", 60), ("Tp02", 60), ("Tg01", 60)]
        env.fire(after: 1)
        XCTAssertNil(controller.protection, "and it is gone as soon as the die is under its limit")
    }

    func testTheChosenSensorIsTheOneFollowed() throws {
        try make(curveSensor: .cpuAverage)
        env.dies = [("Tp01", 60), ("Tp02", 60), ("Tg01", 90)]          // the GPU is hot, the CPU is not
        controller.start()
        XCTAssertEqual(env.fakeWire.leased.first?.0.rpm, 0, "the CPU is cool and the hold follows the CPU: stopped")
        // But the ceiling always looks at the hottest die: at 95 the answer is full speed whatever was chosen.
        env.dies = [("Tp01", 60), ("Tp02", 60), ("Tg01", 96)]
        env.fire(after: 1)
        env.fire(after: 1)
        env.fire(after: 1)                              // one look is not enough; two seconds of it is
        for _ in 0..<4 { env.fire(after: 1) }           // and then a quick climb, not a step
        XCTAssertEqual(env.fakeWire.leased.last?.0.rpm, 7826)
    }

    // MARK: Losing and finding the sensor

    func testALostSensorGivesTheFansBackAndTheHoldWaitsBeforeTakingThemAgain() throws {
        try make()
        controller.start()
        env.dies = []
        env.fire(after: 13)                             // the held dies are 12 s old now: gone
        XCTAssertEqual(env.fakeWire.releases, 1)
        XCTAssertEqual(controller.state, .waiting(.noSensor))
        XCTAssertEqual(env.liveTimer?.after, 5)

        env.dies = [("Tp01", 55)]
        env.fire(after: 5)
        XCTAssertEqual(controller.state, .waiting(.settling))
        let sentBefore = env.fakeWire.leased.count
        env.fire(after: 5)
        XCTAssertEqual(env.fakeWire.leased.count, sentBefore, "still settling: nothing may be sent")
        env.fire(after: 6)                              // 11 s of good readings
        XCTAssertEqual(env.fakeWire.leased.count, sentBefore + 1)
        XCTAssertEqual(controller.state, .running(percent: 0))
    }

    // MARK: Stopping

    func testStoppingGivesTheFansBackWithReleaseFansNeverReleaseAll() throws {
        try make()
        controller.start()
        controller.stop(releasing: true)
        XCTAssertEqual(env.fakeWire.releases, 1)
        XCTAssertEqual(env.fakeWire.releaseAlls, 0, "releaseAll would end a Hard Drain")
        XCTAssertEqual(controller.state, .off)
        XCTAssertTrue(env.timers.allSatisfy { $0.token.cancelled })
        XCTAssertEqual(env.observersLive, 0)
        XCTAssertEqual(env.fakeWire.disconnectCalls, 1)
    }

    // Review Focus 5, and the two-fan case: the curve gives back every fan it holds (fans only) BEFORE the manual write,
    // so a fan the manual write does not touch is not left pinned at the curve's last speed with no lease.
    func testAManualWriteGivesBackTheCurvesFansFirstWithReleaseFansNeverReleaseAll() throws {
        try make()
        env.fanList = [FanInfo(index: 0, currentRPM: 0, minRPM: 2317, maxRPM: 7826, targetRPM: nil),
                       FanInfo(index: 1, currentRPM: 0, minRPM: 2317, maxRPM: 7826, targetRPM: nil)]
        settings.fanCurveEnabled = true
        controller.start()
        XCTAssertEqual(env.fakeWire.leased.count, 2)
        let before = env.fakeWire.sent.count
        controller.noteManualWrite()
        XCTAssertEqual(Array(env.fakeWire.sent.dropFirst(before)), [.releaseFans],
                       "one fans-only release, and nothing that would end a Hard Drain")
        XCTAssertEqual(env.fakeWire.releaseAlls, 0)
        XCTAssertFalse(settings.fanCurveEnabled)
        XCTAssertEqual(controller.state, .off)
        XCTAssertTrue(env.timers.allSatisfy { $0.token.cancelled })
        XCTAssertEqual(env.observersLive, 0)
    }

    func testAManualWriteWhileNothingIsHeldSendsNothing() throws {
        try make()
        env.dies = []                                   // no sensor: the curve is running but holds no fan
        settings.fanCurveEnabled = true
        controller.start()
        XCTAssertEqual(controller.state, .waiting(.noSensor))
        let before = env.fakeWire.sent.count
        controller.noteManualWrite()
        XCTAssertEqual(env.fakeWire.sent.count, before)
        XCTAssertFalse(settings.fanCurveEnabled)
    }

    // A fan with a range the helper would refuse is left out, so one bad reading cannot make every send fail.
    func testAFanWithAnUnusableRangeIsLeftOut() throws {
        try make()
        env.fanList = [FanInfo(index: 0, currentRPM: 0, minRPM: 2317, maxRPM: 7826, targetRPM: nil),
                       FanInfo(index: 1, currentRPM: 0, minRPM: 0, maxRPM: 0, targetRPM: nil)]
        controller.start()
        XCTAssertEqual(env.fakeWire.leased.map(\.0.index), [0])
        try make()
        env.fanList = [FanInfo(index: 0, currentRPM: 0, minRPM: 5000, maxRPM: 4000, targetRPM: nil)]
        controller.start()
        XCTAssertEqual(controller.state, .unavailable(.noFans))
    }

    func testAHelperUninstalledWhileRunningGivesTheFansBackAndStops() throws {
        try make()
        controller.start()
        env.helperInstalled = false
        env.fire(after: 5)
        XCTAssertEqual(controller.state, .unavailable(.helperMissing))
        XCTAssertEqual(env.fakeWire.releases, 1)
        XCTAssertTrue(env.timers.allSatisfy { $0.token.cancelled })
    }

    func testTheHostLooksAgainWhenWhatItWasWaitingForHappens() throws {
        let s = try throwawaySettings(owner: "FanCurveHostRetry")
        s.fanControlEnabled = true
        let fake = FakeCurveEnvironment()
        fake.helperInstalled = false
        let host = FanCurveHost(settings: s, makeEnvironment: { fake })
        host.enable()
        XCTAssertEqual(host.state, .unavailable(.helperMissing))

        host.retry()                                    // still not there: stays parked, sends nothing
        XCTAssertEqual(host.state, .unavailable(.helperMissing))
        XCTAssertTrue(fake.fakeWire.sent.isEmpty)

        fake.helperInstalled = true                     // the helper was installed
        host.retry()
        XCTAssertEqual(host.state, .running(percent: 0))
    }

    func testAManualWriteEndsAParkedCurveForGoodToo() throws {
        let s = try throwawaySettings(owner: "FanCurveHostParked")
        s.fanControlEnabled = true
        let fake = FakeCurveEnvironment()
        fake.fakeWire.version = 5
        let host = FanCurveHost(settings: s, makeEnvironment: { fake })
        host.enable()
        XCTAssertEqual(host.state, .unavailable(.helperTooOld))
        host.noteManualWrite()
        XCTAssertNil(host.controller)
        XCTAssertFalse(s.fanCurveEnabled, "it would come back at the next launch")
    }

    func testAManualWriteWithTheCurveNotRunningChangesNothing() throws {
        try make()
        settings.fanCurveEnabled = true
        controller.noteManualWrite()
        XCTAssertTrue(settings.fanCurveEnabled, "nothing was running, so nothing is turned off")
    }

    func testTurningFanControlOffWhileRunningGivesTheFansBack() throws {
        try make()
        controller.start()
        settings.fanControlEnabled = false
        env.fire(after: 5)
        XCTAssertEqual(env.fakeWire.releases, 1)
        XCTAssertEqual(controller.state, .unavailable(.fanControlOff))
        XCTAssertTrue(env.timers.allSatisfy { $0.token.cancelled })
    }

    // MARK: Sleep, pressure and a refusing helper

    func testSleepStopsTheTimerAndWakeLooksAtOnce() throws {
        try make()
        controller.start()
        let timersBefore = env.timers.count
        env.sleepWatchers[0].will()
        XCTAssertNil(env.liveTimer)
        env.sleepWatchers[0].did()
        XCTAssertEqual(env.timers.count, timersBefore + 1, "one new look, one new timer")
        XCTAssertNotNil(env.liveTimer)
    }

    func testAPressureChangeLooksAtOnceAndWritesOneEvidenceLine() throws {
        try make()
        controller.start()
        env.pressureValue = .serious
        env.pressureWatchers[0].fire()
        XCTAssertEqual(env.fakeWire.leased.last?.0.rpm, 7826)
        XCTAssertEqual(env.evidence.count, 1)
        XCTAssertTrue(env.evidence[0].contains("thermalState=serious"))
        XCTAssertTrue(env.evidence[0].contains("Apple M5 Pro"))

        env.pressureWatchers[0].fire()                  // nothing changed
        XCTAssertEqual(env.evidence.count, 1)
        env.pressureValue = .nominal
        env.pressureWatchers[0].fire()                  // back to normal: not worth a line
        XCTAssertEqual(env.evidence.count, 1)
    }

    func testARefusingHelperShowsAsWaitingAndIsRetriedByConnectingAgain() throws {
        try make()
        env.fakeWire.replyOK = false
        controller.start()
        XCTAssertEqual(controller.state, .waiting(.helperUnreachable))
        XCTAssertEqual(env.fakeWire.connectCalls, 1)
        env.fakeWire.replyOK = true
        env.fire(after: 5)
        XCTAssertEqual(env.fakeWire.connectCalls, 2)
        XCTAssertEqual(controller.state, .running(percent: 0))
    }

    func testAHelperThatDoesNotAnswerAtStartIsRetried() throws {
        try make()
        env.fakeWire.connectAnswers = false
        controller.start()
        XCTAssertEqual(controller.state, .waiting(.helperUnreachable))
        XCTAssertEqual(env.liveTimer?.after, 5)
        env.fakeWire.connectAnswers = true
        env.fire(after: 5)
        XCTAssertEqual(controller.state, .running(percent: 0))
    }

    func testTheStateCallbackFiresOnlyWhenTheStateChanges() throws {
        try make()
        var calls = 0
        controller.onStateChange = { calls += 1 }
        controller.start()
        let afterStart = calls
        XCTAssertGreaterThanOrEqual(afterStart, 1)
        env.fire(after: 5)                              // same state, renewed
        env.fire(after: 5)
        XCTAssertEqual(calls, afterStart)
    }
}
