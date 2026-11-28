import Foundation

/// The menu bar line, icon, VoiceOver label and Status headline all come from here, so they
/// cannot disagree. Cases are listed in the order they win.
enum AppStatus: Hashable, Sendable {
    case paused(until: Date?)
    /// Blur is off and walking away does nothing.
    case protectionOff
    case lockFailed
    case away
    /// `coversScreens` is fail-closed at work.
    case headTracking(WearState.Reason, coversScreens: Bool)
    case notAnchored(coversScreens: Bool)
    /// `blursOthers`: only the looked-at display stays readable, and there are others.
    case looking(display: String, blursOthers: Bool = false)
    /// `unanchored` names the displays with no anchor yet: "away" may really be the user looking at
    /// one. `coversScreens` is whether looking away blurs anything (Blur is not off).
    case lookingAway(unanchored: [String], coversScreens: Bool)

    enum Health: Hashable, Sendable {
        case protecting
        case inactive
        case needsAction
    }

    static func current(
        settings: AppSettings,
        wearState: WearState,
        gazeState: GazeState,
        presenceState: PresenceState,
        didFailToLock: Bool,
        unanchoredDisplays: [String] = [],
        hasOtherDisplays: Bool = false,
        displayName: (DisplayID) -> String
    ) -> AppStatus {
        guard settings.isEnabled else { return .paused(until: settings.resumeAt) }
        if settings.blurMode == .off, settings.awayPolicy == .doNothing { return .protectionOff }
        if didFailToLock { return .lockFailed }
        if presenceState.isAway, settings.awayPolicy != .doNothing { return .away }
        let coversScreens = settings.failMode == .closed && settings.blurMode != .off
        if case .unknown(let reason) = wearState { return .headTracking(reason, coversScreens: coversScreens) }
        return switch gazeState {
        case .looking(let id):
            .looking(display: displayName(id), blursOthers: settings.blurMode == .unfocusedDisplays && hasOtherDisplays)
        case .away: .lookingAway(unanchored: unanchoredDisplays, coversScreens: settings.blurMode != .off)
        case .unknown: .notAnchored(coversScreens: coversScreens)
        }
    }

    var title: String {
        switch self {
        case .paused(let until):
            until.map { "Paused until \(Self.time($0))" } ?? "Paused"
        case .protectionOff: "Blur and lock are both off"
        case .lockFailed: "Could not lock the screen"
        case .away: "Away"
        case .headTracking(let reason, _): reason.title
        case .notAnchored: "Not anchored"
        case .looking(let display, _): "Looking at \(display)"
        // One unanchored display is named in the next step; the title only hedges for several.
        case .lookingAway(let unanchored, _): unanchored.count > 1 ? "Looking away, or at a display not yet anchored" : "Looking away"
        }
    }

    /// `nil` for statuses where it is not the open question.
    var coversScreensMeanwhile: Bool? {
        switch self {
        case .headTracking(_, let covers), .notAnchored(let covers): covers
        default: nil
        }
    }

    /// What the status costs the screens. "Readable" rather than "not protecting": walking away
    /// can still blur and lock.
    var effect: String? {
        switch self {
        case .headTracking(_, let covers), .notAnchored(let covers): covers ? "Screens blurred." : "Screens readable."
        case .lookingAway(_, coversScreens: true): "Screens blurred."
        case .lockFailed: "Screens stay blurred."
        case .paused: "Screens readable. Nothing locks."
        case .looking(_, blursOthers: true): "Other displays blurred."
        case .protectionOff, .away, .looking, .lookingAway: nil
        }
    }

    /// A time alone is ambiguous across midnight, so other days get their date.
    static func time(_ date: Date) -> String {
        let day = Calendar.current.isDateInToday(date) ? Date.FormatStyle.DateStyle.omitted : .abbreviated
        return date.formatted(date: day, time: .shortened)
    }

    var summary: String {
        effect.map { "\(title). \($0)" } ?? title
    }

    var isAboutAnchoring: Bool {
        switch self {
        case .notAnchored: true
        case .lookingAway(let unanchored, _): !unanchored.isEmpty
        default: false
        }
    }

    var health: Health {
        switch self {
        case .lockFailed, .headTracking(.permissionDenied, _): .needsAction
        case .headTracking(_, coversScreens: true), .notAnchored(coversScreens: true): .protecting
        case .paused, .protectionOff, .headTracking, .notAnchored: .inactive
        case .away, .looking, .lookingAway: .protecting
        }
    }

