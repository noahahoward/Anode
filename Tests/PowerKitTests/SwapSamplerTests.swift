import XCTest
@testable import PowerKit

/// Swapped memory by app: which processes are read, when a sweep runs, and what a total of "not measured" means.
/// Everything here runs on injected readers; no real process is walked.
final class SwapSamplerTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 5_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    private let mb: UInt64 = 1024 * 1024

    /// A sampler over a fixed process list that reads synchronously and counts the sweeps and the reads.
    private final class Rig {
        var sweeps = 0
        var reads: [pid_t] = []
        let sampler: SwapSampler
        init(_ candidates: [SwapSampler.Candidate], swapped: [pid_t: UInt64]) {
            var rig: Rig?
            sampler = SwapSampler(
                candidates: { rig?.sweeps += 1; return candidates },
                swappedBytes: { pid in rig?.reads.append(pid); return swapped[pid] },
                run: { $0() })
            rig = self
        }
    }

    // MARK: What a sweep reads

    func testAProcessUnderTheFloorIsNotReadAndOneAtTheFloorIs() {
        let floor = SwapSampler.footprintFloor
        var read: [pid_t] = []
        let out = SwapSampler.sweep(
            candidates: [(pid: 1, footprint: floor - 1), (pid: 2, footprint: floor), (pid: 3, footprint: floor * 10)],
            floor: floor, swappedBytes: { read.append($0); return UInt64($0) * 100 })
        XCTAssertEqual(read, [2, 3])
        XCTAssertEqual(out, [2: 200, 3: 300])
    }

    func testAProcessThatCannotBeReadIsLeftOutNotCountedAsZero() {
        let out = SwapSampler.sweep(candidates: [(pid: 7, footprint: 100 * mb), (pid: 8, footprint: 100 * mb)],
                                    floor: 0, swappedBytes: { $0 == 7 ? nil : 0 })
        XCTAssertNil(out[7])
        XCTAssertEqual(out[8], 0)
    }

    // MARK: An app's total

    func testAnAppsTotalIsTheSumOfItsMeasuredProcesses() {
        let rig = Rig([(pid: 10, footprint: 100 * mb), (pid: 11, footprint: 100 * mb), (pid: 12, footprint: 100 * mb)],
                      swapped: [10: 5 * mb, 11: 7 * mb, 12: 100 * mb])
        rig.sampler.tick(active: true, now: at(0))
        XCTAssertEqual(rig.sampler.bytes(forPids: [10, 11]), 12 * mb, "pid 12 belongs to another app")
    }

    func testAnAppWithNoMeasuredProcessIsNotMeasuredRatherThanZero() {
        let rig = Rig([(pid: 10, footprint: 100 * mb), (pid: 11, footprint: mb)], swapped: [10: 5 * mb, 11: mb])
        XCTAssertNil(rig.sampler.bytes(forPids: [10]), "nothing has been swept yet")
        rig.sampler.tick(active: true, now: at(0))
        XCTAssertNil(rig.sampler.bytes(forPids: [11]), "its only process is under the floor, so it was never read")
        XCTAssertNil(rig.sampler.bytes(forPids: []))
    }

    func testAProcessReadAtZeroMakesTheTotalZeroNotMissing() {
        let rig = Rig([(pid: 10, footprint: 100 * mb)], swapped: [10: 0])
        rig.sampler.tick(active: true, now: at(0))
        XCTAssertEqual(rig.sampler.bytes(forPids: [10]), 0)
    }

    func testPartlyMeasuredAppSumsWhatWasRead() {
        let rig = Rig([(pid: 10, footprint: 100 * mb), (pid: 11, footprint: mb)], swapped: [10: 9 * mb, 11: 9 * mb])
        rig.sampler.tick(active: true, now: at(0))
        XCTAssertEqual(rig.sampler.bytes(forPids: [10, 11]), 9 * mb, "the small process was not walked")
    }

    // MARK: When it runs

    func testNothingIsReadWhileNoRAMViewIsOpen() {
        let rig = Rig([(pid: 10, footprint: 100 * mb)], swapped: [10: mb])
        for i in 0..<5 { rig.sampler.tick(active: false, now: at(Double(i) * 100)) }
        XCTAssertEqual(rig.sweeps, 0)
        XCTAssertTrue(rig.reads.isEmpty)
        XCTAssertNil(rig.sampler.bytes(forPids: [10]))
    }

    func testOneSweepRunsAtOnceAndThenOnlyEveryInterval() {
        let rig = Rig([(pid: 10, footprint: 100 * mb)], swapped: [10: mb])
        rig.sampler.tick(active: true, now: at(0))
        XCTAssertEqual(rig.sweeps, 1, "opening the view sweeps at once")
        rig.sampler.tick(active: true, now: at(2))
        rig.sampler.tick(active: true, now: at(SwapSampler.interval - 0.1))
        XCTAssertEqual(rig.sweeps, 1)
        rig.sampler.tick(active: true, now: at(SwapSampler.interval))
        XCTAssertEqual(rig.sweeps, 2)
    }

    func testClosingTheViewsForgetsTheResultAndReopeningSweepsAtOnce() {
        let rig = Rig([(pid: 10, footprint: 100 * mb)], swapped: [10: mb])
        rig.sampler.tick(active: true, now: at(0))
        XCTAssertEqual(rig.sampler.bytes(forPids: [10]), mb)
        rig.sampler.tick(active: false, now: at(1))
        XCTAssertNil(rig.sampler.bytes(forPids: [10]), "a column must not show a reading from before the views closed")
        rig.sampler.tick(active: true, now: at(2))
        XCTAssertEqual(rig.sweeps, 2, "reopening within the interval still sweeps at once")
        XCTAssertEqual(rig.sampler.bytes(forPids: [10]), mb)
    }

    func testASweepStillRunningWhenTheViewsCloseCannotPutItsAnswerBack() {
        var pending: (() -> Void)?
        let sampler = SwapSampler(candidates: { [(pid: 10, footprint: 100 * self.mb)] },
                                  swappedBytes: { _ in self.mb },
                                  run: { pending = $0 })
        sampler.tick(active: true, now: at(0))
        sampler.tick(active: false, now: at(1))
        pending?()
        XCTAssertNil(sampler.bytes(forPids: [10]))
        // And the stale sweep finishing frees the sampler to start a fresh one.
        sampler.tick(active: true, now: at(2))
        XCTAssertNotNil(pending)
    }

    func testASlowSweepIsNotStackedOnItself() {
        var queued: [() -> Void] = []
        let sampler = SwapSampler(candidates: { [(pid: 10, footprint: 100 * self.mb)] },
                                  swappedBytes: { _ in self.mb },
                                  run: { queued.append($0) })
        sampler.tick(active: true, now: at(0))
        sampler.tick(active: true, now: at(SwapSampler.interval * 3))
        XCTAssertEqual(queued.count, 1, "the first sweep has not finished")
    }

    // MARK: The real reader

    /// Our own process is readable and has regions; a pid that does not exist is not readable.
    func testTheRealReaderReadsOurselvesAndRefusesAProcessThatIsNotThere() {
        XCTAssertNotNil(SwapSampler.swappedBytes(of: getpid()))
        XCTAssertNil(SwapSampler.swappedBytes(of: 1_999_999))
    }
}
