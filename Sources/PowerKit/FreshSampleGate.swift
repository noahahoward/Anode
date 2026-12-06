import Foundation

/// When the local API may ask the app for a fresh sample, so that many callers cost one.
///
/// Anode samples little while its window is closed. A request for something not sampled lately makes the app take a sample
/// through its own sampling queue; this decides whether that is needed at all:
///   · a sample is already being taken: wait for it, do not start another;
///   · one finished less than `minSpacing` ago: use it;
///   · otherwise: take one.
/// A program polling in a tight loop therefore costs at most one sample every `minSpacing` seconds, however many ask.
///
/// A sample that never reports back (the app's queue wedged) does not block the API for ever: after `giveUpAfter` seconds the
/// next request starts one again.
public final class FreshSampleGate {

    public enum Decision: Equatable {
        case sampleNow
        case waitForRunning
        case useLatest
    }

    private let minSpacing: TimeInterval
    private let giveUpAfter: TimeInterval
    private let lock = NSLock()
    private var beganAt: Date?
    private var finishedAt: Date?

    public init(minSpacing: TimeInterval = 2, giveUpAfter: TimeInterval = 30) {
        self.minSpacing = minSpacing
        self.giveUpAfter = giveUpAfter
    }

    public func decide(now: Date) -> Decision {
        lock.lock()
        defer { lock.unlock() }
        if let began = beganAt, now.timeIntervalSince(began) < giveUpAfter { return .waitForRunning }
        if let done = finishedAt, now.timeIntervalSince(done) < minSpacing { return .useLatest }
        return .sampleNow
    }

    public func began(at: Date) {
        lock.lock()
        beganAt = at
        lock.unlock()
    }

    /// Frees the gate whatever came before: a second `began` in a row does not need a second `finished`.
    public func finished(at: Date) {
        lock.lock()
        beganAt = nil
        finishedAt = at
        lock.unlock()
    }
}
