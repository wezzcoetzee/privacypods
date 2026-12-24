import ServiceManagement
import SwiftUI

struct StatusView: View {
    let coordinator: AppCoordinator
    let openSettings: () -> Void

    @State private var statuses: [Permission: PermissionStatus]
    /// Captured once so the row does not vanish under the pointer when switched on.
    @State private var offersLaunchAtLogin: Bool
    @State private var openedDuringSetup: Bool

    init(coordinator: AppCoordinator, openSettings: @escaping () -> Void) {
        self.coordinator = coordinator
        self.openSettings = openSettings
        _statuses = State(initialValue: Self.read(coordinator.permissions))
        let settings = coordinator.settings.settings
        _offersLaunchAtLogin = State(initialValue: !settings.launchAtLogin && !settings.launchAtLoginOffered)
        _openedDuringSetup = State(initialValue: !settings.setupFinished)
    }

    private var settings: AppSettings { coordinator.settings.settings }
    private var isSettingUp: Bool { !settings.setupFinished }
    private var locks: Bool { settings.awayPolicy != .doNothing }
    /// Live rows only while something acts on them (not paused, not with blur and lock both off),
    /// and during setup only once anchoring can work.
    private var showsDisplays: Bool {
        coordinator.isHeadTrackingReady && settings.isEnabled && coordinator.status != .protectionOff
            && (!isSettingUp || coordinator.wearState.isWorn)
    }

