import Foundation

/// Asks the person to prove who they are: Touch ID or the password. A protocol so the state machine is tested without a
/// prompt. The completion is called on the main thread.
public protocol Authenticator {
    func authenticate(reason: String, completion: @escaping (Bool) -> Void)
}

/// Whether the taskbar's hidden-apps list is open to the person. Locked until a successful prompt; locks again when
/// someone closes the list, when the Mac locks or sleeps, or after `timeout` seconds. Main thread only.
public final class TaskbarReveal {
    private let authenticator: Authenticator
    private let now: () -> Date
    private let timeout: TimeInterval
    private var unlockedAt: Date?
    private var asking = false

    public init(authenticator: Authenticator, now: @escaping () -> Date = Date.init, timeout: TimeInterval = 300) {
        self.authenticator = authenticator
        self.now = now
        self.timeout = timeout
    }

    public var isUnlocked: Bool { unlockedAt != nil }

    /// Show the prompt, once at a time: a second request while one is open is ignored (its completion is not called). Already
    /// unlocked answers yes without asking again.
    public func requestUnlock(completion: @escaping (Bool) -> Void) {
        if isUnlocked { return completion(true) }
        guard !asking else { return }
        asking = true
        authenticator.authenticate(reason: "show the apps hidden from the taskbar") { [weak self] ok in
            guard let self else { return }
            self.asking = false
            if ok { self.unlockedAt = self.now() }
            completion(ok)
        }
    }

    public func lock() { unlockedAt = nil }

    public func screenLockedOrSlept() { lock() }

    /// Called every so often by something that already runs: locks once `timeout` has passed since the unlock.
    public func tick() {
        if let unlockedAt, now().timeIntervalSince(unlockedAt) >= timeout { lock() }
    }
}
