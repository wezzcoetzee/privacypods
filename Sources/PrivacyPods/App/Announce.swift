import AppKit

/// Spoken by VoiceOver when it is running; does nothing otherwise.
@MainActor
func announce(_ text: String) {
    NSAccessibility.post(
        element: NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
    )
}
