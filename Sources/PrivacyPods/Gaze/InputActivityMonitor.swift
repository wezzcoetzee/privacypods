import AppKit
import CoreGraphics

@MainActor
final class InputActivityMonitor: InputActivityProviding {
    let events: AsyncStream<InputActivity>

    private let continuation: AsyncStream<InputActivity>.Continuation
    private var monitors: [Any] = []
    private var detector = SustainedInputDetector()
    private var lastActivity: Date?
    private var lastPointerSample: Date?

    /// Throttle: mouse-moved events alone arrive 60–120 times a second.
    private let activityInterval: TimeInterval = 0.5
    /// Well below `SustainedInputDetector`'s 100 ms continuity gap, so continuous motion still registers.
    private let pointerSampleInterval: TimeInterval = 0.025

    private static let mask: NSEvent.EventTypeMask = [
        .keyDown, .flagsChanged,
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        .leftMouseDown, .rightMouseDown, .otherMouseDown,
    ]

    init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    deinit {
        continuation.finish()
    }

    func start() {
        guard monitors.isEmpty else { return }
        install()
    }

    func stop() {
        removeMonitors()
        detector.reset()
        lastActivity = nil
        lastPointerSample = nil
    }

    /// Global sees other apps, local sees our own windows; never the same event. Pointer events
    /// need no Input Monitoring, so install regardless.
    private func install() {
        removeMonitors()
        let global = NSEvent.addGlobalMonitorForEvents(matching: Self.mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: Self.mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handle(_ event: NSEvent) {
        let now = Date()
        if let kind = Self.kind(of: event) {
            let shouldRecord: Bool
            if kind == .pointer {
                if let last = lastPointerSample, now.timeIntervalSince(last) < pointerSampleInterval {
                    shouldRecord = false
                } else {
                    lastPointerSample = now
                    shouldRecord = true
                }
            } else {
                shouldRecord = true
            }
            if shouldRecord, detector.record(kind, at: now) {
                lastActivity = now
                continuation.yield(.sustained(at: now, cursor: NSEvent.mouseLocation))
                return
            }
        }
        guard lastActivity.map({ now.timeIntervalSince($0) >= activityInterval }) ?? true else { return }
        lastActivity = now
        continuation.yield(.activity(at: now))
    }

    /// Key repeats and momentum scroll are excluded: neither shows anyone is still at the desk.
    private static func kind(of event: NSEvent) -> SustainedInputDetector.Kind? {
        switch event.type {
        case .keyDown: event.isARepeat ? nil : .key
        case .scrollWheel: event.momentumPhase.isEmpty ? .pointer : nil
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: .pointer
        default: nil
        }
    }
}
