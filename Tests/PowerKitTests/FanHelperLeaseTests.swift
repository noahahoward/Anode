import XCTest
@testable import PowerKit
@testable import AnodeApp

/// The helper's lease on a fan target (protocol 6): a fan the curve holds is handed back, fans only, when Anode stops
/// renewing it, and a plain slider hold has no lease at all.
final class FanHelperLeaseTests: XCTestCase {

    private let limits = FanPolicy.Limits(minRPM: 2317, maxRPM: 7826)
    private let t0 = Date(timeIntervalSince1970: 3_000_000)
    private var clock: Date!
    private var fans: FakeFans!
    private var charge: FakeChargeHardware!
    private var logLines: [String] = []

    override func setUp() {
        super.setUp()
        clock = t0
        fans = FakeFans([0: limits])
        fans.seedTarget(0, 0)
        fans.seedMode(0, SMCFanMode.automatic)
        charge = FakeChargeHardware(percent: 77, onAC: true)
        logLines = []
    }

    private func makeServer(withCharger: Bool = false) -> FanHelperServer {
        let server = FanHelperServer(
            hardware: fans,
            configuration: .init(socketPath: NSTemporaryDirectory() + "bs-unused.sock",
                                 ownerUID: getuid(),
                                 pin: .signingIdentifier(FanDaemon.clientSigningIdentifier)),
            log: { [unowned self] in self.logLines.append($0) },
            charge: withCharger ? charge : nil)
        server.chargeTiming = .immediate
        server.now = { [unowned self] in self.clock }
        return server
    }

    private func leased(_ rpm: Double, lease: Double) -> FanRequest {
        .command(.setLeasedTarget(FanTarget(index: 0, rpm: rpm), leaseSeconds: lease))
    }

    private var fanIsHeld: Bool { fans.readMode(index: 0) == SMCFanMode.forced }

    // MARK: The lease

    func testALeasedTargetHoldsAndIsHandedBackWhenNotRenewed() {
        let server = makeServer()
        XCTAssertTrue(server.handle(leased(5000, lease: 15)).ok)
        XCTAssertTrue(fanIsHeld)
        XCTAssertEqual(server.leaseDeadline, t0.addingTimeInterval(15))

        clock = t0.addingTimeInterval(14)
        server.expireLeaseIfDue()
        XCTAssertTrue(fanIsHeld, "released early")

        clock = t0.addingTimeInterval(15)
        server.expireLeaseIfDue()
        XCTAssertFalse(fanIsHeld, "the lease ran out and the fan is still held")
        XCTAssertNil(server.leaseDeadline)
        XCTAssertTrue(logLines.contains { $0.contains("lease") }, "the log should say why: \(logLines)")
    }

    func testRenewingBeforeTheDeadlineMovesIt() {
        let server = makeServer()
        _ = server.handle(leased(5000, lease: 15))
        clock = t0.addingTimeInterval(10)
        XCTAssertTrue(server.handle(leased(5200, lease: 15)).ok)
        XCTAssertEqual(server.leaseDeadline, t0.addingTimeInterval(25))
        clock = t0.addingTimeInterval(20)
        server.expireLeaseIfDue()
        XCTAssertTrue(fanIsHeld)
    }

    func testALeaseOutsideTwoToSixtyOrNotANumberIsRefusedAndWritesNothing() {
        let server = makeServer()
        for bad in [0.0, 1.9, 60.1, 3600, -5, .nan, .infinity] {
            XCTAssertFalse(server.handle(leased(5000, lease: bad)).ok, "\(bad)")
        }
        XCTAssertTrue(fans.writes.isEmpty)
        XCTAssertNil(server.leaseDeadline)
        for edge in [2.0, 60.0] { XCTAssertTrue(server.handle(leased(5000, lease: edge)).ok, "\(edge)") }
    }

    func testARefusedWriteSetsNoLease() {
        let server = makeServer()
        fans.refuseWrites = true
        XCTAssertFalse(server.handle(leased(5000, lease: 15)).ok)
        XCTAssertNil(server.leaseDeadline)
    }

    func testAPlainTargetHasNoLeaseAndClearsOne() {
        let server = makeServer()
        _ = server.handle(leased(5000, lease: 15))
        XCTAssertNotNil(server.leaseDeadline)
        XCTAssertTrue(server.handle(.command(.setTarget(FanTarget(index: 0, rpm: 6000)))).ok)
        XCTAssertNil(server.leaseDeadline)
        clock = t0.addingTimeInterval(500)
        server.expireLeaseIfDue()
        XCTAssertTrue(fanIsHeld, "a slider hold has no lease and must stay")
    }

