import Foundation

/// Listed in the Status window in declaration order.
enum Permission: String, Hashable, Sendable, CaseIterable, Identifiable {
    case motion
    case screenRecording
    case inputMonitoring
    case bluetooth

    var id: Self { self }

    var title: String {
        switch self {
        case .motion: "Motion"
        case .screenRecording: "Screen Recording"
        case .inputMonitoring: "Input Monitoring"
        case .bluetooth: "Bluetooth"
        }
    }

    var rationale: String { "\(purpose) \(cost)" }

    /// PrivacyPods works without these, only less well, so they never hold setup open.
    var isOptional: Bool { self == .screenRecording || self == .inputMonitoring }

    var purpose: String {
        switch self {
        case .motion: "Reads AirPods head orientation."
        case .screenRecording: "Captures each display so the overlay can blur what is actually on screen."
        case .inputMonitoring: "Notices typing, to set anchors and tell that you are here."
        case .bluetooth: "Checks how far away the AirPods are, to back up walk-away detection."
        }
    }

    /// What going without it costs: all a declined permission's row needs to say.
    var cost: String {
        switch self {
        case .motion: "Without it there is no head tracking at all."
        case .screenRecording: "Without it, covered displays go dark."
        case .inputMonitoring: "Without it, typing is ignored."
        case .bluetooth: "Without it, distance is not checked."
        }
    }

    var settingsURL: URL {
        let anchor =
            switch self {
            case .motion: "Privacy_Motion"
            case .screenRecording: "Privacy_ScreenCapture"
            case .inputMonitoring: "Privacy_ListenEvent"
            case .bluetooth: "Privacy_Bluetooth"
            }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

enum PermissionStatus: Hashable, Sendable {
    case granted
    case denied
    case notDetermined
    case unavailable
}
