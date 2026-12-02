import AppKit
import Carbon.HIToolbox
import Testing
@testable import Dockmission

private func scratch() -> UserDefaults {
    let name = "DockmissionTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Test func aShortcutIsNamedAndMustNotStealOrdinaryKeys() {
    func shortcut(_ flags: NSEvent.ModifierFlags, _ characters: String = "g", code: Int = kVK_ANSI_G) -> Shortcut? {
        Shortcut(code: UInt16(code), flags: flags, characters: characters)
    }
    #expect(shortcut([.control, .option]) == .standard && Shortcut.standard.title == "⌃⌥G")
    #expect(shortcut([.command, .shift], " ", code: kVK_Space)?.title == "⇧⌘Space")
    for safe: NSEvent.ModifierFlags in [.control, [.command, .option], [.command, .shift]] {
        #expect(shortcut(safe)?.isSafe == true)
    }
    for unsafe: NSEvent.ModifierFlags in [[], .shift, .command, .option, [.option, .shift]] {
        #expect(shortcut(unsafe)?.isSafe == false)
    }
    // a key with nothing to show
    #expect(shortcut(.control, "\u{F746}", code: kVK_Help) == nil)
}

@Test func onlyAUsableSavedShortcutIsUsed() {
    let defaults = scratch()
    #expect(Shortcut.saved(in: defaults) == .standard && Prefs.isOn(Prefs.swipeKey, in: defaults))
    let other = Shortcut(code: 49, modifiers: UInt32(controlKey), key: "Space")
    other.save(in: defaults)
    #expect(Shortcut.saved(in: defaults) == other)
    // ⌘C, written by hand, would break copying everywhere
    Shortcut(code: 8, modifiers: UInt32(cmdKey), key: "C").save(in: defaults)
    #expect(Shortcut.saved(in: defaults) == .standard)
    defaults.set(-1, forKey: "shortcutCode")
    #expect(Shortcut.saved(in: defaults) == .standard)
    defaults.set(false, forKey: Prefs.swipeKey)
    #expect(!Prefs.isOn(Prefs.swipeKey, in: defaults))
}

@MainActor @Test func aRefusedShortcutLeavesTheOldOneWorking() {
    let defaults = scratch()
    let taken = Shortcut(code: 49, modifiers: UInt32(controlKey), key: "Space")
    let free = Shortcut(code: 11, modifiers: UInt32(controlKey), key: "B")
    var live: Shortcut?
    let model = SettingsModel(swipeAvailable: true, defaults: defaults,
                              register: { if $0 == taken { live = nil; return false }; live = $0; return true },
                              unregister: { live = nil })
    #expect(live == .standard)
    model.startRecording()
    #expect(live == nil)
    // unsafe keys keep it waiting
    model.record(Shortcut(code: 8, modifiers: UInt32(cmdKey), key: "C"))
    #expect(model.recording && model.shortcut == .standard)
    model.record(taken)
    #expect(!model.recording && live == .standard && model.shortcutWorks && Shortcut.saved(in: defaults) == .standard)
    model.startRecording()
    model.stopRecording()
    #expect(live == .standard)
    model.startRecording()
    model.record(free)
    #expect(!model.recording && live == free && model.shortcut == free && Shortcut.saved(in: defaults) == free)
}
