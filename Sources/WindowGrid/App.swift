import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A borderless panel refuses the keyboard unless told otherwise.
final class GridPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }

    // taken here because the SwiftUI scroll views would otherwise use the arrow keys
    override func sendEvent(_ event: NSEvent) {
        // every key up gets through, so Space let go with ⌘ held still ends the large preview
        if event.type == .keyDown && event.modifierFlags.isDisjoint(with: [.command, .control, .option])
            || event.type == .keyUp,
           onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private weak var current: GridModel?
    private lazy var panel: GridPanel = {
        let panel = GridPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = "WindowGrid"
        // above the Dock and the menu bar
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let registered = registerHotKey()
        let swipes = watchSwipes { [weak self] in MainActor.assumeIsolated { self?.swiped() } }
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
        // for the pictures on the cards; macOS prompts only the first time, and cards work without it
        let pictures = CGRequestScreenCaptureAccess()
        watchStalls(stalled: {
            log("stall: not responding, saving WindowGrid-stall.txt")
            saveSample()
        }, recovered: { log("stall: responding again after \(String(format: "%.1f", $0)) s") })
        log("launch: hotkey \(registered), swipe \(swipes), accessibility \(trusted), screen recording \(pictures)")
        // remember windows while their desktop is showing; macOS stops listing them once you leave
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(desktopChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(desktopChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            log("app lost front, grid hides if open")
            MainActor.assumeIsolated { self?.current?.cancelTyped() }
        }
        desktopChanged()
    }

    @objc private func desktopChanged() {
        // the window list can lag behind the desktop animation
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(scan), object: nil)
        perform(#selector(scan), with: nil, afterDelay: 0.3)
    }

    @objc private func scan() {
        // opening the grid has just scanned, and scanning again would stall its animation
        if panel.isVisible && NSApp.isActive { return }
        guard AXIsProcessTrusted() else { return }
        let apps = listWindows()
        // picture the app being visited now, so its cards are ready the next time the grid opens
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let entry = apps.compactMap({ $0 }).first(where: { $0.id == front }) {
            Task { await rememberPreviews(of: entry) }
        }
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
        if panel.isVisible && NSApp.isActive {
            log("grid closed: shortcut")
            current?.cancelTyped()
            panel.orderOut(nil)
        } else { show() }
    }

    private func swiped() {
        if panel.isVisible && NSApp.isActive { return }
        show()
        // a swipe is not an event macOS sends us, so check that it let us come to the front
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            log("swipe: app active \(NSApp.isActive), grid showing \(self?.panel.isVisible ?? false)")
        }
    }

    @objc func show() {
        let trusted = AXIsProcessTrusted()
        let model = GridModel(trusted: trusted, apps: trusted ? listWindows() : []) { [weak self] in
            self?.panel.orderOut(nil)
        }
        panel.onKey = { event in
            if event.type == .keyUp {
                model.keyUp(event.keyCode)
                return false
            }
            return model.key(event.keyCode, text: event.characters ?? "", isRepeat: event.isARepeat)
        }
        current = model
        panel.contentView = NSHostingView(rootView: GridView(model: model))
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            panel.setFrame(screen.frame, display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.loadAllPreviews()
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
