import AppKit
import Carbon.HIToolbox

/// The keys that open the grid from anywhere.
struct Shortcut: Equatable {
    let code: UInt32
    /// Carbon's modifier bits, which is what registering takes.
    let modifiers: UInt32
    /// The key's name as typed when it was recorded, as codes do not name keys on every layout.
    let key: String

    static let standard = Shortcut(code: UInt32(kVK_ANSI_G), modifiers: UInt32(controlKey | optionKey), key: "G")

    var title: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    /// A global shortcut takes its keys from every app, so it must not be one that is typed or used for copy,
    /// save and the like: it needs ⌃, or ⌘ with ⌥ or ⇧.
    var isSafe: Bool {
        func has(_ bit: Int) -> Bool { modifiers & UInt32(bit) != 0 }
        return has(controlKey) || (has(cmdKey) && (has(optionKey) || has(shiftKey)))
    }

    /// nil for a key that has no name to show.
    init?(code: UInt16, flags: NSEvent.ModifierFlags, characters: String) {
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let typed = characters.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) }
        guard let key = named[Int(code)] ?? (typed && !characters.isEmpty ? characters.uppercased() : nil) else { return nil }
        let bits: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        self.init(code: UInt32(code), modifiers: bits.reduce(0) { flags.contains($1.0) ? $0 | UInt32($1.1) : $0 }, key: key)
    }

    init(code: UInt32, modifiers: UInt32, key: String) {
        self.code = code
        self.modifiers = modifiers
        self.key = key
    }

    /// The saved one, or the standard one when nothing usable is saved.
    static func saved(in defaults: UserDefaults = .standard) -> Shortcut {
        guard let code = defaults.object(forKey: "shortcutCode") as? Int, let code = UInt32(exactly: code),
              let modifiers = defaults.object(forKey: "shortcutModifiers") as? Int, let modifiers = UInt32(exactly: modifiers),
              let key = defaults.string(forKey: "shortcutKey"), !key.isEmpty else { return standard }
        let shortcut = Shortcut(code: code, modifiers: modifiers, key: key)
        return shortcut.isSafe ? shortcut : standard
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(Int(code), forKey: "shortcutCode")
        defaults.set(Int(modifiers), forKey: "shortcutModifiers")
        defaults.set(key, forKey: "shortcutKey")
    }
}

/// The one system-wide shortcut. `pressed` runs on the main thread.
@MainActor final class HotKey {
    private var registered: EventHotKeyRef?
    private static var pressed: (@MainActor () -> Void)?

    init(pressed: @escaping @MainActor () -> Void) {
        Self.pressed = pressed
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.pressed?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// False when the system refuses, usually because the keys are taken.
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        let id = EventHotKeyID(signature: 0x5747_5244, id: 1)
        return RegisterEventHotKey(shortcut.code, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &registered) == noErr
    }

    func unregister() {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
    }
}
