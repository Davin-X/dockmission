import AppKit
import ScreenCaptureKit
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

/// True on an opened disk image, and for the read-only copy macOS runs a downloaded app from until it is moved.
func onReadOnlyVolume(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var showItem: NSMenuItem!
    private var updateItem: NSMenuItem!
    /// Unlike a timer, keeps to once a day across sleep.
    private let dailyUpdateCheck = NSBackgroundActivityScheduler(identifier: "io.github.davin-x.dockmission.update")
    private lazy var hotKey = HotKey { [weak self] in self?.toggle() }
    private var settingsModel: SettingsModel!
    private let strip = StageStrip()
    private lazy var switchKey = HotKey(id: 2) { [weak self] in
        guard let self, !gridUp else { return }
        strip.switchApps(by: 1)
    }
    private lazy var windowKey = HotKey(id: 4) { [weak self] in
        guard let self, !gridUp else { return }
        strip.switchWindows()
    }
    private let history = ArrangementHistory()
    private var undoItem: NSMenuItem!
    private let workspaces = NSMenu()
    private var stageItem: NSMenuItem!
    private var keptItem: NSMenuItem!
    private lazy var settings = SettingsWindow(model: settingsModel)
    private weak var current: GridModel?
    /// The app in front before Settings took over, which the strip should put on stage when switched on there.
    private weak var lastOther: NSRunningApplication?
    /// The app that had the keyboard before the grid opened.
    private var previous: NSRunningApplication?
    /// Set while the apps are being asked for their windows, before the grid appears.
    private var opening: Task<Void, Never>?
    private var gridUp: Bool { opening != nil || panel.isVisible && NSApp.isActive }
    private lazy var dock = DockPreviews { [weak self] in self?.gridUp == true }
    private lazy var panel: GridPanel = {
        let panel = GridPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = "Dockmission"
        // above the Dock and the menu bar
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // we hide it ourselves on losing the front, which can spare it for a screenshot
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // before any permission prompt: a copy on the disk image is gone once that is ejected
        if onReadOnlyVolume(Bundle.main.bundleURL) {
            let alert = NSAlert()
            alert.messageText = "Move Dockmission to Applications first"
            alert.informativeText = "Quit, drag Dockmission onto Applications in Finder, then open it from there."
            alert.addButton(withTitle: "Quit")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return NSApp.terminate(nil)
        }
        let swipes = watchSwipes { [weak self] swipe in MainActor.assumeIsolated { self?.swiped(swipe) } }
        settingsModel = SettingsModel(swipeAvailable: swipes,
                                      register: { [weak self] in self?.hotKey.register($0) ?? false },
                                      unregister: { [weak self] in self?.hotKey.unregister() },
                                      changed: { [weak self] in self?.nameShowItem() },
                                      setStrip: { [weak self] in self?.setStrip($0) })
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Dockmission")
        statusItem.button?.setAccessibilityLabel("Dockmission")
        let menu = NSMenu()
        showItem = add("", #selector(show), to: menu)
        nameShowItem()
        SnapPicker.shared.area = { [weak self] screen in self?.panelArea(screen) ?? screen.visibleFrame }
        SnapPicker.shared.apply = { [weak self] target, choices, screen in
            self?.place(target, choices: choices, screen: screen, starting: SnapPicker.shared.picked.isEmpty) ?? false
        }
        PanelPicker.shared.apply = { [weak self] layout in self?.arrange(layout) }
        let arrange = menu.addItem(withTitle: "Arrange Windows", action: nil, keyEquivalent: "")
        let layouts = NSMenu()
        for layout in PanelLayout.allCases {
            add(layout.rawValue, #selector(arrangeWindows(_:)), to: layouts).representedObject = layout
        }
        arrange.submenu = layouts
        undoItem = add("Undo Window Arrangement", #selector(undoArrangement), to: menu)
        menu.addItem(withTitle: "Workspaces", action: nil, keyEquivalent: "").submenu = workspaces
        rebuildWorkspaces()
        stageItem = add("Stage Strip", #selector(toggleStrip), to: menu)
        keptItem = add("Keep Strip Visible", #selector(toggleKept), to: menu)
        menu.delegate = self
        menu.addItem(.separator())
        add("About Dockmission", #selector(showAbout), to: menu)
        updateItem = add("", #selector(openReleases), to: menu)
        updateItem.isHidden = true
        add("Check for Updates…", #selector(checkNow), to: menu)
        add("Settings…", #selector(showSettings), ",", to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Dockmission", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        dailyUpdateCheck.repeats = true
        dailyUpdateCheck.interval = 24 * 60 * 60
        dailyUpdateCheck.schedule { done in
            Task {
                await checkForUpdates()
                done(.finished)
            }
        }
        Task { await checkForUpdates() }
        ExtrasBar.shared.update()
        NSApp.mainMenu = mainMenu()
        // asks macOS to show its own permission prompt; only the user can grant it
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        // for the pictures on the cards; macOS prompts only the first time, and cards work without it
        let pictures = !WindowPrefs.privacy && CGRequestScreenCaptureAccess()
        // macOS lists an app under Screen Recording only after it tries a capture
        if !pictures && !WindowPrefs.privacy { Task { _ = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) } }
        watchStalls(stalled: {
            log("stall: not responding, saving Dockmission-stall.txt")
            saveSample()
        }, recovered: { log("stall: responding again after \(String(format: "%.1f", $0)) s") })
        log("launch: hotkey \(settingsModel.shortcutWorks), swipe \(swipes), accessibility \(trusted), screen recording \(pictures)")
        // remember windows while their desktop is showing; macOS stops listing them once you leave
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(desktopChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appQuit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        strip.activated(NSWorkspace.shared.frontmostApplication)
        takeSwitchKey()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            log("app lost front, grid hides if open")
            MainActor.assumeIsolated {
                self?.current?.cancelTyped()
                self?.hideUnlessScreenshot("lost front")
            }
        }
        // a crowded menu bar can hide the icon behind the notch, taking the settings with it
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            let window = self?.statusItem.button?.window
            log("menu icon: at \(window?.frame.integral ?? .zero), on screen \(window?.occlusionState.contains(.visible) ?? false)")
        }
        desktopChanged()
        // without it nothing works, so show where to allow it
        NotificationCenter.default.addObserver(self, selector: #selector(resetPreviews), name: WindowPrefs.changed, object: nil)
        // an upgrade is already set up; only a new install needs the guide
        if trusted { UserDefaults.standard.set(true, forKey: "setupComplete") } else { showSettings() }
    }

    @objc private func resetPreviews() {
        putGridAway()
        panel.contentView = nil
        panel.onKey = nil
        dock.hide("preview settings changed", atOnce: true)
        PanelPicker.shared.clear()
        SnapPicker.shared.cancel()
        LayoutPreview.shared.dismiss()
        strip.refreshPictures()
        pictured.removeAll()
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, _ key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func nameShowItem() {
        showItem.title = settingsModel.shortcutWorks ? "Show Windows (\(settingsModel.shortcut.title))"
            : "Show Windows (\(settingsModel.shortcut.title) is taken)"
    }

    /// Never on screen, as we have no menu bar of our own, but it is what makes ⌘, ⌘W and ⌘Q work in our windows.
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        add("Settings…", #selector(showSettings), ",", to: app)
        app.addItem(withTitle: "Quit Dockmission", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for menu in [app, window] { main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
        return main
    }

    @objc private func showSettings() {
        dock.hide("settings opened", atOnce: true)
        // or a half-typed window number would still pick its window
        current?.cancelTyped()
        putGridAway()
        settings.show()
    }

    // shortcut: a normal quit only; after a crash, force quit or kill, apps stay hidden until the strip runs again.
    func applicationWillTerminate(_ notification: Notification) {
        // with the strip off, hidden apps are the user's own doing
        if Prefs.stage { strip.switchedOff() }
    }

    @objc private func arrangeWindows(_ sender: NSMenuItem) {
        guard let layout = sender.representedObject as? PanelLayout else { return }
        arrange(layout)
    }

    /// Without Accessibility no window can be read or moved, so say that instead of finding none.
    private func canMoveWindows() -> Bool {
        if AXIsProcessTrusted() { return true }
        putGridAway()
        let alert = NSAlert()
        alert.messageText = "Dockmission needs Accessibility permission"
        alert.informativeText = "It is needed to read and move windows. Allow it under Permissions in Settings."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { showSettings() }
        return false
    }

    private func arrange(_ layout: PanelLayout) {
        guard canMoveWindows() else { return }
        guard let primary = NSScreen.screens.first else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary
        guard !WindowPrefs.excludes(panelArea(screen), in: WindowPrefs.excludedDisplays()) else { NSSound.beep(); return }
        let picker = PanelPicker.shared
        guard picker.choices.isEmpty || picker.choices.count == layout.count else {
            picker.message = "Pick exactly \(layout.count) windows"
            return
        }
        let target = SnapTarget(layout: layout, index: 0)
        if picker.choices.isEmpty {
            Task {
                let visible = await layout.frontWindows(in: panelArea(screen), display: topLeft(screen.frame, primaryHeight: primary.frame.height))
                LayoutPreview.shared.show(target.orderedFrames(in: panelArea(screen)), choices: visible, on: screen) {
                    SnapPicker.shared.start(target, on: screen, with: visible)
                }
            }
        } else {
            let choices = picker.choices
            LayoutPreview.shared.show(target.orderedFrames(in: panelArea(screen)), choices: choices, on: screen) {
                if self.place(target, choices: choices, screen: screen) { picker.clear() }
                else { picker.message = "Check that windows can resize" }
            }
        }
    }

    private func panelArea(_ screen: NSScreen) -> CGRect {
        guard let primary = NSScreen.screens.first else { return screen.visibleFrame }
        var area = topLeft(screen.visibleFrame, primaryHeight: primary.frame.height)
        if screen == primary { area = area.divided(atDistance: strip.reservedWidth, from: .minXEdge).remainder }
        return area
    }

    private func place(_ target: SnapTarget, choices: [PanelChoice], screen: NSScreen, starting: Bool = true) -> Bool {
        place(choices, frames: target.orderedFrames(in: panelArea(screen)), starting: starting)
    }

    private func place(_ choices: [PanelChoice], frames: [CGRect], starting: Bool) -> Bool {
        guard let first = choices.first else { return false }
        let excluded = WindowPrefs.excludedDisplays()
        guard !frames.contains(where: { WindowPrefs.excludes($0, in: excluded) }) else { return false }
        guard choices.allSatisfy({ !$0.app.isTerminated && canTile($0.window) }) else {
            NSSound.beep()
            return false
        }
        guard history.remember(choices, starting: starting, stage: { strip.makeStageUndo() }) else { return false }
        putGridAway()
        dock.hide("arrange windows", atOnce: true)
        strip.stageTogether(Set(choices.map { $0.app.processIdentifier }), front: first.app)
        var failed = false
        for (choice, target) in zip(choices, frames).reversed() {
            if choice.app.isHidden { choice.app.unhide() }
            let element = choice.window.element
            if attribute(element, kAXMinimizedAttribute) as? Bool == true {
                AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            let result = setFrame(target, of: choice.window)
            log("arrange: window \(choice.id), target \(target), actual \(frame(of: element) ?? .zero), code \(result.rawValue)")
            if result != .success { failed = true }
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        switchTo(first.window, of: first.app)
        return !failed
    }

    @objc private func undoArrangement() {
        LayoutPreview.shared.dismiss()
        SnapPicker.shared.cancel()
        history.undo()
    }

    private func rebuildWorkspaces() {
        workspaces.removeAllItems()
        add("Save Current Workspace…", #selector(saveWorkspace), to: workspaces)
        let remove = NSMenu()
        let saved = SavedWorkspace.all
        guard !saved.isEmpty else { return }
        workspaces.addItem(.separator())
        for (index, workspace) in saved.enumerated() {
            add(workspace.name, #selector(loadWorkspace(_:)), to: workspaces).tag = index
            add(workspace.name, #selector(deleteWorkspace(_:)), to: remove).tag = index
        }
        workspaces.addItem(.separator())
        workspaces.addItem(withTitle: "Delete Workspace", action: nil, keyEquivalent: "").submenu = remove
    }

    @objc private func deleteWorkspace(_ item: NSMenuItem) {
        guard SavedWorkspace.all.indices.contains(item.tag) else { return }
        let name = SavedWorkspace.all[item.tag].name
        putGridAway()
        let alert = NSAlert()
        alert.messageText = "Delete “\(name)”?"
        alert.informativeText = "This can’t be undone. Your windows stay as they are."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        // the list is looked at again, as it could change while the alert was open
        guard alert.runModal() == .alertFirstButtonReturn, SavedWorkspace.all.indices.contains(item.tag),
              SavedWorkspace.all[item.tag].name == name else { return }
        SavedWorkspace.all.remove(at: item.tag)
        rebuildWorkspaces()
    }

    private func workspaceWindows() async -> [String: [PanelChoice]] {
        let apps = await listWindowsInBackground()
        var windows: [String: [PanelChoice]] = [:]
        for case let entry? in apps where !entry.unread {
            guard let bundle = entry.app.bundleIdentifier else { continue }
            for window in entry.windows where window.here {
                windows[bundle, default: []].append(PanelChoice(window: window, app: entry.app))
            }
        }
        return windows
    }

    @objc private func saveWorkspace() {
        guard canMoveWindows() else { return }
        // saved first, so it is the one that gets focus and stays on top after a restore
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        Task {
            let apps = await workspaceWindows()
            var positions: [SavedPosition] = []
            for (bundle, choices) in apps.sorted(by: { ($0.key == front ? 0 : 1, $0.key) < ($1.key == front ? 0 : 1, $1.key) }) {
                for (index, choice) in choices.enumerated() where !choice.app.isHidden && !choice.window.minimized {
                    guard canTile(choice.window), let rect = frame(of: choice.window.element),
                          let screen = NSScreen.screens.first(where: { panelArea($0).intersects(rect) &&
                              topLeft($0.frame, primaryHeight: NSScreen.screens[0].frame.height).contains(CGPoint(x: rect.midX, y: rect.midY)) }) else { continue }
                    positions.append(SavedPosition(bundle: bundle, ordinal: index, display: screen.workspaceID,
                                                   frame: rect, area: panelArea(screen),
                                                   number: windowNumber?(choice.window.element)))
                }
            }
            afterTask { self.nameWorkspace(positions) }
        }
    }

    private func nameWorkspace(_ positions: [SavedPosition]) {
        let alert = NSAlert()
        guard !positions.isEmpty else {
            alert.messageText = "Open a resizable window to save a workspace."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        alert.messageText = "Save workspace"
        alert.informativeText = "Saves positions for \(positions.count) windows. Hidden and minimised windows are not saved. Restore moves the same windows back; a reopened window takes the nearest place of its app."
        let name = NSTextField(string: freeWorkspaceName(taken: SavedWorkspace.all.map(\.name)))
        name.frame.size = CGSize(width: 280, height: 26)
        alert.accessoryView = name
        alert.window.initialFirstResponder = name
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        SavedWorkspace.all.append(SavedWorkspace(name: title, windows: positions))
        rebuildWorkspaces()
    }

    @objc private func loadWorkspace(_ item: NSMenuItem) {
        guard canMoveWindows(), SavedWorkspace.all.indices.contains(item.tag) else { return }
        let workspace = SavedWorkspace.all[item.tag]
        Task {
            let apps = await workspaceWindows()
            let screens = NSScreen.screens.filter { !WindowPrefs.excludes(panelArea($0), in: WindowPrefs.excludedDisplays()) }
            let targets: [(bundle: String, ordinal: Int, number: UInt32?, frame: CGRect)] = workspace.windows.compactMap { position in
                guard let screen = screens.first(where: { $0.workspaceID == position.display }) else { return nil }
                return (position.bundle, position.ordinal, position.number, position.resolve(in: panelArea(screen)))
            }
            let open = apps.mapValues { $0.map { choice -> (number: UInt32?, frame: CGRect, minimized: Bool)? in
                guard canTile(choice.window), let rect = frame(of: choice.window.element) else { return nil }
                return (windowNumber?(choice.window.element), rect, choice.window.minimized)
            } }
            let matches = matchWorkspace(targets, open: open)
            let choices = matches.compactMap { apps[targets[$0.wanted].bundle]?[$0.window] }
            let frames = matches.map { targets[$0.wanted].frame }
            afterTask { self.confirmRestore(choices, frames: frames, of: workspace.windows.count, on: screens.first) }
        }
    }

    private func confirmRestore(_ choices: [PanelChoice], frames: [CGRect], of saved: Int, on screen: NSScreen?) {
        if choices.count < saved {
            let alert = NSAlert()
            alert.messageText = "Matched \(choices.count) of \(saved) windows"
            alert.informativeText = "Reconnect the saved display or reopen missing windows to restore the complete workspace."
            if !choices.isEmpty { alert.addButton(withTitle: "Preview matches") }
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn, !choices.isEmpty else { return }
        }
        guard let screen else { return }
        LayoutPreview.shared.show(frames, choices: choices, on: screen) {
            if !self.place(choices, frames: frames, starting: true) {
                let alert = NSAlert()
                alert.messageText = "Couldn’t move a window. It may have closed or changed."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    @objc private func toggleStrip() { setStrip(!Prefs.stage) }

    private func setStrip(_ on: Bool) {
        guard on != Prefs.stage else { return }
        UserDefaults.standard.set(on, forKey: Prefs.stageKey)
        if Prefs.stage {
            let front = NSWorkspace.shared.frontmostApplication
            strip.activated(front?.processIdentifier == getpid() ? lastOther : front)
        } else { strip.switchedOff() }
        takeSwitchKey()
    }

    /// Held only while the strip is on, so other apps keep ⌥Tab and ⌥` otherwise.
    private func takeSwitchKey() {
        guard Prefs.stage else {
            switchKey.unregister()
            return windowKey.unregister()
        }
        log("switcher key: registered \(switchKey.register(.switchApps)), window key \(windowKey.register(.switchWindows))")
    }

    @objc private func toggleKept() {
        UserDefaults.standard.set(!Prefs.stripKept, forKey: Prefs.stripKeptKey)
        if Prefs.stage { strip.keptChanged(front: NSWorkspace.shared.frontmostApplication) }
    }

    @objc private func appQuit() { strip.activated(NSWorkspace.shared.frontmostApplication) }

    /// Looked at as the menu opens, so the switch in Settings needs no telling.
    func menuNeedsUpdate(_ menu: NSMenu) {
        undoItem.isEnabled = history.canUndo
        stageItem.state = Prefs.stage ? .on : .off
        keptItem.state = Prefs.stripKept ? .on : .off
        keptItem.isEnabled = Prefs.stage
        menu.autoenablesItems = false
        updateItem.isHidden = !Prefs.updates || newerVersion == nil
        updateItem.title = "Update available: \(newerVersion ?? "")…"
    }

    @objc private func openReleases() {
        putGridAway()
        NSWorkspace.shared.open(releasesPage)
    }

    /// Asked for from the menu, so every outcome is said, switch on or off.
    @objc private func checkNow() {
        Task {
            let answered = await checkForUpdates(asked: true)
            afterTask { self.tellUpdate(answered) }
        }
    }

    /// An alert run from inside a task would hold up the main queue, swipes included, until closed.
    private func afterTask(_ show: @escaping @MainActor () -> Void) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                // or the grid would cover the alert
                self.putGridAway()
                show()
            }
        }
    }

    private func tellUpdate(_ answered: Bool) {
        let alert = NSAlert()
        let found = answered ? newerVersion : nil
        if !answered {
            alert.messageText = "Could not check for updates"
            alert.informativeText = "Could not read the latest release from GitHub. Try again later."
        } else if let found {
            alert.messageText = "Dockmission \(found) is available"
            alert.addButton(withTitle: "Open Releases Page")
            alert.addButton(withTitle: "Later")
        } else {
            alert.messageText = "Dockmission is up to date"
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, found != nil { openReleases() }
    }

    @objc private func showAbout() {
        putGridAway()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    /// Shift-Command-4 takes the front for a moment; the grid stays so it can be captured, and goes once something else is in front.
    private func hideUnlessScreenshot(_ why: String) {
        // looked at a moment later: the front moves after we resign, and opened from our menu we are not yet in front
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            let front = NSWorkspace.shared.frontmostApplication
            guard let self, !NSApp.isActive, front?.processIdentifier != getpid(),
                  front?.bundleIdentifier != "com.apple.screencaptureui" else { return }
            if panel.isVisible { log("grid hidden: \(why), front \(front?.localizedName ?? "?")") }
            // only hidden, it would come back with an old window list the next time we are in front
            panel.orderOut(nil)
        }
    }

    @objc private func desktopChanged() {
        hideUnlessScreenshot("desktop changed")
        // the window list can lag behind the desktop animation
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(scan), object: nil)
        perform(#selector(scan), with: nil, afterDelay: 0.3)
    }

    /// Only the app now in front is listed: a full scan on every app switch would stall on any hung app.
    @objc private func appActivated(_ note: Notification) {
        hideUnlessScreenshot("app activated")
        let front = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        // taking a screenshot of the cards must not close them
        if front?.bundleIdentifier != "com.apple.screencaptureui" { dock.hide("another app came forward") }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(scanFront), object: nil)
        perform(#selector(scanFront), with: nil, afterDelay: 0.3)
        if let front, front.processIdentifier != getpid() { lastOther = front }
        strip.activated(front)
    }

    @objc private func scanFront() {
        if panel.isVisible && NSApp.isActive { return }
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular,
              app.processIdentifier != getpid() else { return }
        dock.attach()
        let records = windowRecords(CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])[app.processIdentifier] ?? 0
        Task {
            let seen = remembered(app)
            let reading = await Task.detached { readWindows(of: app, records: records, patient: false, remembered: seen) }.value
            if let entry = merge(reading) { await picture(entry) }
        }
    }

    @objc private func scan() {
        // opening the grid has just scanned, and scanning again would stall its animation
        if panel.isVisible && NSApp.isActive { return }
        guard AXIsProcessTrusted() else { return }
        // again on every change: the Dock may have restarted, or access may only just have been granted
        dock.attach()
        if scanning {
            // the running scan may have read before this change
            scanAgain = true
            return
        }
        scanning = true
        Task {
            let apps = await listWindowsInBackground()
            scanning = false
            if scanAgain {
                scanAgain = false
                scan()
            }
            // also here, for those who only use the Dock cards and never open the grid
            forgetPreviews(allBut: apps)
            // picture the app being visited now, so its cards are ready the next time the grid opens
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if let entry = apps.compactMap({ $0 }).first(where: { $0.id == front }) { await picture(entry) }
        }
    }

    private var scanning = false
    private var scanAgain = false
    private var pictured: [pid_t: Date] = [:]

    /// Background pictures of the app being visited, at most every few seconds each: quick switching must not capture every time.
    private func picture(_ entry: AppWindows) async {
        pictured = pictured.filter { Date().timeIntervalSince($0.value) < 5 }
        if pictured[entry.id] != nil { return }
        pictured[entry.id] = Date()
        await rememberPreviews(of: entry)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return false
    }

    func toggle() {
        if gridUp {
            log("grid closed: shortcut")
            current?.cancelTyped()
            closeGrid(handBack: panel.isVisible)
        } else { show() }
    }

    /// Also drops an opening still waiting for the apps, so the grid cannot appear over what came after.
    private func putGridAway() {
        opening?.cancel()
        opening = nil
        panel.orderOut(nil)
    }

    /// Without handing back, closing leaves us in front with no window, and typing goes nowhere.
    private func closeGrid(handBack: Bool) {
        putGridAway()
        guard handBack, let previous, !previous.isTerminated else { return }
        NSApp.yieldActivation(to: previous)
        previous.activate()
    }

    /// Up opens the grid, down closes it; either does nothing when the grid is already that way.
    private func swiped(_ swipe: Swipe) {
        // the strip has its own switch, so the grid's swipe setting does not apply
        if swipe == .fromLeft {
            if !gridUp { strip.reveal() }
            return
        }
        if !Prefs.swipe || gridUp == (swipe == .up) { return }
        if swipe == .up {
            log("grid: asked for by swipe")
            show()
        } else {
            log("grid closed: swipe")
            current?.cancelTyped()
            closeGrid(handBack: panel.isVisible)
        }
    }

    @objc func show() {
        strip.cancelSwitch()
        // over an open alert the grid would get no clicks or keys
        guard opening == nil, NSApp.modalWindow == nil else { return }
        dock.hide("grid opened", atOnce: true)
        if !(panel.isVisible && NSApp.isActive) {
            // nil when it is us, with Settings in front: closing the grid should then leave that there
            let front = NSWorkspace.shared.frontmostApplication
            previous = front?.processIdentifier == getpid() ? nil : front
        }
        let trusted = AXIsProcessTrusted()
        opening = Task {
            // every app at once, so hung ones do not add their waits together
            let apps = trusted ? await listWindowsInBackground() : []
            if Task.isCancelled { return }
            opening = nil
            // again: one may have been asked for while we waited
            dock.hide("grid opened", atOnce: true)
            present(apps, trusted: trusted)
        }
    }

    private func present(_ apps: [AppWindows?], trusted: Bool) {
        let model = GridModel(trusted: trusted, apps: apps) { [weak self] in
            self?.closeGrid(handBack: self?.current?.handedOver == false)
        }
        panel.onKey = { event in
            if event.type == .keyUp {
                model.keyUp(event.keyCode)
                return false
            }
            return model.key(event.keyCode, text: event.characters ?? "", isRepeat: event.isARepeat)
        }
        current = model
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        let display = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        panel.contentView = NSHostingView(rootView: GridView(model: model, openSettings: { [weak self] in self?.showSettings() },
                                                            display: display ?? CGMainDisplayID()))
        if let screen { panel.setFrame(screen.frame, display: true) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.loadAllPreviews()
    }
}

@main struct DockmissionApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
