import AppKit
import SwiftUI

/// The app in front is the stage; the others are hidden and wait in a strip on the left, which comes out for the
/// pointer at the edge or a two-finger swipe, or stays visible if chosen. ⇧-click puts two together.
func clampedStripWidth(_ asked: CGFloat) -> CGFloat { min(max(asked, 110), 300) }
private func tileHeight(_ width: CGFloat) -> CGFloat { (width * 0.72).rounded() }
/// The resize handle's own column, right of the cards.
private let handleWidth: CGFloat = 14
/// An app's windows show as a stack: this many cards, each this far up and right of the one before.
// shortcut: windows past the third are only counted; page through the stack if they need picking.
private let stackMost = 3
private let stackStep: CGFloat = 10

/// An app already on the stage leaves it as it is; any other takes it over.
func nextStage(_ stage: Set<pid_t>, front: pid_t) -> Set<pid_t> { stage.contains(front) ? stage : [front] }

/// Those used, the latest first, then the rest as listed.
func recentFirst<T: Equatable>(_ used: [T], listed: [T]) -> [T] {
    used.filter(listed.contains) + listed.filter { !used.contains($0) }
}

/// The apps for the strip: never one on the stage.
func stripOrder(_ used: [pid_t], listed: [pid_t], stage: Set<pid_t>) -> [pid_t] {
    recentFirst(used, listed: listed).filter { !stage.contains($0) }
}

/// Pushing anywhere against the screen's left side brings the strip out; it stays while the pointer is on or just past it.
func stripShows(_ showing: Bool, pointer: CGPoint, screen: CGRect, strip: CGRect) -> Bool {
    guard pointer.x >= screen.minX, pointer.y >= screen.minY, pointer.y <= screen.maxY else { return false }
    // at the edge it stays at any height, or it would blink above and below the strip
    if pointer.x < screen.minX + 2 { return true }
    return showing && pointer.x < strip.maxX + 24 && pointer.y >= strip.minY && pointer.y <= strip.maxY
}

/// Where a window dragged out of the strip lands: its title bar under the pointer, all in the area. Top-left origin.
func dropped(_ size: CGSize, at point: CGPoint, into area: CGRect) -> CGRect {
    fit(CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - 14), size: size), into: area)
}

/// The place `by` steps on, going round at either end.
func wrapped(_ index: Int, by: Int, count: Int) -> Int { ((index + by) % count + count) % count }

/// Moves and shrinks a frame into the area.
func fit(_ frame: CGRect, into area: CGRect) -> CGRect {
    let size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
    return CGRect(x: min(max(frame.minX, area.minX), area.maxX - size.width),
                  y: min(max(frame.minY, area.minY), area.maxY - size.height),
                  width: size.width, height: size.height)
}

@MainActor private func showAllApps() {
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.isHidden { app.unhide() }
}

private struct StripWindow: Identifiable {
    let id: Int
    let picture: CGImage?
}

private struct StripTile: Identifiable {
    let id: pid_t
    let name: String
    let icon: NSImage?
    /// The one last in front first.
    let windows: [StripWindow]
}

/// The switcher's highlight: an app, and which of its windows.
private struct Chosen {
    let app: pid_t
    let window: Int
    /// "2 of 3", for windows that look alike.
    let place: String?
}

private struct StripView: View {
    let tiles: [StripTile]
    let width: CGFloat
    let chosen: Chosen?
    /// An app, which of its windows, and whether to add it to the stage.
    let pick: (pid_t, Int, Bool) -> Void
    /// A card being dragged: its app and window, and true when it is let go.
    let carry: (pid_t, Int, Bool) -> Void
    /// Called as the handle is dragged, and with true when it is let go.
    let resize: (Bool) -> Void
    /// The handle moved by VoiceOver, by this much.
    let widen: (CGFloat) -> Void

