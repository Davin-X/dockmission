import AppKit
import Carbon.HIToolbox
import SwiftUI

private func counted(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

struct WindowList: View {
    let trusted: Bool
    let apps: [AppWindows]
    let pick: (Window, NSRunningApplication) -> Void

    var body: some View {
        if !trusted {
            VStack(spacing: 12) {
                Text("WindowGrid needs Accessibility access to list and switch windows.")
                Text("If it already looks switched on, remove it from the list and add it again. This happens after a rebuild.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Open Accessibility settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }
            .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(apps) { entry in
                Section("\(entry.name): \(counted(entry.windows.count, "window"))" + (entry.extra > 0 ? ", \(counted(entry.extra, "other record")) not reachable" : "")) {
                    ForEach(entry.windows) { window in
                        Button { pick(window, entry.app) } label: {
                            Text(window.title + (window.minimized ? " (minimised)" : "") + (window.here ? "" : " (saved from another desktop)"))
                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "WindowGrid"
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        return panel
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let registered = registerHotKey()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "▦"
        statusItem.button?.setAccessibilityLabel("WindowGrid")
        let menu = NSMenu()
        menu.addItem(withTitle: registered ? "Show windows (⌃⌥G)" : "Show windows (⌃⌥G is taken)",
                     action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit WindowGrid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        // asks macOS to show its own permission prompt; only the user can grant it
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        log("launch: hotkey \(registered), accessibility \(trusted)")
        // remember windows while their desktop is showing; macOS stops listing them once you leave
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(desktopChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(desktopChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        desktopChanged()
    }

    @objc private func desktopChanged() {
        // the window list can lag behind the desktop animation
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(scan), object: nil)
        perform(#selector(scan), with: nil, afterDelay: 0.3)
    }

    @objc private func scan() {
        if AXIsProcessTrusted() { _ = listWindows() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return false
    }

    private func registerHotKey() -> Bool {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: 0x5747_5244, id: 1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_G), UInt32(controlKey | optionKey), id,
                                   GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    func toggle() {
        if panel.isVisible && NSApp.isActive { panel.orderOut(nil) } else { show() }
    }

    @objc func show() {
        let trusted = AXIsProcessTrusted()
        panel.contentView = NSHostingView(rootView: WindowList(trusted: trusted, apps: trusted ? listWindows() : []) { [weak self] window, app in
            // switch while we are still the active app, so macOS lets us hand over focus
            switchTo(window, of: app)
            self?.panel.orderOut(nil)
        })
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

@main struct WindowGridApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
