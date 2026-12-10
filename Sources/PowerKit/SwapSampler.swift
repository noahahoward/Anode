import Darwin
import Foundation

/// How much of each process's memory is swapped out or compressed, for the Memory views.
///
/// WHAT THE NUMBER IS. `proc_pidinfo(PROC_PIDREGIONINFO)` reports `pri_pages_swapped_out` for every memory region of a
/// process, and it answers for the caller's own processes with no privilege at all. macOS does not tell "compressed in
/// RAM" from "written to the swap file" per process (the compressor swaps whole segments), so the figure is both, counted
/// at the UNCOMPRESSED size, which is the same basis as the Memory column (`ri_phys_footprint`). Summed over the apps it
/// can pass `vm.swapusage` (measured: 9.1 GB against 3.4 GB in the swap file), and the views say "swapped or compressed"
/// for that reason. It is a different quantity from footprint minus resident, which is not usable: a Brave renderer reads
/// more resident than footprint.
///
/// WHEN IT RUNS. Never on its own. The window's refresh calls `tick(active:now:)` once per tick with whether a RAM view is
/// on screen; while it is, one sweep runs on a background queue every `interval` seconds, and when it is not the result is
/// dropped and nothing is read at all. No timer lives here, so a closed window or another tab costs a flag check.
///
/// WHAT A SWEEP COSTS. The walk is per region (Brave's largest process has ~21,000), and a full pass over every process on
/// this Mac took 0.72 s, which is why a process under `footprintFloor` is not walked: its swapped memory cannot exceed its
/// footprint, so skipping it loses at most that much per process and removes most of the calls.
public final class SwapSampler {

    /// Seconds between sweeps while a RAM view is open.
    public static let interval: TimeInterval = 20
    /// A process whose footprint is under this is not walked.
    public static let footprintFloor: UInt64 = 32 * 1024 * 1024

    /// One readable process, as discovery lists it.
    public typealias Candidate = (pid: pid_t, footprint: UInt64)

    private let candidates: () -> [Candidate]
    private let swappedBytes: (pid_t) -> UInt64?
    private let run: (@escaping () -> Void) -> Void

    private let lock = NSLock()
    /// The last finished sweep, by pid. nil before the first one lands and after the views close.
    private var result: [pid_t: UInt64]?
    private var lastStart: Date?
    private var inFlight = false
    /// Bumped by every clear, so a sweep that was already running when the views closed cannot put its answer back.
    private var generation = 0

    /// - Parameters:
    ///   - candidates: every readable process and its footprint (off the main thread).
    ///   - swappedBytes: one process's swapped-or-compressed bytes, nil when it cannot be read (off the main thread).
    ///   - run: where a sweep executes. A background queue by default; tests run it inline.
    public init(candidates: @escaping () -> [Candidate] = SwapSampler.discover,
                swappedBytes: @escaping (pid_t) -> UInt64? = SwapSampler.swappedBytes(of:),
                run: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .utility).async(execute: $0) }) {
        self.candidates = candidates
        self.swappedBytes = swappedBytes
        self.run = run
    }

    /// Called once per refresh tick, on the main thread. `active` is whether a RAM view is showing.
    public func tick(active: Bool, now: Date = Date()) {
        lock.lock()
        guard active else {
            // Closing the views forgets everything: a column must show "not measured" rather than a minute-old reading.
            if result != nil || lastStart != nil { generation += 1 }
            result = nil
            lastStart = nil
            lock.unlock()
            return
        }
        if inFlight || (lastStart.map { now.timeIntervalSince($0) < Self.interval } ?? false) {
            lock.unlock()
            return
        }
        inFlight = true
        lastStart = now
        let mine = generation
        lock.unlock()

        run { [self] in
            let measured = Self.sweep(candidates: candidates(), floor: Self.footprintFloor, swappedBytes: swappedBytes)
            lock.lock()
            inFlight = false
            if generation == mine { result = measured }
            lock.unlock()
        }
    }

    /// The pure part of a sweep: walk every candidate at or above the floor and keep what could be read.
    public static func sweep(candidates: [Candidate], floor: UInt64,
                             swappedBytes: (pid_t) -> UInt64?) -> [pid_t: UInt64] {
        var out: [pid_t: UInt64] = [:]
        for c in candidates where c.footprint >= floor {
            if let b = swappedBytes(c.pid) { out[c.pid] = b }
        }
        return out
    }

    /// An app's total over its processes. nil when none of them was measured (before the first sweep, with the views
    /// closed, or an app whose processes are all under the floor), so the table shows "—" and never a 0 that claims the
    /// app was read and found nothing swapped. A process that WAS read at zero counts, and makes the total 0.
    ///
    /// By pid, not by pid plus start time: a result is at most `interval` old and macOS hands pids out in order, so a
    /// pid cannot come back inside that window.
    public func bytes(forPids pids: [pid_t]) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard let result else { return nil }
        var total: UInt64 = 0
        var any = false
        for pid in pids {
            if let b = result[pid] { total &+= b; any = true }
        }
        return any ? total : nil
    }

    // MARK: Reading the system

    /// Every readable process with its footprint: one `proc_pid_rusage` each, no path lookups.
    public static func discover() -> [Candidate] {
        ProcessSampler.footprints().map { (pid: $0.pid, footprint: $0.footprint) }
    }

    /// Swapped-out pages of one process, summed over its regions and multiplied by the page size. nil for another user's
    /// process (EPERM) or one that has exited. A process that exits mid-walk returns what was summed so far, which is
    /// no worse than a process that exited a moment later.
    public static func swappedBytes(of pid: pid_t) -> UInt64? {
        var address: UInt64 = 0
        var pages: UInt64 = 0
        var sawRegion = false
        let size = Int32(MemoryLayout<proc_regioninfo>.size)
        while true {
            var info = proc_regioninfo()
            let n = proc_pidinfo(pid, PROC_PIDREGIONINFO, address, &info, size)
            if n < size { break }
            sawRegion = true
            pages &+= UInt64(info.pri_pages_swapped_out)
            let next = info.pri_address &+ info.pri_size
            // A region that does not move the cursor forward would loop forever.
            if next <= address { break }
            address = next
        }
        guard sawRegion else { return nil }
        return pages &* UInt64(vm_page_size)
    }
}
