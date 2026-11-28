import Foundation
import Testing

@testable import PrivacyPods

@Suite("Anchor shortcut rule")
struct HotkeyTests {
    private let r: UInt32 = 0x0F

    @Test("Needs ⌃ or ⌥ and one more modifier, on a named key")
    func rule() {
        #expect(Hotkey.reanchorDefault.isAllowed)
        #expect(Hotkey(keyCode: r, modifiers: [.control, .option]).isAllowed)
        #expect(Hotkey(keyCode: r, modifiers: [.option, .shift]).isAllowed)
        // ⌥R types ®, ⌃A moves the cursor: one modifier would steal them from every app.
        #expect(!Hotkey(keyCode: r, modifiers: [.option]).isAllowed)
        #expect(!Hotkey(keyCode: r, modifiers: [.control]).isAllowed)
        #expect(!Hotkey(keyCode: r, modifiers: [.command, .shift]).isAllowed)
        // Delete has no label, so the shortcut could not be shown.
        #expect(!Hotkey(keyCode: 0x33, modifiers: [.control, .option]).isAllowed)
    }

    @Test("A saved shortcut that breaks the rule loads as the default")
    @MainActor
    func savedShortcutFallsBack() throws {
        let suite = "HotkeyTests.savedShortcutFallsBack"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var saved = AppSettings()
        saved.reanchorHotkey = Hotkey(keyCode: r, modifiers: [.command, .shift])
        defaults.set(try JSONEncoder().encode(saved), forKey: AppSettings.defaultsKey)

        #expect(SettingsStore(defaults: defaults).settings.reanchorHotkey == .reanchorDefault)
    }
}
