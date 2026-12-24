import Foundation

/// Detects walking as a 1.5 to 2.5 Hz bounce in head acceleration.
///
/// Analysed per axis rather than on the magnitude: the device frame has no reliably vertical
/// axis, and the magnitude folds the signal about zero, which doubles its apparent frequency.
struct GaitDetector {
    private static let cadence: ClosedRange<Double> = 1.5...2.5
    /// RMS deviation in g. At rest the AirPods sit around ±0.01 g.
    private static let minimumAmplitude: Double = 0.03
    /// Also how long the cadence must hold before it reads as walking.
    private static let window: TimeInterval = 2
    /// Samples further apart than this mean the stream restarted; the window is dropped, not joined.
    private static let maximumSampleGap: TimeInterval = 0.5
    private static let evaluationInterval: TimeInterval = 0.25

    private var window: [(time: Date, acceleration: Vector3)] = []
    private var lastEvaluation: Date?

    private(set) var isWalking = false

    mutating func ingest(_ sample: MotionSample) {
        if let last = window.last, sample.timestamp.timeIntervalSince(last.time) > Self.maximumSampleGap {
            reset()
        }

        window.append((sample.timestamp, sample.userAcceleration))
        let cutoff = sample.timestamp.addingTimeInterval(-Self.window)
        if let firstValid = window.firstIndex(where: { $0.time >= cutoff }) {
            if firstValid > 0 { window.removeFirst(firstValid) }
        } else {
            window.removeAll(keepingCapacity: true)
        }

        guard shouldEvaluate(at: sample.timestamp) else { return }
        isWalking = windowShowsGait()
    }

    mutating func reset() {
        window.removeAll(keepingCapacity: true)
        lastEvaluation = nil
        isWalking = false
    }

    private mutating func shouldEvaluate(at time: Date) -> Bool {
        guard let lastEvaluation else {
            self.lastEvaluation = time
            return true
        }
        guard time.timeIntervalSince(lastEvaluation) >= Self.evaluationInterval else { return false }
        self.lastEvaluation = time
        return true
    }

    private func windowShowsGait() -> Bool {
        guard let first = window.first, let last = window.last,
            last.time.timeIntervalSince(first.time) >= Self.window * 0.9,
            window.count >= 8
        else { return false }

        return hasWalkingCadence(axis: \.x)
            || hasWalkingCadence(axis: \.y)
            || hasWalkingCadence(axis: \.z)
    }

    /// Reads the cadence off upward crossings of the axis's own mean. The hysteresis band scales
    /// with the signal, so a noisy-but-still axis cannot rattle out a plausible step rate.
    private func hasWalkingCadence(axis: KeyPath<Vector3, Double>) -> Bool {
        let count = Double(window.count)
        var sum = 0.0
        for sample in window {
            sum += sample.acceleration[keyPath: axis]
        }
        let mean = sum / count

        var varianceSum = 0.0
        for sample in window {
            let delta = sample.acceleration[keyPath: axis] - mean
            varianceSum += delta * delta
        }
        let rms = (varianceSum / count).squareRoot()
        guard rms >= Self.minimumAmplitude else { return false }

        let hysteresis = rms / 2
        let lower = mean - hysteresis
        let upper = mean + hysteresis
        var firstCrossing: Date?
        var lastCrossing: Date?
        var crossingCount = 0
        var belowBand = false

        for sample in window {
            let value = sample.acceleration[keyPath: axis]
            if value < lower {
                belowBand = true
            } else if belowBand, value > upper {
                if firstCrossing == nil { firstCrossing = sample.time }
                lastCrossing = sample.time
                crossingCount += 1
                belowBand = false
            }
        }

        guard crossingCount >= 3, let first = firstCrossing, let last = lastCrossing else { return false }
        let span = last.timeIntervalSince(first)
        guard span > 0 else { return false }
        return Self.cadence.contains(Double(crossingCount - 1) / span)
    }
}
