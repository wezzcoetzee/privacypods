import Foundation
import Testing

@testable import PrivacyPods

@Suite("Blur gates")
struct BlurGateTests {
    private let left = DisplayID(1)
    private let right = DisplayID(2)
    private var all: Set<DisplayID> { [left, right] }

    @Test("A locked screen and a disabled app are never blurred")
    func gatesBeatEverything() {
        var settings = AppSettings()

        #expect(
            AppCoordinator.blurredDisplays(
                settings: settings, gaze: .away, allDisplays: all, awayResponse: .lock, isLocked: true
            ).isEmpty)

        settings.isEnabled = false
        #expect(
            AppCoordinator.blurredDisplays(
                settings: settings, gaze: .away, allDisplays: all, awayResponse: .blur, isLocked: false
            ).isEmpty)
    }

    @Test("An away escalation covers every display whatever the blur mode says")
    func awayEscalationOverridesTheMode() {
        var settings = AppSettings()
        settings.blurMode = .unfocusedDisplays

        #expect(
            AppCoordinator.blurredDisplays(
                settings: settings, gaze: .looking(left), allDisplays: all, awayResponse: .blur, isLocked: false
            ) == all)

        settings.blurMode = .off
        #expect(
            AppCoordinator.blurredDisplays(
                settings: settings, gaze: .looking(left), allDisplays: all, awayResponse: .lock, isLocked: false
            ) == all)
    }

    @Test("The status reports the gates before the sensors")
    func statusPrefersTheCoarsestTruth() {
        let away = Date(timeIntervalSince1970: 1_000_000)

        #expect(status(isEnabled: false, presence: .present) == .paused(until: nil))
        #expect(status(presence: .away(since: away)) == .away)
        #expect(
            status(wear: .unknown(.sampleGap), gaze: .unknown, presence: .unknown)
                == .headTracking(.sampleGap, coversScreens: false))
        #expect(status(gaze: .unknown, presence: .present) == .notAnchored(coversScreens: false))
        #expect(status(presence: .present) == .looking(display: "Built-in Display"))
    }

    @Test("Being away is only the headline when something happens about it")
    func awayNeedsAResponse() {
        var settings = AppSettings()
        settings.awayPolicy = .doNothing
        #expect(status(presence: .away(since: Date()), settings: settings) == .looking(display: "Built-in Display"))
    }

    @Test("Turning off both blur and lock is reported as protection off, whatever the sensors say")
    func bothOffIsNotProtecting() {
        var settings = AppSettings()
        settings.blurMode = .off
        settings.awayPolicy = .doNothing
        let off = status(presence: .present, settings: settings)
        #expect(off == .protectionOff)
        #expect(StatusIcon(status: off, issues: [], coversView: false).isDimmed)
    }

    @Test("A lock that did not take effect outranks the away line that asked for it")
    func aFailedLockIsTheHeadline() {
        let away = Date(timeIntervalSince1970: 1_000_000)

        #expect(status(presence: .away(since: away), didFailToLock: true) == .lockFailed)
        // Paused still wins: the escalation that failed belongs to a session that is over.
        #expect(status(isEnabled: false, presence: .away(since: away), didFailToLock: true) == .paused(until: nil))
    }

    @Test("A sensor gap says whether anything is still being protected")
    func sensorGapsSayWhatTheyCost() {
        var closed = AppSettings()
        closed.failMode = .closed
        let open = status(wear: .unknown(.noHeadphonesConnected), gaze: .unknown, presence: .unknown)
        let covered = status(wear: .unknown(.noHeadphonesConnected), gaze: .unknown, presence: .unknown, settings: closed)

        #expect(open.effect == "Screens readable.")
        #expect(open.health == .inactive)
        #expect(covered.effect == "Screens blurred.")
        #expect(covered.health == .protecting)
        // The title says what is wrong; what it costs the screens is its own line.
        #expect(open.title == covered.title)
    }

    @Test("Looking away says it blurs only when Blur is on")
    func lookingAwaySaysWhatItCosts() {
        var blurOff = AppSettings()
        blurOff.blurMode = .off
        #expect(status(gaze: .away, presence: .present).effect == "Screens blurred.")
        // Blur off with a walk-away response still running: looking away changes nothing.
        #expect(status(gaze: .away, presence: .present, settings: blurOff).effect == nil)

        var focused = AppSettings()
        focused.blurMode = .unfocusedDisplays
        #expect(status(presence: .present, settings: focused).effect == nil)
        #expect(status(presence: .present, settings: focused, hasOtherDisplays: true).effect == "Other displays blurred.")
    }

    @Test("The icon tells chosen-off, can't-see, covering and broken apart")
    func iconTellsTheTruth() {
        let looking = AppStatus.looking(display: "DELL")
        let noAirPods = AppStatus.headTracking(.noHeadphonesConnected, coversScreens: false)
        func icon(_ status: AppStatus, _ issues: [PrivacyPods.Issue] = [], covers: Bool = false) -> StatusIcon {
            StatusIcon(status: status, issues: issues, coversView: covers)
        }

        #expect(icon(.lockFailed, covers: true).symbolName == "eye.trianglebadge.exclamationmark")
        #expect(icon(looking, [.hotkeyTaken("⌃⌥⌘R")]).symbolName == "eye.trianglebadge.exclamationmark")
        // Degrading permissions and setup steps are listed but do not badge.
        #expect(icon(looking, [.permission(.inputMonitoring), .permission(.screenRecording), .lockUntested]).symbolName == "eye")
        #expect(icon(.lookingAway(unanchored: [], coversScreens: true), covers: true).symbolName == "eye.slash")
        #expect(icon(noAirPods).symbolName == "eye.half.closed")
        // Dimming is kept for what the user switched off, so a dim icon always means "you chose this".
        #expect(icon(.paused(until: nil)).isDimmed)
        #expect(icon(.paused(until: nil)).symbolName != icon(noAirPods).symbolName)
        #expect(!icon(noAirPods).isDimmed)
    }

    @Test("Issues list what the user can fix, and leave an unasked Motion to the tracker")
    func issuesNameWhatToFix() {
        let statuses: [Permission: PermissionStatus] = [
            .motion: .notDetermined, .screenRecording: .notDetermined, .inputMonitoring: .denied, .bluetooth: .notDetermined,
        ]
        let failedAt = Date(timeIntervalSince1970: 1_000_000)
        let issues = Issue.current(
            lockFailedAt: failedAt,
            lockUntested: true,
            failModeUnchosen: false,
            permissions: { statuses[$0]! },
            capture: .unavailable(.captureFailed),
            blindCoverShown: false,
            isHotkeyAvailable: false,
            hotkey: .reanchorDefault
        )
        // While Motion is unasked, first run asks for nothing optional. A declined Input Monitoring
        // is the user's answer, and an unasked Bluetooth is asked by macOS itself. A failed lock
        // replaces the "untested" step.
        #expect(issues == [.lockFailed(at: failedAt), .captureFailed, .hotkeyTaken("⌃⌥⌘R")])

        // Once head tracking can work, the optional permission is offered after the setup steps, in
        // the order the Status window takes them: they are steps, not faults.
        var ready = statuses
        ready[.motion] = .granted
        let untested = Issue.current(
            lockFailedAt: nil, lockUntested: true, failModeUnchosen: true, permissions: { ready[$0]! },
            capture: .available, blindCoverShown: false, isHotkeyAvailable: true, hotkey: .reanchorDefault
        )
        #expect(untested == [.failModeUnchosen, .lockUntested, .permission(.screenRecording)])
        #expect(untested.allSatisfy { $0.isSetupStep })
    }

    @Test("A declined Screen Recording is listed again while it is why a covered display is blind")
    func blindSheetHasAMenuLineToPointAt() {
        func issues(covering: Bool) -> [PrivacyPods.Issue] {
            Issue.current(
                lockFailedAt: nil,
                lockUntested: false,
                failModeUnchosen: false,
                permissions: { $0 == .screenRecording ? .denied : .granted },
                capture: .unavailable(.screenRecordingDenied),
                blindCoverShown: covering,
                isHotkeyAvailable: true,
                hotkey: .reanchorDefault
            )
        }
        #expect(issues(covering: false).isEmpty)
        #expect(issues(covering: true) == [.permission(.screenRecording)])
    }

    @Test("Instructions only name inputs that work")
    func adviceNamesWorkingInputs() {
        #expect(!Issue.awayRule(canType: false).contains("typing or"))
        #expect(Issue.awayRule(canType: true).contains("typing or pointer"))
        #expect(AppStatus.anchoringAdvice(hotkey: "⌃⌥⌘R", canType: true).contains("type"))
        #expect(!AppStatus.anchoringAdvice(hotkey: nil, canType: false).contains("type"))
        #expect(!AppStatus.anchoringAdvice(hotkey: nil, canType: false).contains("press"))
    }

    @Test("A blurred display explains itself only when looking at it would not clear it")
    func overlayNoticeExplainsStuckBlurs() {
        func notice(_ gaze: GazeState, _ wear: WearState, _ away: AwayResponse = .idle) -> String? {
            AppCoordinator.overlayNotice(gaze: gaze, wearState: wear, awayResponse: away, hotkey: "⌃⌥⌘R", canType: true)
        }
        #expect(notice(.unknown, .unknown(.sampleGap))?.contains("Put them back in") == true)
        #expect(notice(.unknown, .unknown(.noHeadphonesConnected))?.contains("Connect your AirPods") == true)
        #expect(notice(.unknown, .worn)?.contains("⌃⌥⌘R") == true)
        // Looking back clears a normal look-away blur; it needs no words.
        #expect(notice(.away, .worn) == nil)
        // Unless a display has no anchor: then "away" may be the user looking at it.
        let unanchored = AppCoordinator.overlayNotice(
            gaze: .away, wearState: .worn, awayResponse: .idle, hotkey: "⌃⌥⌘R", canType: true, displayIsAnchored: false
        )
        #expect(unanchored?.contains("not anchored") == true)
        // An away blur is read by whoever walked up, not by the owner.
        #expect(notice(.unknown, .unknown(.sampleGap), .blur) == nil)
    }

    @Test("Head data stopping is news once a launch, and only while the screens are left readable")
    func headDataNoticeIsRare() {
        func reason(
            from old: WearState = .worn, to new: WearState = .unknown(.sampleGap),
            posted: Bool = false, _ change: (inout AppSettings) -> Void = { _ in }
        ) -> WearState.Reason? {
            var settings = AppSettings()
            settings.choose(failMode: .open)
            change(&settings)
            return HeadDataNotice.reasonToPost(from: old, to: new, settings: settings, alreadyPosted: posted)
        }

        #expect(reason() == .sampleGap)
        #expect(reason(to: .unknown(.noHeadphonesConnected)) == .noHeadphonesConnected)
        #expect(reason(posted: true) == nil)
        // Launching without AirPods, or a refused Motion, is the Status window's to explain.
        #expect(reason(from: .unknown(.noHeadphonesConnected)) == nil)
        #expect(reason(to: .unknown(.permissionDenied)) == nil)
        // Nothing to warn about when the gap covers the screens, or nothing would blur anyway.
        #expect(reason { $0.failMode = .closed } == nil)
        #expect(reason { $0.blurMode = .off } == nil)
        #expect(reason { $0.isEnabled = false } == nil)
        // Before the owner has answered, setup is the one asking.
        #expect(reason { $0.failModeChosen = false } == nil)
    }

    private func status(
        isEnabled: Bool = true,
        wear: WearState = .worn,
        gaze: GazeState = .looking(DisplayID(1)),
        presence: PresenceState,
        didFailToLock: Bool = false,
        settings: AppSettings = AppSettings(),
        hasOtherDisplays: Bool = false
    ) -> AppStatus {
        var settings = settings
        settings.isEnabled = isEnabled
        return AppStatus.current(
            settings: settings,
            wearState: wear,
            gazeState: gaze,
            presenceState: presence,
            didFailToLock: didFailToLock,
            hasOtherDisplays: hasOtherDisplays,
            displayName: { _ in "Built-in Display" }
        )
    }
}
