import Foundation

struct SustainedInputDetector {
    enum Kind: Hashable, Sendable {
        case key
        case pointer
    }

    private let window: TimeInterval = 1
    private let keystrokes = 3
    private let pointerMotion: TimeInterval = 0.3
    /// A gap longer than this is a pause, not motion.
    private let pointerContinuity: TimeInterval = 0.1

    private var recent: [(kind: Kind, at: Date)] = []

    /// Returns true when the window amounts to sustained input, and clears it.
    mutating func record(_ kind: Kind, at instant: Date) -> Bool {
        let cutoff = instant.addingTimeInterval(-window)
        if let firstValid = recent.firstIndex(where: { $0.at >= cutoff }) {
            if firstValid > 0 { recent.removeFirst(firstValid) }
        } else {
            recent.removeAll(keepingCapacity: true)
        }
        recent.append((kind, instant))
        guard hasSustainedInput else { return false }
        recent.removeAll(keepingCapacity: true)
        return true
    }

    mutating func reset() {
        recent.removeAll(keepingCapacity: true)
    }

    private var hasSustainedInput: Bool {
        var keys = 0
        var pointerDuration: TimeInterval = 0
        var lastPointerAt: Date?

        for entry in recent {
            switch entry.kind {
            case .key:
                keys += 1
                if keys >= keystrokes { return true }
            case .pointer:
                if let previous = lastPointerAt {
                    let gap = entry.at.timeIntervalSince(previous)
                    if gap <= pointerContinuity {
                        pointerDuration += gap
                        if pointerDuration >= pointerMotion { return true }
                    }
                }
                lastPointerAt = entry.at
            }
        }
        return false
    }
}