    var body: some View {
        // cards that do not all fit are scrolled to, so a wider strip loses none
        ScrollViewReader { scroller in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) { ForEach(tiles) { stack($0) } }
            }
            .onChange(of: chosen?.app) { _, app in if let app { scroller.scrollTo(app) } }
        }
        .padding(.trailing, handleWidth)
        .overlay(alignment: .trailing) {
            // solid: a click on a see-through part of the panel goes to the window underneath
            Capsule().fill(.white.opacity(0.8)).frame(width: 4, height: 44)
                .frame(width: handleWidth, height: 72).background(Color(white: 0.28), in: Capsule())
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { _ in resize(false) }.onEnded { _ in resize(true) })
                .help("Drag to resize the strip")
                .accessibilityLabel("Strip width")
                .accessibilityAdjustableAction { widen($0 == .increment ? 20 : -20) }
        }
    }

    private func stack(_ tile: StripTile) -> some View {
        let shown = Array(tile.windows.prefix(stackMost).enumerated())
        return ZStack {
            // the front one is drawn last, over the others
            ForEach(shown.reversed(), id: \.element.id) { depth, window in
                let back = CGFloat(depth) * stackStep, ahead = CGFloat(shown.count - 1 - depth) * stackStep
                Button { pick(tile.id, window.id, NSEvent.modifierFlags.contains(.shift)) } label: {
                    card(tile, window, front: depth == 0)
                        .contentShape(Rectangle())
                        .padding(EdgeInsets(top: ahead, leading: back, bottom: back, trailing: ahead))
                }
                .buttonStyle(.plain)
                // beside the button's own, which must keep working; a drag let go off the card is no click
                .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { _ in carry(tile.id, window.id, false) }.onEnded { _ in carry(tile.id, window.id, true) })
                .help(depth == 0 ? "\(tile.name): click to switch, drag out or ⇧-click to add" : "\(tile.name): bring this window forward")
                .accessibilityLabel(depth == 0 ? "Switch to \(tile.name), windows: \(tile.windows.count)"
                                    : "Switch to \(tile.name), window \(depth + 1) in the stack")
            }
        }
        .padding(8)
        .frame(width: width - handleWidth, height: tileHeight(width))
        .overlay {
            if chosen?.app == tile.id {
                RoundedRectangle(cornerRadius: 13).strokeBorder(Color.accentColor, lineWidth: 3).padding(3)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if chosen?.app == tile.id, let place = chosen?.place {
                Text(place).font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).background(Color.accentColor, in: Capsule()).padding(6)
            }
        }
    }

    private func card(_ tile: StripTile, _ window: StripWindow, front: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            // solid, or the window underneath shows through and the cards cannot be told from it
            RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.16))
            if let picture = window.picture {
                Image(decorative: picture, scale: 1).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6)).padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if front, let icon = tile.icon { Image(nsImage: icon).resizable().frame(width: 32, height: 32) }
            } else if front {
                // not pictured yet: a hidden app cannot be captured until it has been forward once
                VStack(spacing: 4) {
                    if let icon = tile.icon { Image(nsImage: icon).resizable().frame(width: 44, height: 44) }
                    Text(tile.name).font(.caption).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.25)))
        .overlay(alignment: .topTrailing) {
            if front && tile.windows.count > stackMost {
                Text("\(tile.windows.count)").font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).background(.black.opacity(0.7), in: Capsule()).padding(4)
            }
        }
        .shadow(radius: 4)
    }
}

