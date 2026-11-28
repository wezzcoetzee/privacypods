import Foundation

enum AwayAction: Hashable, Sendable {
    case blur
    case lock
    /// Undo whatever the policy did.
    case clear
}

/// Turns presence into actions, returning one only when the level changes. `.unknown` clears a
/// blur rather than escalating, because a sensor gap is not an absence.
///
/// `.lock` never steps down on presence alone. A lock that takes closes the run gate, which
/// replaces the runner, so a `.lock` still held here is one that is pending or failed, and the
/// input that would otherwise read as "back" cannot tell the owner from a passer-by. Only
/// `releaseLock()` stands it down.
struct AwayPolicyRunner: Hashable, Sendable {
    var policy: AwayPolicy
    private(set) var response: AwayResponse = .idle
    /// When the held `.lock` was asked for. An anchor recorded after it proves nothing: input
    /// sets anchors, and input may be a passer-by's.
    private(set) var lockedAt: Date?

    init(policy: AwayPolicy) {
        self.policy = policy
    }

    mutating func update(presence: PresenceState, at now: Date) -> AwayAction? {
        guard response != .lock else { return nil }
        let wanted = wantedResponse(for: presence, at: now)

        guard wanted > response else {
            guard wanted == .idle, response != .idle else { return nil }
            response = .idle
            return .clear
        }

        response = wanted
        guard wanted == .lock else { return .blur }
        lockedAt = now
        return .lock
    }

    /// For when the owner is provably back. Returns whether a held lock stood down.
    mutating func releaseLock() -> Bool {
        guard response == .lock else { return false }
        response = .idle
        lockedAt = nil
        return true
    }

    private func wantedResponse(for presence: PresenceState, at now: Date) -> AwayResponse {
        guard case .away(let since) = presence else { return .idle }
        return policy.response(awayFor: now.timeIntervalSince(since))
    }
}
