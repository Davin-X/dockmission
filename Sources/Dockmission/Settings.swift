import AppKit
import ServiceManagement
import SwiftUI

/// Choices kept between launches. `CardRest` and `Shortcut` keep their own.
enum Prefs {
    static let swipeKey = "swipe", dockCardsKey = "dockCards", updatesKey = "checkForUpdates"
    static var swipe: Bool { isOn(swipeKey) }
    static var dockCards: Bool { isOn(dockCardsKey) }
    static var updates: Bool { isOn(updatesKey) }
    static let swipeFingersKey = "swipeFingers"
    /// Read on every touch frame, so macOS's own settings are looked at only once.
    private static let suggested = suggestedFingers(taken: swipesTakenByMacOS())
    static var swipeFingers: Int {
        let saved = UserDefaults.standard.integer(forKey: swipeFingersKey)
        return saved == 3 || saved == 4 ? saved : suggested
    }
    static let stageKey = "stageStrip", stripKeptKey = "stripKept", stripWidthKey = "stripWidth"
    static var stripKept: Bool { UserDefaults.standard.bool(forKey: stripKeptKey) }
    /// Off until chosen: it hides other apps on every switch.
    static var stage: Bool { UserDefaults.standard.bool(forKey: stageKey) }
    /// All are on until switched off.
    static func isOn(_ key: String, in defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
}

@MainActor @Observable final class SettingsModel {
    private(set) var shortcut: Shortcut
    /// False when the shortcut could not be registered.
    private(set) var shortcutWorks: Bool
    private(set) var recording = false
    private(set) var shortcutNote: String?
    let swipeAvailable: Bool
    private(set) var accessibility = false
    private(set) var screenRecording = false
    private(set) var hasNotch = false
    private(set) var swipesTaken: Set<Int> = []
    private(set) var loginStatus = SMAppService.Status.notRegistered
    private(set) var loginNote: String?
    @ObservationIgnored private let register: (Shortcut) -> Bool
    @ObservationIgnored private let unregister: () -> Void
    @ObservationIgnored private let changed: () -> Void
    /// Switches the stage strip on or off, as its menu item does.
    @ObservationIgnored let setStrip: (Bool) -> Void
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var monitor: Any?

    init(swipeAvailable: Bool, defaults: UserDefaults = .standard, register: @escaping (Shortcut) -> Bool,
         unregister: @escaping () -> Void, changed: @escaping () -> Void = {},
         setStrip: @escaping (Bool) -> Void = { _ in }) {
        self.swipeAvailable = swipeAvailable
        self.defaults = defaults
        self.register = register
        self.unregister = unregister
        self.changed = changed
        self.setStrip = setStrip
        let saved = Shortcut.saved(in: defaults)
        shortcut = saved
        shortcutWorks = register(saved)
    }

    /// What macOS can change behind our back.
    func refresh() {
        accessibility = AXIsProcessTrusted()
        screenRecording = CGPreflightScreenCaptureAccess()
        hasNotch = NSScreen.screens.contains { $0.auxiliaryTopLeftArea != nil }
        swipesTaken = swipesTakenByMacOS()
        loginStatus = SMAppService.mainApp.status
    }

    func startRecording() {
        guard !recording else { return }
        recording = true
        shortcutNote = nil
        // or pressing the current shortcut would open the grid instead of being recorded
        unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                if event.keyCode == 53 { self?.stopRecording() }
                else {
                    self?.record(Shortcut(code: event.keyCode, flags: event.modifierFlags,
                                          characters: event.charactersIgnoringModifiers ?? ""))
                }
            }
            return nil
        }
    }

    func record(_ candidate: Shortcut?) {
        guard recording else { return }
        guard let candidate, candidate.isSafe else {
            shortcutNote = "Use ⌃, or ⌘ together with ⌥ or ⇧. Esc cancels."
            return
        }
        if register(candidate) {
            shortcut = candidate
            shortcutWorks = true
            candidate.save(in: defaults)
            shortcutNote = nil
            endRecording()
            changed()
        } else {
            shortcutNote = "\(candidate.title) is taken. The shortcut is unchanged."
            stopRecording()
        }
    }

    /// Cancels: the shortcut from before works again.
    func stopRecording() {
        guard recording else { return }
        shortcutWorks = register(shortcut)
        endRecording()
        changed()
    }

    private func endRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginNote = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginNote = "macOS refused: \(error.localizedDescription)"
            log("login item: failed, code \((error as NSError).code)")
        }
        refresh()
    }
}

func openPrivacySettings(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
}

enum Background: String, CaseIterable {
    case wallpaper, blur, solid
    static let key = "background"
}

struct SettingsView: View {
    let model: SettingsModel
    @AppStorage(Prefs.swipeKey) private var swipe = true
    @AppStorage(Prefs.swipeFingersKey) private var swipeFingers = Prefs.swipeFingers
    @AppStorage(Background.key) private var background = Background.wallpaper
    @AppStorage(Prefs.dockCardsKey) private var dockCards = true
    @AppStorage(Prefs.updatesKey) private var updates = true
    /// Read here so the switch follows the menu bar menu; changing it goes through the model, which starts or stops the strip.
    @AppStorage(Prefs.stageKey) private var stage = false
    @AppStorage(CardRest.key) private var cardRest = CardRest.steps.rawValue
    @AppStorage(ExtrasBar.key) private var secondMenuBar = false

