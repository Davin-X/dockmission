import SwiftUI

extension NSScreen {
    var workspaceID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

enum WindowPrefs {
    static var privacy: Bool { UserDefaults.standard.bool(forKey: "privatePreviews") }
    static var search: String { UserDefaults.standard.string(forKey: "gridSearch") ?? "/" }
    static var preview: UInt16 { UserDefaults.standard.bool(forKey: "previewWithP") ? 35 : 49 }
    static var previewName: String { preview == 49 ? "Space" : "P" }
    static func delay(_ key: String, _ fallback: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? fallback
    }
    static func excluded(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return UserDefaults.standard.stringArray(forKey: "excludedApps")?.contains(id) == true
    }
    @MainActor static func excludedDisplays() -> [CGRect] {
        let ids = UserDefaults.standard.stringArray(forKey: "excludedDisplays") ?? []
        guard !ids.isEmpty, let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.filter { ids.contains($0.workspaceID) }.map {
            topLeft($0.frame, primaryHeight: primary.frame.height)
        }
    }
    static func excludes(_ rect: CGRect, in displays: [CGRect]) -> Bool {
        displays.contains { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) }
    }
    static let changed = Notification.Name("DockmissionWindowRulesChanged")
    @MainActor static func invalidate() {
        clearPreviewCache()
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

struct WindowPreferences: View {
    @AppStorage("privatePreviews") private var privacy = false
    @AppStorage("gridSearch") private var search = "/"
    @AppStorage("previewWithP") private var previewWithP = false
    @AppStorage("dockDelay") private var dockDelay = 0.25
    @AppStorage("gridDelay") private var gridDelay = 0.12
    @AppStorage("stripDelay") private var stripDelay = 0.3
    @State private var apps = UserDefaults.standard.stringArray(forKey: "excludedApps") ?? []
    @State private var displays = UserDefaults.standard.stringArray(forKey: "excludedDisplays") ?? []

    private func rule(_ name: String, _ id: String, _ list: Binding<[String]>, key: String) -> some View {
        Toggle(name, isOn: Binding(get: { list.wrappedValue.contains(id) }, set: { on in
            list.wrappedValue = list.wrappedValue.filter { $0 != id } + (on ? [id] : [])
            UserDefaults.standard.set(list.wrappedValue, forKey: key)
            WindowPrefs.invalidate()
        }))
    }

    private func delay(_ title: String, _ seconds: Binding<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: seconds, in: 0...1, step: 0.05).frame(width: 145)
            Text("\(Int((seconds.wrappedValue * 1000).rounded())) ms").monospacedDigit().frame(width: 65)
        }
    }

    var body: some View {
        Section("Grid shortcuts") {
            Picker("Start search", selection: $search) {
                ForEach(["/", ";", "."], id: \.self) { Text($0) }
            }
            Picker("Hold for preview", selection: $previewWithP) {
                Text("Space").tag(false)
                Text("P").tag(true)
            }
            if previewWithP { Text("Use Tab to reach the app normally assigned to P.").font(.caption) }
        }
        Section("Hover delay") {
            delay("Dock cards", $dockDelay)
            delay("Switch grid apps", $gridDelay)
            delay("Strip previews", $stripDelay)
        }
        Section("Privacy and exclusions") {
            Toggle("Private previews", isOn: $privacy)
                .onChange(of: privacy) { _, _ in WindowPrefs.invalidate() }
            Text("Clears cached pictures and stops new captures. App icons and window titles remain visible. Pictures stay in memory only.").font(.caption)
            Button("Clear cached pictures") { WindowPrefs.invalidate() }
            DisclosureGroup("Excluded apps") {
                let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }
                let ids = Set(running.compactMap(\.bundleIdentifier) + apps)
                ForEach(ids.sorted(), id: \.self) { id in
                    rule(running.first { $0.bundleIdentifier == id }?.localizedName ?? id, id, $apps, key: "excludedApps")
                }
            }
            DisclosureGroup("Excluded displays") {
                let screens = NSScreen.screens
                ForEach(Set(screens.map(\.workspaceID) + displays).sorted(), id: \.self) { id in
                    rule(screens.first { $0.workspaceID == id }?.localizedName ?? id, id, $displays, key: "excludedDisplays")
                }
            }
            Text("Excluded apps stay out of the switcher and layouts. A window on an excluded display excludes its entire app because Stage Strip hides whole apps.").font(.caption)
        }
    }
}

struct SetupGuide: View {
    let model: SettingsModel
    @AppStorage("setupComplete") private var complete = false
    var body: some View {
        if !complete {
            Section("Get started") {
                Text("1. Allow Accessibility to list and switch windows. Screen Recording adds optional previews.")
                if !model.accessibility { Button("Allow Accessibility") { openPrivacySettings("Accessibility") } }
                if !model.screenRecording && !WindowPrefs.privacy {
                    Button("Set up previews") { openPrivacySettings("ScreenCapture") }
                }
                Text("2. Press \(model.shortcut.title) to open the grid. Use the arrows and Return to switch. Escape steps back.")
                if model.swipeAvailable {
                    Text("3. Swipe up to open and down to close. Choose a free gesture below if macOS uses yours.")
                }
                Button("Finish setup") { complete = true }
            }
        }
    }
}