    // A plain target for one fan must not cancel the lease another fan is held on: a stopped fan would be left stopped
    // if Anode froze after it.
    func testAPlainTargetForOneFanLeavesTheLeaseOfAnotherAlone() {
        fans = FakeFans([0: limits, 1: limits])
        fans.seedTarget(0, 0); fans.seedMode(0, SMCFanMode.automatic)
        fans.seedTarget(1, 0); fans.seedMode(1, SMCFanMode.automatic)
        let server = makeServer()
        XCTAssertTrue(server.handle(.command(.setLeasedTarget(FanTarget(index: 0, rpm: 0), leaseSeconds: 15))).ok)
        XCTAssertTrue(server.handle(.command(.setLeasedTarget(FanTarget(index: 1, rpm: 4000), leaseSeconds: 15))).ok)

        XCTAssertTrue(server.handle(.command(.setTarget(FanTarget(index: 1, rpm: 6000)))).ok)
        XCTAssertEqual(server.leasedFans, [0], "only fan 1's part of the lease ends")
        XCTAssertNotNil(server.leaseDeadline, "fan 0 is still on its lease")

        clock = t0.addingTimeInterval(16)
        server.expireLeaseIfDue()
        XCTAssertFalse(fanIsHeld, "the stopped fan must be handed back when the lease runs out")
        XCTAssertTrue(server.leasedFans.isEmpty)
        XCTAssertNil(server.leaseDeadline)

        // And the last leased fan taking a plain target ends the lease altogether.
        _ = server.handle(leased(5000, lease: 15))
        XCTAssertTrue(server.handle(.command(.setTarget(FanTarget(index: 0, rpm: 6000)))).ok)
        XCTAssertNil(server.leaseDeadline)
    }

    func testReleaseFansAndReleaseAllBothClearTheLease() {
        let server = makeServer()
        _ = server.handle(leased(5000, lease: 15))
        XCTAssertTrue(server.handle(.command(.releaseFans)).ok)
        XCTAssertNil(server.leaseDeadline)
        XCTAssertFalse(fanIsHeld)

        _ = server.handle(leased(5000, lease: 15))
        XCTAssertTrue(server.handle(.command(.releaseAll)).ok)
        XCTAssertNil(server.leaseDeadline)
        XCTAssertFalse(fanIsHeld)
    }

    func testTheLoopWakesForALeaseOnlyWhileOneIsOutstanding() {
        let server = makeServer()
        XCTAssertEqual(server.leaseWakeMilliseconds(), -1, "an idle helper must not be woken")
        _ = server.handle(.command(.setTarget(FanTarget(index: 0, rpm: 6000))))
        XCTAssertEqual(server.leaseWakeMilliseconds(), -1, "a slider hold must not be woken either")
        _ = server.handle(leased(5000, lease: 15))
        XCTAssertEqual(server.leaseWakeMilliseconds(), 15_000)
        clock = t0.addingTimeInterval(20)
        XCTAssertEqual(server.leaseWakeMilliseconds(), 0)
        server.expireLeaseIfDue()
        XCTAssertEqual(server.leaseWakeMilliseconds(), -1)
    }

    // Review Focus 1 and 5: a lapse, or a fans-only release, leaves a discharge alone.
    func testALapsedLeaseReleasesTheFansAndLeavesTheChargerCut() {
        let server = makeServer(withCharger: true)
        XCTAssertTrue(server.handle(.command(.discharge(toPercent: 40))).ok)
        XCTAssertTrue(charge.isCut)
        _ = server.handle(leased(5000, lease: 15))

        clock = t0.addingTimeInterval(16)
        server.expireLeaseIfDue()
        XCTAssertFalse(fanIsHeld)
        XCTAssertTrue(charge.isCut, "a frozen Anode must not end a Hard Drain")
        XCTAssertEqual(server.dischargeTarget, 40)
    }

    func testReleaseFansLeavesADischargeRunningAndReleaseAllEndsIt() {
        let server = makeServer(withCharger: true)
        _ = server.handle(.command(.discharge(toPercent: 40)))
        _ = server.handle(leased(5000, lease: 15))
        XCTAssertTrue(server.handle(.command(.releaseFans)).ok)
        XCTAssertTrue(charge.isCut)
        XCTAssertEqual(server.dischargeTarget, 40)

        XCTAssertTrue(server.handle(.command(.releaseAll)).ok)
        XCTAssertFalse(charge.isCut)
    }