    /// `canType` is whether typing reaches the app, so no instruction names a dead input.
    /// `inStatusWindow` names the window's own controls instead of the menu's.
    func nextStep(hotkey: String?, canType: Bool, inStatusWindow: Bool = false) -> String? {
        switch self {
        case .paused(let until):
            // The window has its own Resume button, which says it better.
            until == nil && !inStatusWindow ? "Choose Resume to protect your screens." : nil
        case .protectionOff:
            "Choose a Blur mode, or a walk-away response in Settings."
        case .lockFailed:
            "Look at a display to unblur, or choose \(inStatusWindow ? "Unblur Screens below" : "Review Failed Lock")."
        case .headTracking(.noHeadphonesConnected, _):
            // The supported models are listed in setup step 1 and the README; this line stays short.
            "Connect your AirPods to this Mac and put them in."
        case .headTracking(.motionUnavailable, _):
            "Choose Restart Head Tracking. If it keeps stopping, these AirPods may not support head tracking."
        case .headTracking(.sampleGap, _):
            "Put your AirPods back in or take them from your iPhone."
                + (inStatusWindow
                    ? " If your iPhone keeps taking them, set Connect to This iPhone to When Last Connected in its AirPods settings."
                    : "")
        case .headTracking(.permissionDenied, _):
            "Allow Motion in System Settings."
        case .lookingAway(let unanchored, _) where unanchored.count == 1:
            "If you are looking at \(unanchored[0]), it is not anchored yet. "
                + Self.anchoringAdvice(pointerOn: "on it", isLookingThere: true, hotkey: hotkey, canType: canType, inMenu: !inStatusWindow)
        case .notAnchored,
            .lookingAway(unanchored: _, _) where isAboutAnchoring:
            Self.anchoringAdvice(hotkey: hotkey, canType: canType, inMenu: !inStatusWindow)
        case .away, .looking, .lookingAway:
            nil
        }
    }

    /// `pointerOn` is where the pointer goes ("on a display", "on it" or "here"). Someone asked about
    /// the display they are looking at (`isLookingThere`) is not told to look at it. `inMenu` says
    /// "below" for the menu's own item.
    static func anchoringAdvice(
        for display: String? = nil, pointerOn place: String = "on a display", isLookingThere: Bool = false,
        hotkey: String?, canType: Bool, inMenu: Bool = false
    ) -> String {
        let on = display == nil ? place : "on it"
        let steps =
            switch (canType, isLookingThere) {
            case (true, true): "put the pointer \(on) and type"
            case (true, false): "put the pointer \(on), look at it, and type"
            case (false, true): "move the pointer around \(on)"
            // Without typing, moving the pointer on the display is the whole gesture.
            case (false, false): "look at \(display == nil ? "a display" : "it") and move the pointer around on it"
            }
        let sentence = display.map { "To anchor \($0), \(steps)" } ?? steps.prefix(1).uppercased() + steps.dropFirst()
        // A no-break space keeps "press" and the shortcut on one line.
        return sentence
            + (hotkey.map { ", or press\u{00A0}\($0)." }
                ?? ", or choose Anchor This Display \(inMenu ? "below" : "in the PrivacyPods menu").")
    }
}

/// Dimming is reserved for what the user switched off, so a dim icon always means "you chose this".
struct StatusIcon: Hashable, Sendable {
    let symbolName: String
    let isDimmed: Bool

    init(status: AppStatus, issues: [Issue], coversView: Bool) {
        if case .paused = status {
            // Wins over the badge: while paused, the menu still lists what needs fixing.
            (symbolName, isDimmed) = ("pause.circle", true)
        } else if status.health == .needsAction || issues.contains(where: \.badgesIcon) {
            (symbolName, isDimmed) = ("eye.trianglebadge.exclamationmark", false)
        } else if status == .protectionOff {
            (symbolName, isDimmed) = ("eye.slash.circle", true)
        } else if coversView {
            (symbolName, isDimmed) = ("eye.slash", false)
        } else {
            (symbolName, isDimmed) = (status.health == .protecting ? "eye" : "eye.half.closed", false)
        }
    }
}

extension WearState.Reason {
    var title: String {
        switch self {
        case .noHeadphonesConnected: "No head-tracking AirPods connected"
        case .sampleGap: "No head data from AirPods"
        case .motionUnavailable: "Head tracking stopped"
        case .permissionDenied: "Motion not allowed"
        }
    }
}

/// Something the user can fix, shown in the menu and the Status window until resolved.
enum Issue: Hashable, Sendable {
    case lockFailed(at: Date)
    case lockUntested
    case failModeUnchosen
    case permission(Permission)
    case captureFailed
    case hotkeyTaken(String)

