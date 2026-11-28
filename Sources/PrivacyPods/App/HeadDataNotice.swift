import UserNotifications

enum HeadDataNotice {
    static func reasonToPost(
        from old: WearState, to new: WearState, settings: AppSettings, alreadyPosted: Bool
    ) -> WearState.Reason? {
        guard !alreadyPosted, old.isWorn, case .unknown(let reason) = new, reason != .permissionDenied,
            settings.isEnabled, settings.blurMode != .off, settings.failModeChosen, settings.failMode == .open
        else { return nil }
        return reason
    }

    /// Denied only: an undecided permission is asked before the first post.
    static func areNotificationsOff() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    static func requestAuthorization() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
    }

    /// False when it never reached Notification Center (notifications not allowed).
    static func post(_ reason: WearState.Reason) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = reason.title
        content.body = body(for: reason)
        return (try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))) != nil
    }

    /// Once head data is back the notice is old news, so it leaves Notification Center too.
    static func withdraw() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    private static let identifier = "head-data-stopped"

    private static func body(for reason: WearState.Reason) -> String {
        let fix =
            switch reason {
            case .motionUnavailable: "Choose Restart Head Tracking in the PrivacyPods menu"
            case .noHeadphonesConnected: "Connect your AirPods to this Mac and put them in"
            default: "Put your AirPods back in or take them from your iPhone"
            }
        return "Your screens are readable. \(fix), or set If head data stops to Blur in Settings."
    }
}
