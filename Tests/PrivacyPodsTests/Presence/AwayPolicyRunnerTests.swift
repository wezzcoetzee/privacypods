import Foundation
import Testing

@testable import PrivacyPods

@Suite("Away policy runner")
struct AwayPolicyRunnerTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test("Blur then lock escalates once each")
    func escalation() {
        var runner = AwayPolicyRunner(policy: .blurThenLock(blurAfter: 5, lockAfter: 30))
        let away = PresenceState.away(since: start)

        #expect(runner.update(presence: away, at: start) == nil)
        #expect(runner.update(presence: away, at: start + 5) == .blur)
        #expect(runner.update(presence: away, at: start + 10) == nil)
        #expect(runner.update(presence: away, at: start + 30) == .lock)
        #expect(runner.update(presence: away, at: start + 60) == nil)
    }

    @Test("Coming back clears a blur, once")
    func returningClears() {
        var runner = AwayPolicyRunner(policy: .blurThenLock(blurAfter: 5, lockAfter: 30))
        _ = runner.update(presence: .away(since: start), at: start + 5)

        #expect(runner.update(presence: .present, at: start + 6) == .clear)
        #expect(runner.update(presence: .present, at: start + 7) == nil)
        #expect(runner.response == .idle)
    }

    @Test("A sensor gap clears a blur rather than escalating")
    func unknownNeverEscalates() {
        var runner = AwayPolicyRunner(policy: .blurThenLock(blurAfter: 5, lockAfter: 30))

        #expect(runner.update(presence: .unknown, at: start) == nil)
        #expect(runner.update(presence: .away(since: start), at: start + 5) == .blur)
        #expect(runner.update(presence: .unknown, at: start + 6) == .clear)
    }

    /// A passer-by's mouse is input too, so it must not undo a lock that never took.
    @Test("A held lock survives input and stands down only when released")
    func heldLockNeedsRelease() {
        var runner = AwayPolicyRunner(policy: .lockImmediately)
        #expect(runner.update(presence: .away(since: start), at: start) == .lock)
        #expect(runner.lockedAt == start)

        #expect(runner.update(presence: .present, at: start + 1) == nil)
        #expect(runner.update(presence: .unknown, at: start + 2) == nil)
        #expect(runner.response == .lock)

        let released = runner.releaseLock()
        #expect(released)
        #expect(runner.response == .idle)
        #expect(runner.lockedAt == nil)
        let releasedAgain = runner.releaseLock()
        #expect(!releasedAgain)
    }
}
