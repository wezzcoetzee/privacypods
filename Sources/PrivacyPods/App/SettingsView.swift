import SwiftUI

struct SettingsView: View {
    let coordinator: AppCoordinator
    @Bindable var settings: SettingsStore

    /// Kept while another response is selected so switching back preserves them.
    @State private var timings = AwayTimings()
    /// Re-read while open: Stay readable promises a notification, so say when it cannot come.
    @State private var notificationsOff = false

    var body: some View {
        Pane(width: 480) {
            PaneSection(title: "Blur") {
                LabeledContent {
                    Picker("Mode", selection: $settings.settings.blurMode) {
                        ForEach(BlurMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } label: {
                    PaneRowLabel(title: "Mode", detail: modeExplanation)
                }
                LabeledContent {
                    presetPicker("Blur after looking away", $settings.settings.awayGrace, presets: Self.gracePresets) {
                        $0 == 1 ? "1 second" : String(format: "%g seconds", $0)
                    }
                    .disabled(settings.settings.blurMode == .off)
                } label: {
                    PaneRowLabel(title: "Blur after looking away", detail: settings.settings.blurMode == .off ? "Blur is off." : nil)
                }
                .help("How long a glance away lasts before it counts. Looking back is immediate.")
                LabeledContent("Strength") {
                    let canBlur = !(settings.settings.blurMode == .off && settings.settings.awayPolicy == .doNothing)
                    Text("Light").accessibilityHidden(true).foregroundStyle(canBlur ? .white : .secondary)
                    Slider(value: $settings.settings.blurRadius, in: Self.strengthRange) { Text("Strength") }
                        .labelsHidden()
                        .frame(width: 140)
                        .disabled(!canBlur)
                        .accessibilityValue("\(strengthPercent) percent")
                    Text("Heavy").accessibilityHidden(true).foregroundStyle(canBlur ? .white : .secondary)
                }
                LabeledContent {
                    Picker("If head data stops", selection: $settings.settings.chosenFailMode) {
                        if !settings.settings.failModeChosen { Text("Not chosen yet").tag(FailMode?.none) }
                        ForEach(FailMode.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!settings.settings.asksFailMode)
                } label: {
                    PaneRowLabel(title: "If head data stops", detail: failModeExplanation)
                }
                if settings.settings.blurMode != .off, settings.settings.chosenFailMode == .open, notificationsOff {
                    PaneNoticeRow(text: "Notifications are off, so head data stopping goes unannounced.", tone: .info) {
                        Button("Open Notifications…") { NSWorkspace.shared.open(Self.notificationSettings) }.fixedSize()
                    }
                }
            }

            PaneSection(title: "When you walk away") {
                if settings.settings.awayPolicy != .doNothing {
                    PaneLead(
                        text: Issue.awayRule(canType: coordinator.canType, withDelays: settings.settings.awayPolicy != .lockImmediately))
                    if !coordinator.canType {
                        PaneNoticeRow(text: "Typing needs Input Monitoring.", tone: .info) {
                            let denied = coordinator.permissions.status(of: .inputMonitoring) == .denied
                            Button(denied ? "Open System Settings…" : "Allow…") { coordinator.request(.inputMonitoring) }
                                .fixedSize()
                                .accessibilityLabel(denied ? "Open System Settings for Input Monitoring" : "Allow Input Monitoring")
                        }
                    }
                }
                LabeledContent("Response") {
                    Picker("Response", selection: awayPolicyKind) {
                        Text("Do nothing").tag(AwayPolicyKind.doNothing)
                        Text("Blur, then lock").tag(AwayPolicyKind.blurThenLock)
                        Text("Lock immediately").tag(AwayPolicyKind.lockImmediately)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if case .blurThenLock(let blurAfter, let lockAfter) = settings.settings.awayPolicy {
                    LabeledContent {
                        delayPicker("Blur after leaving", \.blurAfter, choices: AwayTimings.presets(below: lockAfter, keeping: blurAfter))
                    } label: {
                        PaneRowLabel(title: "Blur after leaving", detail: "Always before the lock.")
                    }
                    LabeledContent {
                        delayPicker("Lock after leaving", \.lockAfter, choices: AwayTimings.presets(above: blurAfter, keeping: lockAfter))
                    } label: {
                        PaneRowLabel(title: "Lock after leaving", detail: "Always after the blur.")
                    }
                }
            }

            PaneSection(title: "Tracking") {
                PaneLead(
                    text:
                        "Each display is anchored where your head points as you work on it or press the shortcut; the ranges set how far you can turn or tilt from there."
                )
                LabeledContent("Horizontal range") {
                    presetPicker("Horizontal range", degrees(\.yawHalfAngle), presets: Self.rangePresets) { "±\(Int($0))°" }
                }
                .help("How far you can turn your head from a display and still count as looking at it.")
                LabeledContent("Vertical range") {
                    presetPicker("Vertical range", degrees(\.pitchHalfAngle), presets: Self.rangePresets) { "±\(Int($0))°" }
                }
                .help("How far you can tilt your head from a display and still count as looking at it.")
                LabeledContent {
                    if settings.settings.reanchorHotkey != .reanchorDefault {
                        Button("Reset") {
                            settings.settings.reanchorHotkey = .reanchorDefault
                            // The button goes away with the click, so the result is spoken.
                            announce("Anchor shortcut reset to \(Hotkey.reanchorDefault.label).")
                        }
                        .accessibilityLabel("Reset anchor shortcut")
                    }
                    HotkeyRecorder(hotkey: $settings.settings.reanchorHotkey)
                } label: {
                    PaneRowLabel(title: "Anchor shortcut", detail: "Click it, then press \(Hotkey.rule).")
                }
                .help("Anchors the display under the pointer to where your head is now.")
                if !coordinator.isReanchorHotkeyAvailable {
                    PaneNoticeRow(text: Issue.hotkeyTakenText(settings.settings.reanchorHotkey.label))
                }
            }

            PaneSection(title: "Startup") {
                LabeledContent("Launch at login") {
                    Toggle("Launch at login", isOn: $settings.settings.launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                LoginItemApprovalNotice(isOn: settings.settings.launchAtLogin)
            }
        }
        .task(id: settings.settings.blurMode != .off && settings.settings.chosenFailMode == .open) {
            guard settings.settings.blurMode != .off, settings.settings.chosenFailMode == .open else {
                notificationsOff = false
                return
            }
            while !Task.isCancelled {
                notificationsOff = await HeadDataNotice.areNotificationsOff()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onAppear {
            if case .blurThenLock(let blurAfter, let lockAfter) = settings.settings.awayPolicy {
                timings = AwayTimings(blurAfter: blurAfter, lockAfter: lockAfter)
            }
        }
    }

    private var modeExplanation: String {
        switch settings.settings.blurMode {
        case .whenLookingAway: "Every display blurs when you look away."
        case .unfocusedDisplays: "Only the display you are looking at stays readable."
        case .off:
            settings.settings.awayPolicy == .doNothing
                ? "Nothing blurs when you look away."
                : "Nothing blurs when you look away. Walking away still blurs every display."
        }
    }

    private var failModeExplanation: String {
        guard settings.settings.asksFailMode else { return "Blur is off, so there is nothing to cover." }
        return switch settings.settings.chosenFailMode {
        case nil: "Until you choose, screens stay readable. Neither choice locks the Mac."
        case .open: "Screens stay readable, with a notification once per launch. Never locks the Mac."
        case .closed: "Every display blurs until head data is back. Never locks the Mac."
        }
    }

    private static let notificationSettings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!

    private static let strengthRange: ClosedRange<Double> = 20...120
    private static let rangePresets: [Double] = [10, 15, 20, 25, 30, 35, 40, 45]
    private static let gracePresets: [Double] = [0.3, 0.5, 0.7, 1, 1.5, 2, 3]

    private var strengthPercent: Int {
        Int(
            ((settings.settings.blurRadius - Self.strengthRange.lowerBound)
                / (Self.strengthRange.upperBound - Self.strengthRange.lowerBound) * 100).rounded())
    }

    private func presetPicker(
        _ label: String, _ binding: Binding<Double>, presets: [Double], format: @escaping (Double) -> String
    ) -> some View {
        Picker(label, selection: binding) {
            ForEach(Set(presets + [binding.wrappedValue]).sorted(), id: \.self) { Text(format($0)).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func delayPicker(
        _ label: String, _ field: WritableKeyPath<AwayTimings, TimeInterval>, choices: [TimeInterval]
    ) -> some View {
        Picker(
            label,
            selection: Binding(
                get: { timings[keyPath: field] },
                set: {
                    timings[keyPath: field] = $0
                    settings.settings.awayPolicy = .blurThenLock(blurAfter: timings.blurAfter, lockAfter: timings.lockAfter)
                }
            )
        ) {
            ForEach(choices, id: \.self) { Text(AwayTimings.label($0)).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private enum AwayPolicyKind: Hashable {
        case doNothing, blurThenLock, lockImmediately
    }

    private var awayPolicyKind: Binding<AwayPolicyKind> {
        Binding(
            get: {
                switch settings.settings.awayPolicy {
                case .doNothing: .doNothing
                case .blurThenLock: .blurThenLock
                case .lockImmediately: .lockImmediately
                }
            },
            set: { kind in
                settings.settings.awayPolicy =
                    switch kind {
                    case .doNothing: .doNothing
                    case .blurThenLock: .blurThenLock(blurAfter: timings.blurAfter, lockAfter: timings.lockAfter)
                    case .lockImmediately: .lockImmediately
                    }
            }
        )
    }

    private func degrees(_ field: WritableKeyPath<AcceptanceCone, Degrees>) -> Binding<Double> {
        Binding(
            get: { settings.settings.acceptanceCone[keyPath: field].value },
            set: { settings.settings.acceptanceCone[keyPath: field] = Degrees($0) }
        )
    }
}

struct AwayTimings: Hashable {
    var blurAfter: TimeInterval = 5
    var lockAfter: TimeInterval = 30

    private static let presets: [TimeInterval] = [5, 10, 15, 30, 60, 120, 300, 600]

    /// Presets strictly below `limit`, plus `current` if it is a custom value from an older build.
    static func presets(below limit: TimeInterval, keeping current: TimeInterval) -> [TimeInterval] {
        Set(presets.filter { $0 < limit } + [current]).sorted()
    }

    static func presets(above limit: TimeInterval, keeping current: TimeInterval) -> [TimeInterval] {
        Set(presets.filter { $0 > limit } + [current]).sorted()
    }

    static func label(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if seconds.truncatingRemainder(dividingBy: 60) == 0 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
        return "\(Int(seconds)) seconds"
    }
}