    var body: some View {
        let issues = coordinator.issues
        let shownPermissions: [Permission] =
            statuses[.motion] == .granted
            ? Permission.allCases
            : isSettingUp ? [] : [.motion]
        let needsPermissions = shownPermissions.contains { permission in
            let status = statuses[permission] ?? .notDetermined
            // After setup an unasked optional permission waits in its usual place.
            return permission == .motion ? status != .granted : isSettingUp && status == .notDetermined
        }
        let showsLock =
            !isSettingUp
            && (coordinator.lockFailedAt != nil || issues.contains(.lockUntested) || (coordinator.isLockTested && locks))
        // A failed lock is the one fault worth leading with: it sits right under the headline that counts it.
        let lockLeads = showsLock && coordinator.lockFailedAt != nil
        Pane(width: 520) {
            headline(issues: issues)
            if lockLeads { lock }
            if isSettingUp {
                setupSteps
            } else if issues.contains(.failModeUnchosen) {
                // Blur turned on after setup: the step the headline counts needs a place.
                PaneSection(title: "Head data") {
                    LabeledContent {
                        failModePicker
                    } label: {
                        PaneRowLabel(title: "If head data stops", detail: Self.failModeCaption)
                    }
                }
            }
            // During setup, anchoring is what comes after the steps.
            if isSettingUp, showsDisplays { displays }
            if needsPermissions { permissions(shownPermissions) }
            if showsDisplays, !isSettingUp {
                displays
                detection
            }
            if !showsDisplays, !coordinator.isReanchorHotkeyAvailable {
                // Counted in the headline, so it needs a place even while Displays is hidden.
                PaneSection(title: "Anchor shortcut") { hotkeyNotice }
            }
            if showsLock, !lockLeads { lock }
            if !needsPermissions, !shownPermissions.isEmpty { permissions(shownPermissions) }
            if offersLaunchAtLogin { startup }
        }
        .task { await pollPermissions() }
        .onDisappear {
            if offersLaunchAtLogin { coordinator.settings.settings.launchAtLoginOffered = true }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func headline(issues: [Issue]) -> some View {
        let status = coordinator.status
        let toFix = issues.filter { !$0.isSetupStep }.count
        // Optional permissions are offered, not owed: they do not keep setup open.
        let optional = issues.filter { if case .permission = $0 { $0.isSetupStep } else { false } }.count
        VStack(alignment: .leading, spacing: 6) {
            // Setup keeps its own headline until it is finished, so the steps stay the one thing to do.
            if isSettingUp {
                headlineTitle("Set up PrivacyPods")
                Text(setupSummary(status: status)).fixedSize(horizontal: false, vertical: true)
                if toFix > 0 {
                    fixCount(toFix)
                } else if optional > 0 {
                    optionalCount(optional)
                }
            } else {
                headlineTitle(status.title)
                if let effect = status.effect { Text(effect) }
                let toSetUp = issues.filter(\.isSetupStep).count - optional
                if openedDuringSetup, toSetUp == 0 { Text("Setup is done.") }
                if let step = status.nextStep(hotkey: hotkey, canType: coordinator.canType, inStatusWindow: true) {
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
                if toFix > 0 {
                    fixCount(toFix)
                } else if toSetUp > 0 {
                    Text(toSetUp == 1 ? "1 more step below." : "\(toSetUp) more steps below.")
                } else if optional > 0 {
                    optionalCount(optional)
                }
            }
            // Where the next step is a switch the window can flip, it gets a button here.
            switch status {
            case .paused: Button("Resume", action: coordinator.resume).fixedSize().padding(.top, 2)
            case .protectionOff: Button("Open Settings…", action: openSettings).fixedSize().padding(.top, 2)
            default: EmptyView()
            }
        }
    }

    private func headlineTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func optionalCount(_ count: Int) -> some View {
        Text(count == 1 ? "1 optional permission below." : "\(count) optional permissions below.")
    }

    private func fixCount(_ count: Int) -> some View {
        Text(count == 1 ? "1 thing to fix below." : "\(count) things to fix below.")
            .foregroundStyle(.orange)
    }

    private func setupSummary(status: AppStatus) -> String {
        let steps =
            [coordinator.isHeadTrackingReady] + (settings.asksFailMode ? [settings.failModeChosen] : [])
            + (locks ? [coordinator.isLockTested] : [])
        let left = steps.filter { !$0 }.count
        // A pause, or connected AirPods that send nothing, would otherwise go unnamed up here.
        let named: String? =
            switch status {
            case .paused, .headTracking(.sampleGap, _), .headTracking(.motionUnavailable, _): "\(status.title)."
            default: nil
            }
        return [left == 1 ? "1 step left." : "\(left) steps left.", named, status.effect].compactMap(\.self).joined(separator: " ")
    }

    private var setupSteps: some View {
        let ready = coordinator.isHeadTrackingReady
        let waiting = "Available once your AirPods are connected."
        return PaneSection(title: "Steps") {
            LabeledContent {
                Text(connectionStep).foregroundStyle(statuses[.motion] == .denied ? .orange : .white)
                if statuses[.motion] == .denied {
                    Button("Open System Settings…") { coordinator.request(.motion) }.fixedSize()
                        .accessibilityLabel("Open System Settings for Motion")
                } else if coordinator.wearState == .unknown(.noHeadphonesConnected) {
                    Button("Open Bluetooth Settings…") { NSWorkspace.shared.open(Self.bluetoothSettings) }.fixedSize()
                } else if coordinator.canRestartHeadTracking {
                    Button("Restart Head Tracking", action: coordinator.restartHeadTracking).fixedSize()
                }
            } label: {
                StepLabel(
                    number: 1, title: "Connect your AirPods",
                    detail: statuses[.motion] == .denied
                        ? Permission.motion.cost
                        : ready
                            ? trackerFault
                            : "AirPods Pro, AirPods (3rd generation or later), AirPods Max or Beats Fit Pro.")
            }
            if settings.asksFailMode {
                LabeledContent {
                    failModePicker.disabled(!ready)
                } label: {
                    StepLabel(number: 2, title: "If head data stops", detail: ready ? Self.failModeCaption : waiting)
                }
            }
            if locks {
                LabeledContent {
                    if ready { lockState }
                    if coordinator.lockFailedAt == nil {
                        Button("Lock Now to Test", action: coordinator.lockNow).fixedSize().disabled(!ready)
                            .accessibilityValue(coordinator.isLockTested ? "Works" : "Not tested yet")
                    }
                } label: {
                    StepLabel(
                        number: settings.asksFailMode ? 3 : 2, title: "Test the lock",
                        detail: !ready || coordinator.isLockTested || coordinator.lockFailedAt != nil
                            ? (ready ? nil : waiting)
                            : Issue.lockTestExplanation)
                }
                if coordinator.lockFailedAt != nil { lockFailure }
            }
        }
    }

    private static let failModeCaption = "Keep screens readable, or blur them until head data is back. Neither locks the Mac."

    private var failModePicker: some View {
        Picker("If head data stops", selection: Bindable(coordinator.settings).settings.chosenFailMode) {
            ForEach(FailMode.allCases) { Text($0.title).tag(Optional($0)) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityValue(settings.failModeChosen ? settings.failMode.title : "Not chosen yet")
    }

    private var connectionStep: String {
        if statuses[.motion] == .denied { return "Motion not allowed" }
        // Open Bluetooth Settings… stands in for "Waiting" while nothing is connected.
        if coordinator.wearState == .unknown(.noHeadphonesConnected) { return "" }
        guard statuses[.motion] == .granted else { return "Answer the Motion prompt" }
        return coordinator.wearState.isWorn ? "Connected" : trackerLabel
    }

    /// Detection is hidden during setup, so step 1 says why connected AirPods are silent.
    private var trackerFault: String? {
        switch coordinator.wearState {
        case .unknown(.sampleGap): "Put your AirPods back in or take them from your iPhone."
        case .unknown(.motionUnavailable): "If it keeps stopping, these AirPods may not support head tracking."
        default: nil
        }
    }

    private func permissions(_ shown: [Permission]) -> some View {
        PaneSection(title: "Permissions") {
            if statuses.values.allSatisfy({ $0 == .granted }) && statuses.count == Permission.allCases.count {
                LabeledContent("All permissions", value: "Allowed")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Permission.allCases.map(\.title).formatted(.list(type: .and))): all allowed")
            } else {
                ForEach(shown) { permission in
                    PermissionRow(
                        permission: permission,
                        status: statuses[permission] ?? .notDetermined,
                        isCounted: coordinator.issues.contains { $0 == .permission(permission) && !$0.isSetupStep },
                        isWorn: coordinator.wearState.isWorn,
                        request: coordinator.canRequest(permission) ? { coordinator.request(permission) } : nil
                    )
                }
            }
            if coordinator.captureAvailability == .unavailable(.captureFailed),
                let notice = Issue.captureFailed.menuDetail
            {
                PaneNoticeRow(text: notice) {
                    Button(Issue.retryCaptureTitle, action: coordinator.retryCapture).fixedSize()
                }
            }
        }
    }

    private var lock: some View {
        let failedAt = coordinator.lockFailedAt
        return PaneSection(title: "Lock") {
            LabeledContent {
                lockState
                if failedAt == nil {
                    Button("Lock Now to Test", action: coordinator.lockNow).fixedSize()
                        .accessibilityValue(coordinator.isLockTested ? "Works" : "Not tested yet")
                }
            } label: {
                PaneRowLabel(
                    title: "Screen lock",
                    detail: failedAt == nil && !coordinator.isLockTested ? Issue.lockTestExplanation : nil)
            }
            if failedAt != nil { lockFailure }
        }
    }

    @ViewBuilder
    private var lockState: some View {
        if let failedAt = coordinator.lockFailedAt {
            Text("Failed at \(AppStatus.time(failedAt))").foregroundStyle(.orange)
        } else if coordinator.isLockTested {
            // Untested needs no label: the test button beside it says so.
            Text("Works")
        }
    }

    /// The same block in setup step 3 and the Lock section. While the failure still covers the
    /// screens, the way out says so. The buttons follow the advice in its order: the settings,
    /// then the test; the way out stands apart on the leading side.
    private var lockFailure: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneNotice(text: Issue.lockAdvice)
            HStack {
                Button(coordinator.didFailToLock ? "Unblur Screens" : "Dismiss", action: coordinator.dismissLockFailure)
                    .fixedSize()
                    .accessibilityHint(coordinator.didFailToLock ? "Clears the blur and this notice" : "Clears this notice")
                Spacer()
                Button("Open Lock Screen Settings…", action: openLockScreenSettings).fixedSize()
                Button("Lock Now to Test", action: coordinator.lockNow).fixedSize()
                    .accessibilityValue("Failed")
            }
            .padding(.vertical, 7)
            Hairline()
        }
    }

    private var startup: some View {
        PaneSection(title: "Startup") {
            LabeledContent("Launch at login") {
                Toggle("Launch at login", isOn: Bindable(coordinator.settings).settings.launchAtLogin)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            LoginItemApprovalNotice(isOn: coordinator.settings.settings.launchAtLogin)
        }
    }

    private var displays: some View {
        // During setup the headline belongs to the steps, so the advice lives here instead.
        let explainsAnchoring = coordinator.canReanchor && (isSettingUp || !coordinator.status.isAboutAnchoring)
        let unanchored = coordinator.displays.filter { coordinator.gaze.anchors[$0.id] == nil }
        return PaneSection(title: "Displays") {
            // A counted fault leads the section rather than trailing the last display's row.
            if !coordinator.isReanchorHotkeyAvailable { hotkeyNotice }
            ForEach(coordinator.displays) { display in
                let state = anchorState(for: display.id)
                LabeledContent(display.name, value: state.title)
                    .accessibilityElement(children: .combine)
                    .help(anchorSource(for: display.id))
                switch state {
                case .overlapping:
                    PaneNoticeRow(
                        text:
                            "\(display.name) overlaps the display you are looking at, so PrivacyPods can mix them up. Narrow Horizontal or Vertical range to fix it.",
                        tone: .info
                    ) {
                        Button("Open Settings…", action: openSettings).fixedSize()
                    }
                case .notAnchored where explainsAnchoring && unanchored.count == 1:
                    PaneNoticeRow(text: AppStatus.anchoringAdvice(for: display.name, hotkey: hotkey, canType: coordinator.canType), tone: .info)
                default:
                    EmptyView()
                }
            }
            // Several unanchored displays share one line rather than repeating it under each.
            if explainsAnchoring, unanchored.count > 1 {
                PaneNoticeRow(text: AppStatus.anchoringAdvice(hotkey: hotkey, canType: coordinator.canType), tone: .info)
            }
        }
    }

    private var hotkeyNotice: some View {
        PaneNoticeRow(text: Issue.hotkeyTakenText(coordinator.settings.settings.reanchorHotkey.label)) {
            Button("Change Anchor Shortcut…", action: openSettings).fixedSize()
        }
    }

    private var detection: some View {
        PaneSection(title: "Detection") {
            LabeledContent("AirPods") {
                Text(trackerLabel)
                if coordinator.canRestartHeadTracking {
                    Button("Restart Head Tracking", action: coordinator.restartHeadTracking).fixedSize()
                }
            }
            LabeledContent {
                Text(coordinator.presenceState.title)
            } label: {
                // Unknown is the state that needs the rule spelled out; otherwise it stays a tooltip.
                PaneRowLabel(
                    title: "Presence",
                    detail: coordinator.presenceState == .unknown ? Issue.awayRule(canType: coordinator.canType) : nil)
            }
            .accessibilityElement(children: .combine)
            .help(Issue.awayRule(canType: coordinator.canType))
        }
    }

    // MARK: - Helpers

    private static let lockScreenSettings = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")!
    private static let bluetoothSettings = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!

    private func openLockScreenSettings() {
        NSWorkspace.shared.open(Self.lockScreenSettings)
    }

    private var hotkey: String? {
        coordinator.isReanchorHotkeyAvailable ? coordinator.settings.settings.reanchorHotkey.label : nil
    }

    /// TCC sends no change notifications, so poll; `WindowController` drops a closed window, which cancels this task.
    private func pollPermissions() async {
        while !Task.isCancelled {
            coordinator.refreshPermissions()
            let fresh = Self.read(coordinator.permissions)
            for permission in Permission.allCases where fresh[permission] == .granted && statuses[permission] != .granted {
                announce("\(permission.title) allowed.")
            }
            statuses = fresh
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private static func read(_ permissions: any PermissionAuditing) -> [Permission: PermissionStatus] {
        Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, permissions.status(of: $0)) })
    }

    /// Short enough for a row value; the headline and menu use the full title.
    private var trackerLabel: String {
        switch coordinator.wearState {
        case .worn: "Worn"
        case .unknown(.sampleGap): "No head data"
        case .unknown(.motionUnavailable): "Stopped"
        case .unknown(.noHeadphonesConnected): "Not connected"
        case .unknown(.permissionDenied): "Motion not allowed"
        }
    }

    private enum AnchorState {
        case notAnchored, lookingHere, notLookingHere, anchored
        case overlapping

        var title: String {
            switch self {
            case .notAnchored: "Not anchored yet"
            case .lookingHere: "Looking here"
            case .notLookingHere: "Not looking here"
            case .anchored: "Anchored"
            case .overlapping: "Overlapping"
            }
        }
    }

    private func anchorState(for id: DisplayID) -> AnchorState {
        guard let anchor = coordinator.gaze.anchors[id] else { return .notAnchored }
        if coordinator.gazeState == .looking(id) { return .lookingHere }
        // Without a head pose there is nothing to compare against: the anchor is all there is to say.
        guard let pose = coordinator.displayPose else { return .anchored }
        // In range while looking at another display means the two can be mixed up.
        let inRange = coordinator.settings.settings.acceptanceCone.contains(pose.offset(from: anchor.pose))
        return inRange && coordinator.gazeState.display != nil ? .overlapping : .notLookingHere
    }

    private func anchorSource(for id: DisplayID) -> String {
        switch coordinator.gaze.anchors[id]?.source {
        case .hotkey: "Anchored with the shortcut."
        case .sustainedInput:
            coordinator.canType ? "Anchored automatically, from typing or pointer movement." : "Anchored automatically, from pointer movement."
        case nil: AppStatus.anchoringAdvice(hotkey: hotkey, canType: coordinator.canType)
        }
    }
}

private struct StepLabel: View {
    let number: Int
    let title: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("\(number)").monospacedDigit().frame(width: 18, alignment: .leading)
            PaneRowLabel(title: title, detail: detail)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PermissionRow: View {
    let permission: Permission
    let status: PermissionStatus
    let isCounted: Bool
    let isWorn: Bool
    let request: (() -> Void)?

    var body: some View {
        LabeledContent {
            HStack {
                if showsStatusLabel {
                    Text(statusText)
                        .foregroundStyle(isCounted ? .orange : .white)
                        .fixedSize()
                }
                if let request {
                    let title = status == .denied ? "Open System Settings…" : "Allow…"
                    Button(title, action: request)
                        .fixedSize()
                        .accessibilityLabel(status == .denied ? "Open System Settings for \(permission.title)" : "Allow \(permission.title)")
                        .accessibilityValue(statusText)
                }
            }
        } label: {
            PaneRowLabel(
                title: permission.title,
                // Once declined, the purpose is moot: the row says what going without it costs.
                detail: status == .granted || request == nil
                    ? nil
                    : status == .denied && !showsStatusLabel
                        ? "Not allowed. \(permission.cost)"
                        : permission.isOptional ? "Optional. \(permission.rationale)" : permission.rationale)
        }
    }

    /// Beside a button the label only repeats it ("Allow…" means not asked yet) and squeezes the
    /// caption, so an uncounted denial says "Not allowed." in the caption instead. A counted one
    /// keeps its orange label, because the headline points at it.
    private var showsStatusLabel: Bool {
        request == nil || isCounted
    }

    private var statusText: String {
        // Motion and Bluetooth have no prompt of their own: macOS raises them when their sensor first starts.
        if status == .notDetermined, request == nil {
            switch permission {
            case .motion: return "Asked when head tracking starts"
            case .bluetooth: return isWorn ? "macOS will ask for this" : "Asked when you first wear AirPods"
            default: break
            }
        }
        return status.title
    }
}

struct LoginItemApprovalNotice: View {
    let isOn: Bool

    /// Re-read while shown, so approving in System Settings clears it without reopening the window.
    @State private var needsApproval = false

    var body: some View {
        VStack(spacing: 0) {
            if isOn, needsApproval {
                PaneNoticeRow(text: "Waiting for your approval in Login Items.") {
                    Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }.fixedSize()
                }
            }
        }
        .task(id: isOn) {
            guard isOn else {
                needsApproval = false
                return
            }
            while !Task.isCancelled {
                needsApproval = SMAppService.mainApp.status == .requiresApproval
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
