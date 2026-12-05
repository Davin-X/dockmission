import AppKit
import SwiftUI

/// The app in front is the stage; the others are hidden and wait in a strip on the left, which comes out for the
/// pointer at the edge or a two-finger swipe, or stays visible if chosen. ⇧-click makes a group, which stays together.
func clampedStripWidth(_ asked: CGFloat) -> CGFloat { min(max(asked, 110), 300) }
private func tileHeight(_ width: CGFloat) -> CGFloat { (width * 0.72).rounded() }
/// The resize handle's own column, right of the cards.
private let handleWidth: CGFloat = 14
/// An app's windows show as a stack: this many cards, each this far up and right of the one before.
// shortcut: windows past the third are only counted; page through the stack if they need picking.
private let stackMost = 3
private let stackStep: CGFloat = 10

/// An app already on the stage leaves it as it is; any other takes it over, bringing its group.
func nextStage(_ stage: Set<pid_t>, front: pid_t, groups: [Set<pid_t>] = []) -> Set<pid_t> {
    stage.contains(front) ? stage : groups.first { $0.contains(front) } ?? [front]
}

/// The groups once `stage` is what is on screen: an app is in one at most, and one app is no group.
func regrouped(_ groups: [Set<pid_t>], stage: Set<pid_t>) -> [Set<pid_t>] {
    (groups.map { $0.subtracting(stage) } + [stage]).filter { $0.count > 1 }
}

/// Apps in the order given, a group's together at the place of its first.
func stripUnits(_ order: [pid_t], groups: [Set<pid_t>]) -> [[pid_t]] {
    var taken: Set<pid_t> = []
    return order.compactMap { pid in
        if taken.contains(pid) { return nil }
        let group = groups.first { $0.contains(pid) } ?? [pid]
        let unit = order.filter(group.contains)
        taken.formUnion(unit)
        return unit
    }
}

/// A stack's windows from each app's, its leading one first: every app's leader comes before any other window.
func stacked<T>(_ apps: [[T]]) -> [T] {
    apps.compactMap(\.first) + apps.flatMap { $0.dropFirst() }
}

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

/// Where a quick ⌥Tab lands: the tile after the one in front, or the first when none is. Nil with nowhere to go.
func tabTarget(count: Int, onStage: Bool) -> Int? {
    let to = onStage ? 1 : 0
    return to < count ? to : nil
}

/// The window ⌥` goes to, round a fixed order so that quick taps reach them all. Nil with no other to go to.
func windowAfter(_ current: Int?, in ids: [Int]) -> Int? {
    ids.count > 1 ? wrapped(current.flatMap(ids.firstIndex) ?? -1, by: 1, count: ids.count) : nil
}

/// The strip's bottom and height: centred, but `above` tiles added on top leave those under them where they were.
func stripSpan(_ tiles: Int, above: Int, tile: CGFloat, area: CGRect) -> (y: CGFloat, height: CGFloat) {
    let height = min(CGFloat(tiles) * tile, area.height)
    let below = min(CGFloat(tiles - above) * tile, area.height)
    let top = min(area.midY + below / 2 + CGFloat(above) * tile, area.maxY)
    return (max(top - height, area.minY), height)
}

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
    let app: pid_t
    let name: String
    let icon: NSImage?
    let picture: CGImage?
}

/// An app, or a group of them.
private struct StripTile: Identifiable {
    let id: [pid_t]
    /// The one last in front first.
    let windows: [StripWindow]
}

