import AppKit

@MainActor
final class BlurOverlayController: NSObject, OverlayControlling {
    let captureEvents: AsyncStream<CaptureAvailability>
    private(set) var captureAvailability: CaptureAvailability = .available

    private static let idleReclaimDelay: Duration = .seconds(15)

    private let captureContinuation: AsyncStream<CaptureAvailability>.Continuation
    private var renderer: BlurRenderer?
    private var displays: [DisplayID: DisplayInfo]
    private var surfaces: [DisplayID: DisplaySurface] = [:]
    private var surfaceAvailability: [DisplayID: CaptureAvailability] = [:]
    private var reclaimTasks: [DisplayID: Task<Void, Never>] = [:]
    private var request: (displays: Set<DisplayID>, radius: Double, notices: [DisplayID: String])?

    override init() {
        (captureEvents, captureContinuation) = AsyncStream.makeStream()
        displays = Self.attachedDisplays()
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    deinit {
        captureContinuation.finish()
    }

    func setBlurred(_ displays: Set<DisplayID>, radius: Double, notices: [DisplayID: String]) {
        request = (displays, radius, notices)
        apply()
    }

    /// The windows stay up: tearing them down would show the screen while the new ones fade in.
    func retryCapture() {
        for surface in surfaces.values {
            surface.restartCapture()
        }
    }

    func teardown() {
        request = nil
        reclaimTasks.values.forEach { $0.cancel() }
        reclaimTasks.removeAll()
        for surface in surfaces.values {
            surface.teardown()
        }
        surfaces.removeAll()
        surfaceAvailability.removeAll()
        renderer = nil
        publishAvailability()
    }

    private func apply() {
        let wanted = request.map { $0.displays.intersection(displays.keys) } ?? []
        let radius = request?.radius ?? 0

        for id in wanted {
            reclaimTasks.removeValue(forKey: id)?.cancel()
            surface(for: id)?.show(radius: radius, notice: request?.notices[id])
        }
        for (id, surface) in surfaces where !wanted.contains(id) {
            surface.hide()
            scheduleReclaim(for: id)
        }
    }

    private func surface(for id: DisplayID) -> DisplaySurface? {
        if let existing = surfaces[id] { return existing }
        guard let display = displays[id] else { return nil }
        let activeRenderer = renderer ?? BlurRenderer()
        renderer = activeRenderer
        let surface = DisplaySurface(display: display, renderer: activeRenderer) { [weak self] reporter, availability in
            self?.surfaceAvailability[reporter] = availability
            self?.publishAvailability()
        }
        surfaces[id] = surface
        return surface
    }

    /// Reclaims hidden full-screen overlay windows and the Metal/CoreImage context after a quiet spell.
    private func scheduleReclaim(for id: DisplayID) {
        guard reclaimTasks[id] == nil else { return }
        reclaimTasks[id] = Task { [weak self] in
            do { try await Task.sleep(for: Self.idleReclaimDelay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.reclaimTasks[id] = nil
            guard !(self.request?.displays.contains(id) ?? false) else { return }
            self.surfaces.removeValue(forKey: id)?.teardown()
            self.surfaceAvailability[id] = nil
            if self.surfaces.isEmpty { self.renderer = nil }
            self.publishAvailability()
        }
    }

    private func publishAvailability() {
        let combined = Self.combined(surfaceAvailability.values)
        guard combined != captureAvailability else { return }
        captureAvailability = combined
        captureContinuation.yield(combined)
    }

    nonisolated static func combined(_ availabilities: some Sequence<CaptureAvailability>) -> CaptureAvailability {
        var anyFailed = false
        for availability in availabilities {
            switch availability {
            case .unavailable(.screenRecordingDenied): return .unavailable(.screenRecordingDenied)
            case .unavailable(.captureFailed): anyFailed = true
            case .available: continue
            }
        }
        return anyFailed ? .unavailable(.captureFailed) : .available
    }

    @objc private func screenParametersChanged() {
        displays = Self.attachedDisplays()
        for (id, surface) in surfaces {
            if let display = displays[id] {
                surface.update(with: display)
            } else {
                reclaimTasks.removeValue(forKey: id)?.cancel()
                surface.teardown()
                surfaces[id] = nil
                surfaceAvailability[id] = nil
            }
        }
        if surfaces.isEmpty { renderer = nil }
        publishAvailability()
        apply()
    }

    private static func attachedDisplays() -> [DisplayID: DisplayInfo] {
        Dictionary(DisplayInfo.current().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
