import XCTest
@testable import PowerKit

final class TaskbarRevealTests: XCTestCase {

    private final class FakeAuth: Authenticator {
        var pending: [(Bool) -> Void] = []
        var asked = 0
        func authenticate(reason: String, completion: @escaping (Bool) -> Void) { asked += 1; pending.append(completion) }
        func answer(_ ok: Bool) { pending.removeFirst()(ok) }
    }

    private var clock = Date(timeIntervalSince1970: 1_000)
    private func make(timeout: TimeInterval = 300) -> (TaskbarReveal, FakeAuth) {
        let auth = FakeAuth()
        return (TaskbarReveal(authenticator: auth, now: { [unowned self] in self.clock }, timeout: timeout), auth)
    }

    func testStartsLocked() {
        XCTAssertFalse(make().0.isUnlocked)
    }

    func testUnlockOnlyAfterSuccess() {
        let (reveal, auth) = make()
        var result: Bool?
        reveal.requestUnlock { result = $0 }
        XCTAssertFalse(reveal.isUnlocked)
        auth.answer(true)
        XCTAssertTrue(reveal.isUnlocked)
        XCTAssertEqual(result, true)
    }

    func testCancelledPromptStaysLocked() {
        let (reveal, auth) = make()
        var result: Bool?
        reveal.requestUnlock { result = $0 }
        auth.answer(false)
        XCTAssertFalse(reveal.isUnlocked)
        XCTAssertEqual(result, false)
    }

    func testSecondRequestWhileOneIsOpenIsIgnored() {
        let (reveal, auth) = make()
        var calls = 0
        reveal.requestUnlock { _ in calls += 1 }
        reveal.requestUnlock { _ in calls += 1 }
        XCTAssertEqual(auth.asked, 1)
        auth.answer(true)
        XCTAssertEqual(calls, 1)
    }

    func testAlreadyUnlockedAnswersYesWithoutAsking() {
        let (reveal, auth) = make()
        reveal.requestUnlock { _ in }
        auth.answer(true)
        var again: Bool?
        reveal.requestUnlock { again = $0 }
        XCTAssertEqual(again, true)
        XCTAssertEqual(auth.asked, 1)
    }

    func testLockAfterTheTimeoutButNotBefore() {
        let (reveal, auth) = make(timeout: 300)
        reveal.requestUnlock { _ in }
        auth.answer(true)
        clock = clock.addingTimeInterval(299)
        reveal.tick()
        XCTAssertTrue(reveal.isUnlocked)
        clock = clock.addingTimeInterval(1)
        reveal.tick()
        XCTAssertFalse(reveal.isUnlocked)
    }

    func testScreenLockedLocks() {
        let (reveal, auth) = make()
        reveal.requestUnlock { _ in }
        auth.answer(true)
        reveal.screenLockedOrSlept()
        XCTAssertFalse(reveal.isUnlocked)
    }

    func testLockAfterUnlockLocksAndAsksAgainNextTime() {
        let (reveal, auth) = make()
        reveal.requestUnlock { _ in }
        auth.answer(true)
        reveal.lock()
        XCTAssertFalse(reveal.isUnlocked)
        reveal.requestUnlock { _ in }
        XCTAssertEqual(auth.asked, 2)
    }
}