/// The switcher's highlight: a tile, and which of its windows.
private struct Chosen {
    let tile: [pid_t]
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
            .onChange(of: chosen?.tile) { _, tile in if let tile { scroller.scrollTo(tile) } }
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
                Button { pick(window.app, window.id, NSEvent.modifierFlags.contains(.shift)) } label: {
                    card(tile, window, front: depth == 0)
                        .contentShape(Rectangle())
                        .padding(EdgeInsets(top: ahead, leading: back, bottom: back, trailing: ahead))
                }
                .buttonStyle(.plain)
                // beside the button's own, which must keep working; a drag let go off the card is no click
                .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { _ in carry(window.app, window.id, false) }.onEnded { _ in carry(window.app, window.id, true) })
                .help(depth == 0 ? "\(window.name): click to switch, drag out or ⇧-click to add" : "\(window.name): bring this window forward")
                .accessibilityLabel(depth > 0 ? "Switch to \(window.name), window \(depth + 1) in the stack"
                                    : "Switch to \(window.name)\(tile.id.count > 1 ? ", in a group of \(tile.id.count)" : ""), windows: \(tile.windows.count)")
            }
        }
        .padding(8)
        .frame(width: width - handleWidth, height: tileHeight(width))
        .overlay {
            if chosen?.tile == tile.id {
                RoundedRectangle(cornerRadius: 13).strokeBorder(Color.accentColor, lineWidth: 3).padding(3)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if chosen?.tile == tile.id, let place = chosen?.place {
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
                // a group's front card carries every member's icon, which is what tells it from an app's stack
                if front { HStack(spacing: 2) { ForEach(icons(tile), id: \.app) { icon($0, 32) } } }
            } else if front {
                // not pictured yet: a hidden app cannot be captured until it has been forward once
                VStack(spacing: 4) {
                    HStack(spacing: 2) { ForEach(icons(tile), id: \.app) { icon($0, 44) } }
                    Text(window.name).font(.caption).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 6)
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

    /// One window for each app in the tile, the front one's first.
    private func icons(_ tile: StripTile) -> [StripWindow] {
        tile.windows.enumerated().filter { at, window in tile.windows.firstIndex { $0.app == window.app } == at }.map(\.element)
    }

    @ViewBuilder private func icon(_ window: StripWindow, _ side: CGFloat) -> some View {
        if let icon = window.icon { Image(nsImage: icon).resizable().scaledToFit().frame(maxWidth: side, maxHeight: side) }
    }
}

/// A tile the switcher can land on.
private typealias Choice = (apps: [pid_t], windows: [(pid: pid_t, id: Int)])

// shortcut: main screen only, and no dragging from the stage back to the strip; add if asked for.
@MainActor final class StageStrip {
    private var stage: Set<pid_t> = []
    /// Apps that come to the stage together. Kept only while running: pids do not outlive it.
    // shortcut: no way to take one app out; ⇧-clicking it onto another stage moves it, and switching the strip off clears all.
    private var groups: [Set<pid_t>] = []
    /// False while something else has the screen.
    var mayCycle: () -> Bool = { true }
    private var used: [pid_t] = []
    /// The app picked in the strip, which counts even if it is the Finder.
    private var picked: pid_t?
    /// Each app's window that was last in front, which leads its stack.
    private var lead: [pid_t: Int] = [:]
    private var working: Task<Void, Never>?
    private var pointer: Any?
    /// While ⌥ is held after ⌥Tab or ⌥`: the tiles and their windows as they were, and the highlight among them.
    private var switching: (choices: [Choice], tile: Int, window: Int)?
    private var releases: [Any] = []
    private lazy var switchKeys: [(HotKey, Shortcut)] = [
        (HotKey(id: 3) { [weak self] in self?.switchApps(by: -1) }, .switchBack),
        (HotKey(id: 5) { [weak self] in self?.endSwitch(add: true) }, .switchGroup),
        (HotKey(id: 6) { [weak self] in self?.cancelSwitch() }, .switchCancel),
    ]
    /// ⌥`, taken while a group is on stage as well as while switching.
    private lazy var windowKey = HotKey(id: 4) { [weak self] in self?.switchWindows() }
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
        groups = []
        takeWindowKey()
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
        let running = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        stage.formIntersection(running)
        groups = groups.map { $0.intersection(running) }.filter { $0.count > 1 }
        // a click on the desktop brings the Finder forward, and clearing the stage for that would leave it empty
        let desktop = front.bundleIdentifier == "com.apple.finder" && !asked
        // nor is an app with no window a stage
        if !desktop, apps.contains(where: { $0.id == pid && showing($0) }) {
            let before = stage
            stage = nextStage(stage, front: pid, groups: groups)
            groups = regrouped(groups, stage: stage)
            // before anything is waited for: a switch that cuts this short would leave them hidden for good
            if stage != before { bringBack(apps, front: pid) }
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
                noteLead(entry)
                entry.app.hide()
            }
            log("stage: hid \(leaving.count) apps in \(Int(Date().timeIntervalSince(began) * 1000)) ms, \(blank.count) pictured first")
        }
        present(apps)
        takeWindowKey()
        if Prefs.stripKept { makeRoom() }
    }

    /// Shows the rest of a group that has come to the stage, then puts the app asked for back on top.
    private func bringBack(_ apps: [AppWindows], front: pid_t) {
        let hidden = apps.filter { stage.contains($0.id) && $0.id != front && $0.app.isHidden }
        guard !hidden.isEmpty, let entry = apps.first(where: { $0.id == front }) else { return }
        noteLead(entry)
        hidden.forEach { $0.app.unhide() }
        log("stage: group of \(stage.count) back")
        if let window = entry.windows.first(where: { $0.id == lead[front] }) ?? entry.windows.first(where: { $0.here && !$0.minimized }) {
            switchTo(window, of: entry.app)
        }
    }

    /// Remembers which window the app has in front, to put it on top of its stack.
    private func noteLead(_ entry: AppWindows) {
        // shortcut: asked on the main thread; move it off if the stall watcher fires here
        let axApp = AXUIElementCreateApplication(entry.id)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        if let main = attribute(axApp, kAXMainWindowAttribute),
           let window = entry.windows.first(where: { CFEqual($0.element, main) }) { lead[entry.id] = window.id }
    }

    private func present(_ apps: [AppWindows]) {
        listed = apps.filter { $0.windows.contains(where: \.here) }
        render()
    }

    private func render() {
        guard let area = NSScreen.screens.first?.visibleFrame else { return }
        // while switching it shows what the switcher goes through, grouped apps included
        let units = switching?.choices.map(\.apps)
            ?? stripUnits(stripOrder(used, listed: listed.map(\.id), stage: stage), groups: groups)
        let marked = switching.map { (unit: $0.choices[$0.tile], window: $0.window) }
        let tiles = units.map { unit in
            var windows = windowsOf(unit)
            // the highlighted window is shown in front of its stack
            if let marked, marked.unit.apps == unit {
                let id = marked.unit.windows[marked.window].id
                windows = windows.filter { $0.id == id } + windows.filter { $0.id != id }
            }
            return StripTile(id: unit, windows: windows.compactMap { window in
                listed.first { $0.id == window.pid }.map {
                    StripWindow(id: window.id, app: $0.id, name: $0.name, icon: $0.app.icon, picture: lastPreview(of: window.id))
                }
            })
        }
        log("stage: \(stage.count) on stage, \(tiles.count) in strip, \(Int(width)) wide")
        filled = !tiles.isEmpty
        guard filled else { return hide() }
        let chosen = marked.map { mark in
            Chosen(tile: mark.unit.apps, window: mark.unit.windows[mark.window].id,
                   place: mark.unit.windows.count > 1 ? "\(mark.window + 1) of \(mark.unit.windows.count)" : nil)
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
        // the switcher adds the stage's own tile on top
        let above = switching == nil ? 0 : units.filter { $0.contains(where: stage.contains) }.count
        let span = stripSpan(tiles.count, above: above, tile: tileHeight(width), area: area)
        panel.setFrame(CGRect(x: area.minX, y: span.y, width: width, height: span.height), display: true)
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

    /// A tile's windows here, each app's last in front leading.
    private func windowsOf(_ unit: [pid_t]) -> [(pid: pid_t, id: Int)] {
        stacked(unit.compactMap { pid in
            listed.first { $0.id == pid }.map { entry in
                recentFirst(lead[pid].map { [$0] } ?? [], listed: entry.windows.filter(\.here).map(\.id)).map { (pid: pid, id: $0) }
            }
        })
    }

    /// ⌥Tab was pressed: highlights the tile used before the one on stage, then each one on. ⇧ only steps back.
    func switchApps(by: Int) {
        if var now = switching {
            now.tile = wrapped(now.tile, by: by, count: now.choices.count)
            now.window = 0
            switching = now
            return render()
        }
        // an empty strip still switches, within a group
        guard Prefs.stage else { return }
        startSwitch(show: true) { choices, onStage in tabTarget(count: choices.count, onStage: onStage).map { ($0, 0) } }
    }

    /// ⌥` was pressed: the highlighted tile's next window, or else the next in the group on stage.
    private func switchWindows() {
        if var now = switching {
            now.window = wrapped(now.window, by: 1, count: now.choices[now.tile].windows.count)
            switching = now
            render()
            // ⌥ held for a second tap: now there is something to look at
            return appear()
        }
        guard Prefs.stage, mayCycle() else { return }
        // like ⌘`, a quick tap shows nothing and passes over minimized windows
        startSwitch(show: false) { choices, onStage in
            guard onStage else { return nil }
            let open = Set(listed.flatMap(\.windows).filter { !$0.minimized }.map(\.id))
            choices[0].windows = choices[0].windows.filter { open.contains($0.id) }.sorted { $0.id < $1.id }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            return windowAfter(front.flatMap { lead[$0] }, in: choices[0].windows.map(\.id)).map { (0, $0) }
        }
    }

    /// `start` picks the first highlight, told whether the first tile is the one in front.
    private func startSwitch(show: Bool, _ start: (inout [Choice], Bool) -> (Int, Int)?) {
        // grouped apps stay on screen, so their front window has not been noted on leaving
        listed.filter { stage.contains($0.id) }.forEach(noteLead)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var choices: [Choice] = stripUnits(recentFirst(used, listed: listed.map(\.id)), groups: groups)
            .map { (apps: $0, windows: windowsOf($0)) }.filter { !$0.windows.isEmpty }
        guard let first = choices.first, let (tile, window) = start(&choices, front.map(first.apps.contains) ?? false) else { return }
        switching = (choices, tile, window)
        held?.cancel()
        held = nil
        // not even drawn otherwise: a strip that stays would flicker
        if show {
            render()
            appear()
        }
        // taken only now, so other apps keep these keys the rest of the time
        for (key, shortcut) in switchKeys where !key.register(shortcut) { log("switcher: \(shortcut.title) refused") }
        takeWindowKey()
        let released: (NSEvent) -> Void = { [weak self] event in
            if !event.modifierFlags.contains(.option) { MainActor.assumeIsolated { self?.endSwitch(add: false) } }
        }
        releases = [NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: released),
                    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { released($0); return $0 }].compactMap { $0 }
        // a quick tap may have let ⌥ go before anything watched for it
        if !NSEvent.modifierFlags.contains(.option) { endSwitch(add: false) }
    }

    private func takeWindowKey() {
        guard switching != nil || (Prefs.stage && stage.count > 1) else { return windowKey.unregister() }
        if !windowKey.register(.switchWindows) { log("switcher: \(Shortcut.switchWindows.title) refused") }
    }

    /// ⌥ let go switches to the highlight; ⌥Space adds it to the stage instead.
    private func endSwitch(add: Bool) {
        guard let now = switching else { return }
        cancelSwitch()
        let window = now.choices[now.tile].windows[now.window]
        log("switcher: \(add ? "group" : "switch")")
        pick(window.pid, window: window.id, add: add)
    }

    func cancelSwitch() {
        guard switching != nil else { return }
        switching = nil
        for (key, _) in switchKeys { key.unregister() }
        releases.forEach(NSEvent.removeMonitor)
        releases = []
        takeWindowKey()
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
        if add {
            stage.insert(pid)
            // saved here: another switch can cut `arrange` short before it gets to it
            groups = regrouped(groups, stage: stage)
        }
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
