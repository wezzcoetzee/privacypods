import AppKit
import SwiftUI

struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey

    @State private var isRecording = false

    var body: some View {
        // The rule is in the row's caption (`Hotkey.rule`), so a rejected key's beep is never the only cue.
        Button(isRecording ? "Press the new shortcut, or Esc" : hotkey.label) { isRecording = true }
            .background(KeyCapture(isRecording: $isRecording) { hotkey = $0 })
            .help("Click, then press \(Hotkey.rule). Esc cancels.")
            .accessibilityLabel("Anchor shortcut")
            .accessibilityValue(isRecording ? "Recording" : hotkey.label)
            .accessibilityHint(isRecording ? "Press \(Hotkey.spokenRule), or Escape to cancel" : "Records a new shortcut")
            // Focus moves to the capture view, which VoiceOver cannot read, so the rule is spoken.
            .onChange(of: isRecording) { _, recording in
                if recording { announce("Recording. Press \(Hotkey.spokenRule), or Escape to cancel.") }
            }
    }
}

extension Hotkey {
    static let rule = "a key with ⌃ or ⌥ and one more modifier"
    static let spokenRule = "a key with Control or Option and one more modifier"

    /// Held globally, a shortcut with less steals plain typing, accented letters (⌥) or text
    /// editing (⌃) from every app. A key without a label could not be shown.
    var isAllowed: Bool {
        !modifiers.isDisjoint(with: [.control, .option]) && modifiers.rawValue.nonzeroBitCount >= 2
            && Self.keyLabels[keyCode] != nil
    }

    var label: String { modifiers.symbols + Self.keyLabels[keyCode, default: "Key \(keyCode)"] }

    var keyEquivalent: String? {
        guard let key = Self.keyLabels[keyCode] else { return nil }
        if key == "Space" { return " " }
        return key.count == 1 && !"←→↓↑".contains(key) ? key.lowercased() : nil
    }

    /// Virtual key codes are a hardware map: labels name the key, not what it types on the current layout.
    private static let keyLabels: [UInt32: String] = [
        0x00: "A", 0x0B: "B", 0x08: "C", 0x02: "D", 0x0E: "E", 0x03: "F", 0x05: "G", 0x04: "H",
        0x22: "I", 0x26: "J", 0x28: "K", 0x25: "L", 0x2E: "M", 0x2D: "N", 0x1F: "O", 0x23: "P",
        0x0C: "Q", 0x0F: "R", 0x01: "S", 0x11: "T", 0x20: "U", 0x09: "V", 0x0D: "W", 0x07: "X",
        0x10: "Y", 0x06: "Z",
        0x1D: "0", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5", 0x16: "6", 0x1A: "7",
        0x1C: "8", 0x19: "9",
        0x31: "Space", 0x24: "Return", 0x30: "Tab", 0x35: "Escape", 0x27: "'", 0x29: ";",
        0x2B: ",", 0x2C: "/", 0x2F: ".", 0x32: "`", 0x21: "[", 0x1E: "]", 0x2A: "\\",
        0x18: "=", 0x1B: "-",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6",
        0x62: "F7", 0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
    ]
}

extension Hotkey.Modifiers {
    private static let eventFlagPairs: [(Hotkey.Modifiers, NSEvent.ModifierFlags)] = [
        (.command, .command), (.option, .option), (.control, .control), (.shift, .shift),
    ]

    var eventFlags: NSEvent.ModifierFlags {
        Self.eventFlagPairs.reduce(into: []) { flags, pair in
            if contains(pair.0) { flags.insert(pair.1) }
        }
    }

    init(_ flags: NSEvent.ModifierFlags) {
        self = Self.eventFlagPairs.reduce(into: []) { modifiers, pair in
            if flags.contains(pair.1) { modifiers.insert(pair.0) }
        }
    }
}

private struct KeyCapture: NSViewRepresentable {
    @Binding var isRecording: Bool
    let captured: (Hotkey) -> Void

    func makeNSView(context: Context) -> CaptureView { CaptureView() }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.finished = { hotkey in
            if let hotkey {
                captured(hotkey)
                announce("Anchor shortcut set to \(hotkey.label).")
            }
            isRecording = false
        }
        guard let window = view.window else { return }
        if isRecording {
            guard window.firstResponder !== view else { return }
            view.returnFocusTo = window.firstResponder
            window.makeFirstResponder(view)
        } else if window.firstResponder === view {
            // For a keyboard user that is the button, so Tab and VoiceOver carry on from it.
            window.makeFirstResponder(view.returnFocusTo)
        }
    }
}

private final class CaptureView: NSView {
    var finished: ((Hotkey?) -> Void)?
    weak var returnFocusTo: NSResponder?

    /// `kVK_Escape` and `kVK_Tab`, spelled out to avoid importing Carbon for two constants.
    private static let escapeKeyCode: UInt16 = 0x35
    private static let tabKeyCode: UInt16 = 0x30

    override var acceptsFirstResponder: Bool { true }

    /// A ⌘ combination arrives as `performKeyEquivalent` before `keyDown`, so it must be intercepted here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return false }
        // A ⌘ chord without ⌃ or ⌥ can never be the shortcut, so it keeps its meaning (⌘W, ⌘Q).
        guard !Hotkey.Modifiers(event.modifierFlags).isDisjoint(with: [.control, .option]) else { return false }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = Hotkey.Modifiers(event.modifierFlags)
        guard event.keyCode != Self.escapeKeyCode else {
            announce("Recording cancelled.")
            finished?(nil)
            return
        }
        let isPlain = modifiers.isDisjoint(with: [.control, .option])
        // Plain Tab moves focus on, as everywhere else; losing focus cancels the recording.
        if isPlain, event.keyCode == Self.tabKeyCode {
            modifiers.contains(.shift) ? window?.selectPreviousKeyView(self) : window?.selectNextKeyView(self)
            return
        }
        let hotkey = Hotkey(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        // Keep listening instead of cancelling, so the next try needs no click.
        guard hotkey.isAllowed else {
            NSSound.beep()
            return
        }
        finished?(hotkey)
    }

    override func resignFirstResponder() -> Bool {
        let finished = finished
        Task { @MainActor in finished?(nil) }
        return true
    }
}