    /// `withDelays` leads with the walk-away delays counting from that moment.
    static func awayRule(canType: Bool, withDelays: Bool = false) -> String {
        let rule =
            "once the AirPods show you walking off, or 30 seconds after they disconnect with no \(canType ? "typing or pointer movement" : "pointer movement")."
        return withDelays ? "Delays count from when you are away: \(rule)" : "You are away \(rule)"
    }

    static let retryCaptureTitle = "Retry Display Capture"

    static let lockTestExplanation =
        "PrivacyPods locks the screen when you walk away. Test it once now, not the first time you leave."

    /// No-break spaces keep the button's name on one line.
    static let lockAdvice = "In Lock Screen settings, set Require password to Immediately, then choose Lock\u{00A0}Now\u{00A0}to\u{00A0}Test."

    /// Worst first. A declined Screen Recording or Input Monitoring is the user's answer, so the
    /// menu stops asking for it.
    static func current(
        lockFailedAt: Date?,
        lockUntested: Bool,
        failModeUnchosen: Bool,
        permissions: (Permission) -> PermissionStatus,
        capture: CaptureAvailability,
        blindCoverShown: Bool,
        isHotkeyAvailable: Bool,
        hotkey: Hotkey
    ) -> [Issue] {
        var issues: [Issue] = lockFailedAt.map { [.lockFailed(at: $0)] } ?? []
        // The blind sheet points the user at this menu line, so it must exist, and keep existing
        // after looking back to reach the menu has cleared the cover.
        let blindNow = blindCoverShown && capture == .unavailable(.screenRecordingDenied)
        let headTrackingReady = permissions(.motion) == .granted
        let permissionIssues: [Issue] = Permission.allCases.compactMap { permission in
            switch permissions(permission) {
            case .granted: nil
            case _ where permission == .screenRecording && blindNow: .permission(permission)
            // Motion and Bluetooth are asked by macOS itself the first time their sensor starts.
            case .notDetermined where permission == .motion || permission == .bluetooth: nil
            case .notDetermined where !headTrackingReady: nil
            case .denied where permission != .motion: nil
            case .denied, .notDetermined, .unavailable: .permission(permission)
            }
        }
        issues += permissionIssues.filter(\.badgesIcon)
        if capture == .unavailable(.captureFailed) { issues.append(.captureFailed) }
        if !isHotkeyAvailable { issues.append(.hotkeyTaken(hotkey.label)) }
        // Then the Status window's order: its numbered steps, then the Permissions section.
        if failModeUnchosen { issues.append(.failModeUnchosen) }
        if lockFailedAt == nil, lockUntested { issues.append(.lockUntested) }
        return issues + permissionIssues.filter { !$0.badgesIcon }
    }

    var title: String {
        switch self {
        case .lockFailed: "Review Failed Lock…"
        case .permission(let permission): "Allow \(permission.title)…"
        case .lockUntested: "Test the Lock…"
        case .failModeUnchosen: "If Head Data Stops…"
        case .captureFailed: Self.retryCaptureTitle
        case .hotkeyTaken: "Change Anchor Shortcut…"
        }
    }

    /// The menu's detail line for a fault the status line itself does not mention.
    var menuDetail: String? {
        switch self {
        case .lockFailed: "The last lock did not take."
        case .captureFailed: "Display capture failed, so covered displays are dark."
        case .hotkeyTaken(let hotkey): Self.hotkeyTakenText(hotkey)
        case .lockUntested: "The lock has not been tested yet."
        case .failModeUnchosen: "Choose what happens if head data stops."
        case .permission: nil
        }
    }

    static func hotkeyTakenText(_ hotkey: String) -> String {
        "\(hotkey) is taken by another app."
    }

    var isSetupStep: Bool {
        !badgesIcon
    }

    /// Screen Recording, Input Monitoring and Bluetooth only degrade the app, so they do not badge.
    var badgesIcon: Bool {
        switch self {
        case .permission(let permission): permission == .motion
        case .lockFailed, .captureFailed, .hotkeyTaken: true
        case .lockUntested, .failModeUnchosen: false
        }
    }
}

extension PermissionStatus {
    var title: String {
        switch self {
        case .granted: "Allowed"
        case .denied: "Not allowed"
        case .notDetermined: "Not asked yet"
        case .unavailable: "Unavailable"
        }
    }
}

extension PresenceState {
    var title: String {
        switch self {
        case .present: "At the Mac"
        case .unknown: "Unknown"
        case .away(let since): "Away since \(AppStatus.time(since))"
        }
    }
}