    var body: some View {
        Form {
            if !UserDefaults.standard.bool(forKey: "setupComplete") {
                SetupGuide(model: model)
            }
            Section("Open the grid") {
                LabeledContent("Keyboard shortcut") {
                    Button(model.recording ? "Press the keys…" : model.shortcut.title) {
                        if model.recording { model.stopRecording() } else { model.startRecording() }
                    }
                    .accessibilityLabel(model.recording ? "Recording, press the new shortcut, or Esc to cancel"
                                        : "Keyboard shortcut \(model.shortcut.title), press to change")
                }
                if let note = model.shortcutNote { caption(note) }
                if !model.shortcutWorks && !model.recording {
                    caption("\(model.shortcut.title) is not working, as it is taken. Choose another.")
                }
                Toggle("Trackpad swipe: up opens, down closes", isOn: $swipe).disabled(!model.swipeAvailable)
                Picker("Fingers", selection: $swipeFingers) {
                    ForEach([3, 4], id: \.self) { Text(model.swipesTaken.contains($0) ? "\($0), used by macOS" : "\($0), free").tag($0) }
                }
                .disabled(!swipe || !model.swipeAvailable)
                if !model.swipeAvailable {
                    caption("No trackpad was found when Dockmission started.")
                } else if model.swipesTaken.contains(swipeFingers) {
                    caption("macOS already uses this swipe. Pick a free one, or change it in Trackpad settings.")
                    Button("Open Trackpad Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!)
                    }
                }
            }
            Section("Grid") {
                Picker("Background", selection: $background) {
                    ForEach(Background.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                caption("Open the grid again to see the change.")
            }
            Section("Stage Strip") {
                Toggle("Keep the app in front and the others in a strip", isOn: Binding(get: { stage }, set: { model.setStrip($0) }))
                caption("Other apps wait at the left edge. Hold ⌥ and tap Tab to switch apps, or ` for windows.")
            }
            Section("Dock") {
                Toggle("Show window cards over Dock icons", isOn: $dockCards)
                Picker("When resting on a card", selection: $cardRest) {
                    ForEach(CardRest.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(!dockCards)
                caption("Works with a Dock at the bottom or the side, on any screen.")
            }
            Section("Menu bar") {
                Toggle("Second menu bar", isOn: $secondMenuBar)
                    .onChange(of: secondMenuBar) { ExtrasBar.shared.update() }
                    // on stays switchable, for a laptop used with its lid closed
                    .disabled(!model.hasNotch && !secondMenuBar)
                caption("Rest the pointer on the notch to see only the menu bar items that do not fit. Needs a screen with a notch.")
            }
            Section("Permissions") {
                permission("Accessibility", granted: model.accessibility, pane: "Accessibility",
                           why: "Needed to list and switch windows.")
                permission("Screen Recording", granted: model.screenRecording, pane: "ScreenCapture",
                           why: "Optional, for window pictures. Quit and reopen Dockmission after allowing it.")
                Button("Recheck permissions") { model.refresh() }
                caption("For missing previews, restore the window on this desktop and refresh the grid. Some apps block capture. After granting access, quit and reopen Dockmission.")
            }
            WindowPreferences()
            Section("General") {
                Toggle("Open Dockmission at login",
                       isOn: Binding(get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
                                     set: { model.setLaunchAtLogin($0) }))
                if model.loginStatus == .requiresApproval {
                    LabeledContent("Waiting for your approval") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let note = model.loginNote { caption(note) }
                Toggle(isOn: $updates) {
                    Text("Check for updates automatically")
                    caption("Asks GitHub once a day. A newer version shows in the menu bar menu.")
                }
                .onChange(of: updates) { Task { await checkForUpdates() } }
                LabeledContent {
                    Button("Show in Finder") {
                        let logs = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Dockmission.log")
                        NSWorkspace.shared.activateFileViewerSelecting([logs])
                    }
                    .accessibilityLabel("Show the log in Finder")
                } label: {
                    Text("Log")
                    caption("App names and result codes. No window titles.")
                }
            }
        }
        .formStyle(.grouped)
        // no taller than the room between the menu bar and the Dock, less our title bar; the form scrolls
        .frame(width: 480, height: min(830, (NSScreen.main?.visibleFrame.height ?? 862) - 32))
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func permission(_ name: String, granted: Bool, pane: String, why: String) -> some View {
        LabeledContent {
            if granted { Text("Allowed").foregroundStyle(.secondary) }
            else { Button("Open System Settings") { openPrivacySettings(pane) }.accessibilityLabel("Open \(name) settings") }
        } label: {
            Text(name)
            caption(why)
        }
    }
}

/// An ordinary window, made when first asked for.
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Dockmission Settings"
        window.contentViewController = NSHostingController(rootView: SettingsView(model: model))
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        window.center()
        return window
    }()

    init(model: SettingsModel) { self.model = model }

    func show() {
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // coming back from System Settings is when a permission has most likely changed
    func windowDidBecomeKey(_ notification: Notification) { model.refresh() }
    func windowDidResignKey(_ notification: Notification) { model.stopRecording() }
    func windowWillClose(_ notification: Notification) { model.stopRecording() }
}