// shortcut: main screen only, and no dragging from the stage back to the strip; add if asked for.
@MainActor final class StageStrip {
    private var stage: Set<pid_t> = []
    private var used: [pid_t] = []
    /// The app picked in the strip, which counts even if it is the Finder.
    private var picked: pid_t?
    /// Each app's window that was last in front, which leads its stack.
    private var lead: [pid_t: Int] = [:]
    private var working: Task<Void, Never>?
    private var pointer: Any?
    /// While ⌥ is held after ⌥Tab: the apps and their windows as they were, and the highlight among them.
    private var switching: (choices: [(pid: pid_t, windows: [Int])], app: Int, window: Int)?
    private var releases: [Any] = []
    private lazy var switchKeys: [(HotKey, Shortcut)] = [
        (HotKey(id: 3) { [weak self] in self?.switchApps(by: -1) }, .switchBack),
        (HotKey(id: 4) { [weak self] in self?.switchWindows() }, .switchWindows),
        (HotKey(id: 5) { [weak self] in self?.endSwitch(add: true) }, .switchGroup),
        (HotKey(id: 6) { [weak self] in self?.cancelSwitch() }, .switchCancel),
    ]
    /// Brought out by a swipe: the pointer is elsewhere, so it stays until the pointer reaches it or time is up.
    private var held: Task<Void, Never>?
    /// There is something for the panel to show.
    private var filled = false
    private var listed: [AppWindows] = []
    private var width = clampedStripWidth(UserDefaults.standard.object(forKey: Prefs.stripWidthKey) as? Double ?? 156)
    private var host: FirstClickView?
    private lazy var panel: NSPanel = {
        let panel = DockPreviews.floating("Dockmission Stage strip")
        // under the grid and the Dock cards
        panel.level = .floating
        // the window's own shadow draws a ragged dark rim around the cards, which have their own
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces]
        return panel
    }()

    func switchedOff() {
        cancelSwitch()
        working?.cancel()
        stage = []
        if let pointer { NSEvent.removeMonitor(pointer) }
        pointer = nil
        filled = false
        hide()
        showAllApps()
    }

    /// `front` has come to the front, or the strip has just been switched on.
    func activated(_ front: NSRunningApplication?) {
        guard Prefs.stage, AXIsProcessTrusted(), let front, front.activationPolicy == .regular,
              front.processIdentifier != getpid() else { return }
        if pointer == nil {
            pointer = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
        }
        working?.cancel()
        working = Task { await arrange(front) }
    }

    private func pointerMoved() {
        guard switching == nil, !Prefs.stripKept, filled, let screen = NSScreen.screens.first else { return }
        let show = stripShows(panel.isVisible, pointer: NSEvent.mouseLocation, screen: screen.frame, strip: panel.frame)
        if let held {
            if !show { return }
            held.cancel()
            self.held = nil
        }
        if show == panel.isVisible { return }
        if show { appear() } else { panel.orderOut(nil) }
    }

    func reveal() {
        guard switching == nil, Prefs.stage, !Prefs.stripKept, filled else { return }
        held?.cancel()
        appear()
        held = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { hide() }
        }
    }

    private func appear() {
        if panel.isVisible { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        held?.cancel()
        held = nil
        panel.orderOut(nil)
    }

    private func arrange(_ front: NSRunningApplication) async {
        let began = Date()
        let apps = await listWindowsInBackground().compactMap { $0 }
        if Task.isCancelled { return }
        let pid = front.processIdentifier
        let asked = picked == pid
        picked = nil
        func showing(_ entry: AppWindows) -> Bool { entry.windows.contains { $0.here && !$0.minimized } }
        // a click on the desktop brings the Finder forward, and clearing the stage for that would leave it empty
        let desktop = front.bundleIdentifier == "com.apple.finder" && !asked
        // nor is an app with no window a stage
        if !desktop, apps.contains(where: { $0.id == pid && showing($0) }) {
            let before = stage
            stage = nextStage(stage, front: pid)
            used = [pid] + used.filter { $0 != pid }
            let leaving = apps.filter { !stage.contains($0.id) && !$0.app.isHidden && showing($0) }
            // a hidden app's windows cannot be captured, so those leaving the stage, or never pictured, are taken
            // now; waiting for new pictures of the others would only slow the switch
            let blank = leaving.filter { entry in
                before.contains(entry.id)
                    || entry.windows.contains { $0.here && !$0.minimized && lastPreview(of: $0.id) == nil }
            }
            if !blank.isEmpty, let listed = await windowsToCapture() {
                for entry in blank { await rememberPreviews(of: entry, from: listed) }
            }
            if Task.isCancelled { return }
            for entry in leaving {
                // shortcut: asked on the main thread; move it off if the stall watcher fires here
                let axApp = AXUIElementCreateApplication(entry.id)
                AXUIElementSetMessagingTimeout(axApp, 0.3)
                if let main = attribute(axApp, kAXMainWindowAttribute),
                   let window = entry.windows.first(where: { CFEqual($0.element, main) }) { lead[entry.id] = window.id }
                entry.app.hide()
            }
            log("stage: hid \(leaving.count) apps in \(Int(Date().timeIntervalSince(began) * 1000)) ms, \(blank.count) pictured first")
        }
        present(apps)
        if Prefs.stripKept { makeRoom() }
    }

    private func present(_ apps: [AppWindows]) {
        listed = apps.filter { $0.windows.contains(where: \.here) }
        render()
    }

    private func render() {
        guard let area = NSScreen.screens.first?.visibleFrame else { return }
        let order = stripOrder(used, listed: listed.map(\.id), stage: stage)
        let marked = switching.map { (app: $0.choices[$0.app], window: $0.window) }
        let tiles = order.compactMap { pid in listed.first { $0.id == pid } }.map { entry in
            // the highlighted window is shown in front of its stack
            let front = marked?.app.pid == entry.id ? marked.map { $0.app.windows[$0.window] } : lead[entry.id]
            let ids = recentFirst(front.map { [$0] } ?? [], listed: entry.windows.filter(\.here).map(\.id))
            return StripTile(id: entry.id, name: entry.name, icon: entry.app.icon,
                             windows: ids.map { StripWindow(id: $0, picture: lastPreview(of: $0)) })
        }
        log("stage: \(stage.count) on stage, \(tiles.count) in strip, \(Int(width)) wide")
        filled = !tiles.isEmpty
        guard filled else { return hide() }
        let chosen = marked.map { mark in
            Chosen(app: mark.app.pid, window: mark.app.windows[mark.window],
                   place: mark.app.windows.count > 1 ? "\(mark.window + 1) of \(mark.app.windows.count)" : nil)
        }
        let view = AnyView(StripView(tiles: tiles, width: width, chosen: chosen,
                                     pick: { [weak self] pid, window, add in self?.pick(pid, window: window, add: add) },
                                     carry: { [weak self] pid, window, done in self?.carried(pid, window: window, done: done) },
                                     resize: { [weak self] done in self?.dragged(done: done) },
                                     widen: { [weak self] by in
                                         guard let self else { return }
                                         resize(to: width + by, done: true)
                                     }))
        // the same view is kept, or a drag on its handle would end at the first step
        if let host {
            host.rootView = view
        } else {
            host = FirstClickView(rootView: view)
            panel.contentView = host
        }
        let height = min(CGFloat(tiles.count) * tileHeight(width), area.height)
        panel.setFrame(CGRect(x: area.minX, y: area.midY - height / 2, width: width, height: height), display: true)
        if Prefs.stripKept { appear() }
    }

    private func dragged(done: Bool) { resize(to: NSEvent.mouseLocation.x - panel.frame.minX + 6, done: done) }

    private func resize(to asked: CGFloat, done: Bool) {
        width = clampedStripWidth(asked)
        render()
        guard done else { return }
        UserDefaults.standard.set(Double(width), forKey: Prefs.stripWidthKey)
        if Prefs.stripKept { makeRoom() }
    }

    /// Moves the staged windows out from under a strip that stays.
    // shortcut: windows are only pushed aside, never grown back when the strip narrows or goes; restore if asked.
    private func makeRoom() {
        guard filled, let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let free = CGRect(x: area.minX + width, y: screen.frame.height - area.maxY,
                          width: area.width - width, height: area.height)
        for entry in listed where stage.contains(entry.id) {
            for window in entry.windows where window.here && !window.minimized {
                guard let place = windowFrame(window), place.minX < free.minX, place.maxX > area.minX else { continue }
                let code = setFrame(fit(place, into: free), of: window)
                if code != .success { log("stage: move \(entry.name): code \(code.rawValue)") }
            }
        }
    }

    /// ⌥Tab was pressed: highlights the app used before, then each one on.
    func switchApps(by: Int) {
        if var now = switching {
            now.app = wrapped(now.app, by: by, count: now.choices.count)
            now.window = 0
            switching = now
            return render()
        }
        guard Prefs.stage, filled else { return }
        let choices = stripOrder(used, listed: listed.map(\.id), stage: stage).compactMap { pid in
            listed.first { $0.id == pid }.map { entry in
                (pid: pid, windows: recentFirst(lead[pid].map { [$0] } ?? [], listed: entry.windows.filter(\.here).map(\.id)))
            }
        }
        guard !choices.isEmpty else { return }
        switching = (choices, wrapped(by > 0 ? -1 : 0, by: by, count: choices.count), 0)
        held?.cancel()
        held = nil
        render()
        appear()
        // taken only now, so other apps keep these keys the rest of the time
        for (key, shortcut) in switchKeys where !key.register(shortcut) { log("switcher: \(shortcut.title) refused") }
        let released: (NSEvent) -> Void = { [weak self] event in
            if !event.modifierFlags.contains(.option) { MainActor.assumeIsolated { self?.endSwitch(add: false) } }
        }
        releases = [NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: released),
                    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { released($0); return $0 }].compactMap { $0 }
        // a quick tap may have let ⌥ go before anything watched for it
        if !NSEvent.modifierFlags.contains(.option) { endSwitch(add: false) }
    }

    private func switchWindows() {
        guard var now = switching else { return }
        now.window = wrapped(now.window, by: 1, count: now.choices[now.app].windows.count)
        switching = now
        render()
    }

    /// ⌥ let go switches to the highlight; ⌥Space adds it to the stage instead.
    private func endSwitch(add: Bool) {
        guard let now = switching else { return }
        cancelSwitch()
        let choice = now.choices[now.app]
        log("switcher: \(add ? "group" : "switch")")
        pick(choice.pid, window: choice.windows[now.window], add: add)
    }

    func cancelSwitch() {
        guard switching != nil else { return }
        switching = nil
        for (key, _) in switchKeys { key.unregister() }
        releases.forEach(NSEvent.removeMonitor)
        releases = []
        render()
        if !Prefs.stripKept { hide() }
    }

    /// The app's icon under the pointer while its card is dragged.
    private lazy var ghost: NSPanel = {
        let ghost = DockPreviews.floating("Dockmission Stage drag")
        ghost.ignoresMouseEvents = true
        ghost.hasShadow = false
        return ghost
    }()

    /// Letting go right of the strip puts the app beside the stage, its window where it was dropped.
    private func carried(_ pid: pid_t, window id: Int, done: Bool) {
        // or a strip brought out by a swipe would go away mid-drag
        held?.cancel()
        held = nil
        let point = NSEvent.mouseLocation
        if !done {
            if !ghost.isVisible, let icon = listed.first(where: { $0.id == pid })?.app.icon {
                ghost.contentView = NSImageView(image: icon)
                ghost.setContentSize(CGSize(width: 64, height: 64))
                ghost.orderFrontRegardless()
            }
            ghost.setFrameOrigin(CGPoint(x: point.x - 32, y: point.y - 32))
            return
        }
        ghost.orderOut(nil)
        if point.x > panel.frame.maxX { pick(pid, window: id, add: true, at: point) }
    }

    private func pick(_ pid: pid_t, window id: Int, add: Bool, at drop: CGPoint? = nil) {
        guard let entry = listed.first(where: { $0.id == pid }),
              let window = entry.windows.first(where: { $0.id == id && $0.here }) else { return }
        lead[pid] = id
        if add { stage.insert(pid) }
        picked = pid
        if !Prefs.stripKept { hide() }
        switchTo(window, of: entry.app)
        if let drop, let screen = NSScreen.screens.first, let place = windowFrame(window) {
            let area = screen.visibleFrame
            let top = CGRect(x: area.minX, y: screen.frame.height - area.maxY, width: area.width, height: area.height)
            let code = setFrame(dropped(place.size, at: CGPoint(x: drop.x, y: screen.frame.height - drop.y), into: top), of: window)
            if code != .success { log("stage: drop \(entry.name): code \(code.rawValue)") }
        }
    }

    /// The choice between staying and coming out on demand has changed.
    func keptChanged(front: NSRunningApplication?) {
        hide()
        render()
        activated(front)
    }
}