    // The poll timeout: a missing lease must leave every other timed wake alone. (`sooner` reads only its FIRST argument's
    // -1 as "none", so folding in a -1 wake the wrong way turned the idle exit and the discharge floor watch into
    // "wait for ever".)
    func testNoLeaseLeavesTheTimeoutAsItWas() {
        XCTAssertEqual(FanHelperServer.applyingLease(300, wake: -1), 300)
        XCTAssertEqual(FanHelperServer.applyingLease(-1, wake: -1), -1)
        XCTAssertEqual(FanHelperServer.applyingLease(0, wake: -1), 0)
    }

    func testALeaseBringsTheWakeForwardOnly() {
        XCTAssertEqual(FanHelperServer.applyingLease(300, wake: 100), 100)
        XCTAssertEqual(FanHelperServer.applyingLease(-1, wake: 100), 100)
        XCTAssertEqual(FanHelperServer.applyingLease(50, wake: 100), 50)
    }

    // A fan that will not let go when the lease ends is tried again shortly, not left held with nobody to ask.
    func testAReleaseThatFailedWhenTheLeaseEndedIsTriedAgain() {
        let server = makeServer()
        _ = server.handle(leased(5000, lease: 15))
        fans.refuseModeWrites = true

        clock = t0.addingTimeInterval(16)
        server.expireLeaseIfDue()
        XCTAssertTrue(fanIsHeld, "the fan refused to be released")
        XCTAssertEqual(server.leaseDeadline, clock.addingTimeInterval(FanHelperServer.leaseRetrySeconds))

        fans.refuseModeWrites = false
        clock = clock.addingTimeInterval(FanHelperServer.leaseRetrySeconds)
        server.expireLeaseIfDue()
        XCTAssertFalse(fanIsHeld)
        XCTAssertNil(server.leaseDeadline)
    }

    // MARK: Stopping a fan

    // A leased 0 rpm STOPS the fan (forced, target 0), and it is still on a lease. A plain target never can.
    func testALeasedZeroStopsTheFanAndALapseGivesItBack() {
        let server = makeServer()
        XCTAssertTrue(server.handle(leased(0, lease: 15)).ok)
        XCTAssertTrue(fanIsHeld)
        XCTAssertEqual(fans.readTarget(index: 0), 0)
        XCTAssertNotNil(server.leaseDeadline)

        clock = t0.addingTimeInterval(16)
        server.expireLeaseIfDue()
        XCTAssertFalse(fanIsHeld, "a frozen Anode must not leave a stopped fan")
    }

    func testAPlainZeroStillClampsToTheMinimum() {
        let server = makeServer()
        XCTAssertTrue(server.handle(.command(.setTarget(FanTarget(index: 0, rpm: 0)))).ok)
        XCTAssertEqual(fans.readTarget(index: 0), limits.minRPM)
    }

    func testAStopOfAFanWithImplausibleLimitsOrNoFanIsRefused() {
        let server = makeServer()
        XCTAssertFalse(server.handle(.command(.setLeasedTarget(FanTarget(index: 3, rpm: 0), leaseSeconds: 15))).ok)
        let broken = FakeFans([0: FanPolicy.Limits(minRPM: 5000, maxRPM: 4000)])
        let s2 = FanHelperServer(hardware: broken,
                                 configuration: .init(socketPath: NSTemporaryDirectory() + "bs-unused2.sock",
                                                      ownerUID: getuid(),
                                                      pin: .signingIdentifier(FanDaemon.clientSigningIdentifier)),
                                 log: { _ in }, charge: nil)
        XCTAssertFalse(s2.handle(leased(0, lease: 15)).ok)
        XCTAssertTrue(broken.writes.isEmpty)
    }

    // MARK: Protocol

    func testTheHelperSpeaksSevenAndTheAppSendsLeasesOnlyToSevenOrMore() {
        XCTAssertEqual(FanDaemon.protocolVersion, 7)
        XCTAssertFalse(HelperConnection.speaksFanLease(version: 5))
        XCTAssertFalse(HelperConnection.speaksFanLease(version: 6), "6 clamps a 0 to the minimum: it cannot stop a fan")
        XCTAssertTrue(HelperConnection.speaksFanLease(version: 7))
        XCTAssertTrue(HelperConnection.speaksFanLease(version: 8))
        XCTAssertFalse(HelperConnection.speaksFanLease(version: nil))
    }

    func testTheNewCommandsRoundTripThroughTheWireFormat() throws {
        let commands: [FanCommand] = [
            .setLeasedTarget(FanTarget(index: 1, rpm: 4321), leaseSeconds: 15),
            .releaseFans,
        ]
        for c in commands {
            let data = try JSONEncoder().encode(FanRequest.command(c))
            XCTAssertEqual(try JSONDecoder().decode(FanRequest.self, from: data), .command(c))
        }
    }
}
