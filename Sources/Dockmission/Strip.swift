import AppKit
import SwiftUI

/// The app in front is the stage; the others are hidden and wait in a strip on the left, which comes out for the
/// pointer at the edge or a two-finger swipe, or stays visible if chosen. ⇧-click, or a card dropped onto another,
/// makes a group, which stays together.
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

enum CardDrop { case nothing, beside, group }

/// What a card dropped onto another does. The stage's own card stays put: a strip group made with it would be undone
/// at once. Onto the stage's card, the app joins what is on screen.
func cardDrop(_ pid: pid_t, onto: [pid_t], stage: Set<pid_t>) -> CardDrop {
    if onto.contains(pid) || stage.contains(pid) { return .nothing }
    return onto.contains(where: stage.contains) ? .beside : .group
}

/// `old` with the apps read again put in their places, new ones last; one read again but not found is dropped.
func updated<Entry: Identifiable>(_ old: [Entry], with fresh: [Entry], read: Set<Entry.ID>) -> [Entry] {
    old.compactMap { entry in read.contains(entry.id) ? fresh.first { $0.id == entry.id } : entry }
        + fresh.filter { entry in !old.contains { $0.id == entry.id } }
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

/// Pushing anywhere against the screen's left side brings the strip out; it stays while the pointer is on or just past it.
func stripShows(_ showing: Bool, pointer: CGPoint, screen: CGRect, strip: CGRect, previews: CGRect? = nil) -> Bool {
    if showing, previews?.contains(pointer) == true { return true }
    guard pointer.x >= screen.minX, pointer.y >= screen.minY, pointer.y <= screen.maxY else { return false }
    // at the edge it stays at any height, or it would blink above and below the strip
    if pointer.x < screen.minX + 2 { return true }
    return showing && pointer.x < strip.maxX + 24 && pointer.y >= strip.minY && pointer.y <= strip.maxY
}

/// The pointer went off the main screen's left side, onto a monitor there. Moves are sampled, so it can skip right
/// past the edge that brings the strip out.
func leftOffEdge(from: CGPoint, to: CGPoint, screen: CGRect) -> Bool {
    from.x >= screen.minX && to.x < screen.minX && to.y >= screen.minY && to.y <= screen.maxY
}

/// AppKit's coordinates, which start at the primary screen's bottom left, as the top-left ones windows are placed in.
func topLeft(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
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

/// The strip's bottom and height, centred.
func stripSpan(_ tiles: Int, tile: CGFloat, area: CGRect) -> (y: CGFloat, height: CGFloat) {
    let height = min(CGFloat(tiles) * tile, area.height)
    return (area.midY - height / 2, height)
}

let previewCard = CGSize(width: 240, height: 180)

/// ⌥`'s window previews: up to four across, as many rows as fit the area, the rest scrolled to.
func previewLayout(_ count: Int, area: CGSize) -> (columns: Int, size: CGSize) {
    let step = CGSize(width: previewCard.width + 12, height: previewCard.height + 12)
    let columns = max(1, min(count, 4, Int((area.width - 12) / step.width)))
    let rows = (count + columns - 1) / columns
    return (columns, CGSize(width: CGFloat(columns) * step.width + 12, height: min(CGFloat(rows) * step.height + 12, area.height)))
}

/// The room right of the strip, where its previews go.
func besideStrip(_ strip: CGRect, area: CGRect) -> CGRect {
    CGRect(x: strip.maxX + 8, y: area.minY, width: area.maxX - strip.maxX - 8, height: area.height)
}

/// The height of the middle of the strip's tile at `row`.
// shortcut: takes the strip as unscrolled, so a tile scrolled to counts as the bottom one; read the offset if long strips matter.
func tileMiddle(_ row: Int, strip: CGRect, tile: CGFloat) -> CGFloat {
    max(strip.maxY - (CGFloat(row) + 0.5) * tile, strip.minY + tile / 2)
}

/// Previews level with `middle`, kept within the room.
func previewFrame(_ size: CGSize, middle: CGFloat, room: CGRect) -> CGRect {
    return fit(CGRect(x: room.minX, y: middle - size.height / 2, width: size.width, height: size.height), into: room)
}

/// Moves and shrinks a frame into the area.
func fit(_ frame: CGRect, into area: CGRect) -> CGRect {
    let size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
    return CGRect(x: min(max(frame.minX, area.minX), area.maxX - size.width),
                  y: min(max(frame.minY, area.minY), area.maxY - size.height),
                  width: size.width, height: size.height)
}

private func showing(_ entry: AppWindows) -> Bool { entry.windows.contains { $0.here && !$0.minimized } }

/// The strip only runs the main screen. An unreadable frame counts as main.
func onMain(_ frame: CGRect?, screen: CGSize) -> Bool {
    frame.map { CGRect(origin: .zero, size: screen).contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? true
}

/// Whether a switch to an app is the main screen's: by its window in focus, else by any of them.
func arranges(focused: Bool?, windows: [Bool]) -> Bool { !windows.isEmpty && (focused ?? windows.contains(true)) }

/// Hiding takes every window of an app with it, so one with a window elsewhere stays.
func hides(windows: [Bool]) -> Bool { !windows.isEmpty && windows.allSatisfy { $0 } }

private func shown(_ entry: AppWindows) -> [Window] { entry.windows.filter { $0.here && !$0.minimized } }

private func onMain(_ window: Window) -> Bool {
    guard let main = NSScreen.screens.first else { return true }
    return onMain(frame(of: window.element), screen: main.frame.size)
}

private func switchesOnMain(_ entry: AppWindows) -> Bool {
    let axApp = AXUIElementCreateApplication(entry.id)
    AXUIElementSetMessagingTimeout(axApp, 0.3)
    let windows = shown(entry)
    let focused = attribute(axApp, kAXFocusedWindowAttribute).flatMap { element in windows.first { CFEqual($0.element, element) } }
    return arranges(focused: focused.map(onMain), windows: windows.map(onMain))
}

@MainActor private func unpictured(_ entry: AppWindows) -> Bool {
    entry.windows.contains { $0.here && !$0.minimized && lastPreview(of: $0.id) == nil }
}

/// Every app's list, which also lets closed windows' pictures go, for those who stay on one desktop and never open the grid.
@MainActor private func listEverything() async -> [AppWindows] {
    let all = await listWindowsInBackground()
    forgetPreviews(allBut: all)
    return all.compactMap { $0 }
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
    /// The apps on the stage, whose tile is outlined.
    let stage: Set<pid_t>
    let width: CGFloat
    let chosen: Chosen?
    /// An app, which of its windows, and whether to add it to the stage.
    let pick: (pid_t, Int, Bool) -> Void
    /// The pointer coming onto a tile, or leaving it.
    let hover: ([pid_t], Bool) -> Void
    /// A card being dragged: its app and window, true when it is let go, and the tile it is over then.
    let carry: (pid_t, Int, Bool, [pid_t]?) -> Void
    /// Called as the handle is dragged, and with true when it is let go.
    let resize: (Bool) -> Void
    /// The handle moved by VoiceOver, by this much.
    let widen: (CGFloat) -> Void
    /// Where each tile is, scrolled or not, to tell which one a card is dropped on.
    @State private var frames: [[pid_t]: CGRect] = [:]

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
                        .overlay { SelectionMark(id: window.id) }
                        .contentShape(Rectangle())
                        .padding(EdgeInsets(top: ahead, leading: back, bottom: back, trailing: ahead))
                }
                .buttonStyle(.plain)
                // beside the button's own, which must keep working; a drag let go off the card is no click
                .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { _ in carry(window.app, window.id, false, nil) }
                    .onEnded { drag in
                        carry(window.app, window.id, true, tiles.first { frames[$0.id]?.contains(drag.location) == true }?.id)
                    })
                .help(depth == 0 ? "\(window.name): click to switch, drag out or ⇧-click to add, ⌘-click to arrange\(tile.id.contains(where: stage.contains) ? "" : ", drag onto a card to group")" : "\(window.name): bring this window forward")
                .accessibilityLabel(depth > 0 ? "Switch to \(window.name), window \(depth + 1) in the stack"
                                    : "Switch to \(window.name)\(tile.id.contains(where: stage.contains) ? ", on screen" : "")\(tile.id.count > 1 ? ", in a group of \(tile.id.count)" : ""), windows: \(tile.windows.count)")
            }
        }
        .padding(8)
        .frame(width: width - handleWidth, height: tileHeight(width))
        .onHover { hover(tile.id, $0) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[tile.id] = $0 }
        .overlay {
            // thinner than the switcher's highlight and another colour, so the two are not mistaken
            if tile.id.contains(where: stage.contains) {
                RoundedRectangle(cornerRadius: 13).strokeBorder(Color.green, lineWidth: 2).padding(3)
                    .allowsHitTesting(false)
            }
        }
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

private struct PreviewCard: Identifiable {
    let window: Window
    var id: Int { window.id }
    var title: String { window.title }
    let app: NSRunningApplication
    let picture: CGImage?
}

private struct PreviewsView: View {
    let cards: [PreviewCard]
    /// The switcher's highlight; none when the pointer asked for them.
    let chosen: Int?
    let columns: Int
    /// An app, which of its windows, and whether to add it to the stage.
    let pick: (pid_t, Int, Bool) -> Void
    let hover: (Bool) -> Void

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(previewCard.width), spacing: 12), count: columns), spacing: 12) {
                    ForEach(cards) { shown in
                        Button { pick(shown.app.processIdentifier, shown.id, NSEvent.modifierFlags.contains(.shift)) } label: { card(shown).overlay { SelectionMark(id: shown.id) } }
                            .buttonStyle(.plain)
                            .snapDrag(shown.window, app: shown.app)
                            .help("Drag into a layout, click to switch, ⇧-click to add, ⌘-click to arrange")
                            .accessibilityLabel(shown.title)
                            .accessibilityAddTraits(shown.id == chosen ? .isSelected : [])
                    }
                }
                .padding(12)
            }
            .onAppear { if let chosen { scroller.scrollTo(chosen) } }
            .onChange(of: chosen) { _, chosen in if let chosen { scroller.scrollTo(chosen) } }
        }
        .background(Color(white: 0.11).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.3)).allowsHitTesting(false))
        .onHover(perform: hover)
    }

    private func card(_ card: PreviewCard) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                AppImage(app: card.app, size: 18)
                Text(card.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.overlay {
                if let picture = card.picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    AppImage(app: card.app, size: 56)
                }
            }
        }
        .padding(8)
        .frame(width: previewCard.width, height: previewCard.height)
        .background(card.id == chosen ? pickBlue : Color(white: 0.2), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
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
    private var used: [pid_t] = []
    /// The apps the strip hid, which it owes back; one hidden with ⌘H while it is on stays hidden.
    // shortcut: an app hidden before the strip started is shown to be pictured and then hidden here, so it counts too; remember those apart if people mind.
    private var hidByStrip: Set<pid_t> = []
    /// The app picked in the strip, which counts even if it is the Finder.
    private var picked: pid_t?
    /// Apps found hidden have still to be shown once, to be pictured.
    private var unseen = true
    /// Each app's window that was last in front, which leads its stack.
    private var lead: [pid_t: Int] = [:]
    private var working: Task<Void, Never>?
    private var pointer: Any?
    private var pointerWas: CGPoint?
    /// The strip is out because the pointer went off to a monitor on the left.
    private var strayed = false
    /// While ⌥ is held after ⌥Tab or ⌥`: the tiles and their windows as they were, and the highlight among them.
    private var switching: (choices: [Choice], tile: Int, window: Int)?
    private lazy var notice: NSPanel = {
        let notice = DockPreviews.floating("Dockmission Stage notice")
        notice.ignoresMouseEvents = true
        notice.hasShadow = false
        return notice
    }()
    private var noticing: Task<Void, Never>?
    /// The switcher was started by ⌥`, which only moves windows: no cards come out for it unless ⌥Tab joins in.
    private var quiet = false
    private var releases: [Any] = []
    private lazy var switchKeys: [(HotKey, Shortcut)] = [
        (HotKey(id: 3) { [weak self] in self?.switchApps(by: -1) }, .switchBack),
        (HotKey(id: 5) { [weak self] in self?.endSwitch(add: true) }, .switchGroup),
        (HotKey(id: 6) { [weak self] in self?.cancelSwitch() }, .switchCancel),
    ]
    /// Waiting to show the previews, then fetching their pictures; nil while there are none.
    private var previewing: Task<Void, Never>?
    private lazy var previews = DockPreviews.floating("Dockmission Stage window previews")
    private var previewHost: FirstClickView?
    /// The tile the pointer asked to see, and the pointer's height when it did.
    private var hovered: (apps: [pid_t], y: CGFloat)?
    /// The tile the pointer is on.
    private var pointed: [pid_t]?
    /// Waiting to change to the tile under the pointer, or to close what it showed.
    private var hovering: Task<Void, Never>?
    /// Brought out by a swipe: the pointer is elsewhere, so it stays until the pointer reaches it or time is up.
    private var held: Task<Void, Never>?
    /// There is something for the panel to show.
    private var filled = false
    var reservedWidth: CGFloat { Prefs.stage && Prefs.stripKept && filled ? width : 0 }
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

    func refreshPictures() {
        cancelSwitch()
        host = nil
        panel.contentView = nil
        stopHovering()
        stopPreviews()
        guard Prefs.stage else { return }
        working?.cancel()
        let excluded = listed.filter { WindowPrefs.excluded($0.app) || outsideDisplayRules($0.windows) }
        for entry in excluded {
            if hidByStrip.remove(entry.id) != nil { entry.app.unhide() }
            stage.remove(entry.id)
        }
        listed.removeAll { entry in excluded.contains { $0.id == entry.id } }
        render()
    }

    func switchedOff() {
        cancelSwitch()
        working?.cancel()
        stage = []
        groups = []
        unseen = true
        if let pointer { NSEvent.removeMonitor(pointer) }
        pointer = nil
        filled = false
        // switched on again, it must start from a full read
        listed = []
        hide()
        for app in NSWorkspace.shared.runningApplications where hidByStrip.contains(app.processIdentifier) { app.unhide() }
        hidByStrip = []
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
        let point = NSEvent.mouseLocation, was = pointerWas
        pointerWas = point
        guard switching == nil, !Prefs.stripKept, filled, let screen = NSScreen.screens.first else { return }
        if let was, leftOffEdge(from: was, to: point, screen: screen.frame) {
            reveal()
            strayed = true
            return
        }
        // gone well into the other monitor: it was not the strip that was wanted
        if strayed && point.x < screen.frame.minX - 80 { return hide() }
        let show = stripShows(panel.isVisible, pointer: point, screen: screen.frame, strip: panel.frame,
                              previews: previews.isVisible ? previews.frame : nil)
        if let held {
            if !show { return }
            held.cancel()
            self.held = nil
            strayed = false
        }
        if show == panel.isVisible { return }
        if show { return appear() }
        stopHovering()
        panel.orderOut(nil)
    }

    func reveal() {
        guard switching == nil, Prefs.stage, !Prefs.stripKept, filled else { return }
        held?.cancel()
        strayed = false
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
        stopHovering()
        held?.cancel()
        held = nil
        strayed = false
        panel.orderOut(nil)
    }

    private func arrange(_ front: NSRunningApplication) async {
        let began = Date()
        let pid = front.processIdentifier
        // at first everything; after that the apps this switch is about, so a slow one elsewhere is not waited for
        let first = listed.isEmpty
        var apps: [AppWindows]
        if first {
            apps = await listEverything()
        } else {
            let about = stage.union(nextStage(stage, front: pid, groups: groups))
            apps = updated(listed, with: await listInBackground(about), read: about).filter { !$0.app.isTerminated }
        }
        if Task.isCancelled { return }
        let asked = picked == pid
        picked = nil
        let running = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        stage.formIntersection(running)
        groups = groups.map { $0.intersection(running) }.filter { $0.count > 1 }
        // a click on the desktop brings the Finder forward, and clearing the stage for that would leave it empty
        let desktop = front.bundleIdentifier == "com.apple.finder" && !asked
        // nor is an app with no window a stage
        let arranging = !desktop && apps.contains { $0.id == pid && switchesOnMain($0) }
        if arranging {
            let before = stage
            stage = nextStage(stage, front: pid, groups: groups)
            // back on screen, it is no longer owed: hiding it again would be the user's doing
            hidByStrip.subtract(stage)
            groups = regrouped(groups, stage: stage)
            // before anything is waited for: a switch that cuts this short would leave them hidden for good
            if stage != before { bringBack(apps, front: pid) }
            used = [pid] + used.filter { $0 != pid }
            // once, as the strip starts: an app already hidden cannot be pictured, so it is shown for a moment and
            // leaves with the others below
            if unseen && !WindowPrefs.privacy && CGPreflightScreenCaptureAccess() {
                let found = apps.filter { !stage.contains($0.id) && $0.app.isHidden && hides(windows: shown($0).map(onMain)) && unpictured($0) }
                if !found.isEmpty {
                    found.forEach { $0.app.unhide() }
                    // time to draw their windows
                    try? await Task.sleep(for: .milliseconds(600))
                    // a switch during the wait leaves them to the next arrangement, which does this over
                    if Task.isCancelled { return }
                    log("stage: showed \(found.count) hidden apps to picture them")
                }
                unseen = false
            }
            await sendAway(apps, before: before, since: began)
            if Task.isCancelled { return }
        }
        present(apps)
        if Prefs.stripKept { makeRoom() }
        // the stage has a card too; staying on screen, it can be pictured after the switch
        let blank = apps.filter { stage.contains($0.id) && unpictured($0) }
        if !blank.isEmpty, let content = await windowsToCapture() {
            for entry in blank { await rememberPreviews(of: entry, from: content) }
            if Task.isCancelled { return }
            render()
        }
        if !first {
            apps = await listEverything()
            if Task.isCancelled { return }
            // those the quick read knew nothing of, such as apps on a desktop just come to
            if arranging { await sendAway(apps, before: [], since: began) }
            if Task.isCancelled { return }
            present(apps)
            if Prefs.stripKept { makeRoom() }
        }
    }

    /// Hides the apps off the stage; `before` is the stage they may be leaving.
    private func sendAway(_ apps: [AppWindows], before: Set<pid_t>, since began: Date) async {
        let leaving = apps.filter { !stage.contains($0.id) && !$0.app.isHidden && hides(windows: shown($0).map(onMain)) }
        if leaving.isEmpty { return }
        // a hidden app's windows cannot be captured, so those leaving the stage, or never pictured, are taken
        // now; waiting for new pictures of the others would only slow the switch
        let blank = leaving.filter { before.contains($0.id) || unpictured($0) }
        if !blank.isEmpty, let content = await windowsToCapture() {
            for entry in blank { await rememberPreviews(of: entry, from: content) }
        }
        if Task.isCancelled { return }
        for entry in leaving {
            noteLead(entry)
            entry.app.hide()
            hidByStrip.insert(entry.id)
        }
        log("stage: hid \(leaving.count) apps in \(Int(Date().timeIntervalSince(began) * 1000)) ms, \(blank.count) pictured first")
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
        // while switching it shows what the switcher goes through
        let shown = quiet ? nil : switching
        let units = shown?.choices.map(\.apps)
            // what is on screen was used last, so it comes first, as in the switcher
            ?? stripUnits(recentFirst(used, listed: listed.map(\.id)), groups: groups)
        let marked = shown.map { (unit: $0.choices[$0.tile], window: $0.window) }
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
        let view = AnyView(StripView(tiles: tiles, stage: stage, width: width, chosen: chosen,
                                     pick: { [weak self] pid, window, add in self?.clickCard(pid, window: window, add: add) },
                                     hover: { [weak self] apps, inside in self?.hover(apps, inside) },
                                     carry: { [weak self] pid, window, done, onto in self?.carried(pid, window: window, done: done, onto: onto) },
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
        let span = stripSpan(tiles.count, tile: tileHeight(width), area: area)
        panel.setFrame(CGRect(x: area.minX, y: span.y, width: width, height: span.height), display: true)
        if Prefs.stripKept { appear() }
    }

    private func dragged(done: Bool) {
        stopHovering()
        resize(to: NSEvent.mouseLocation.x - panel.frame.minX + 6, done: done)
    }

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
        let top = topLeft(area, primaryHeight: screen.frame.height)
        let column = CGRect(x: top.minX, y: top.minY, width: width, height: top.height)
        let free = CGRect(x: column.maxX, y: top.minY, width: top.width - width, height: top.height)
        for entry in listed where stage.contains(entry.id) {
            for window in entry.windows where window.here && !window.minimized {
                // only what is under the strip: a window on another monitor stays there
                guard let place = frame(of: window.element), place.intersects(column) else { continue }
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
            quiet = false
            // the wait starts over on the new tile
            stopPreviews()
            render()
            appear()
            return showPreviews()
        }
        // an empty strip still switches, within a group
        guard Prefs.stage else { return }
        startSwitch(windows: false) { choices, onStage in tabTarget(count: choices.count, onStage: onStage).map { ($0, 0) } }
    }

    /// ⌥` was pressed: the highlighted tile's next window, or else the next of those on stage, with no cards. With
    /// no other window on stage it only says so: apps are ⌥Tab's.
    func switchWindows() {
        if var now = switching {
            now.window = wrapped(now.window, by: 1, count: now.choices[now.tile].windows.count)
            switching = now
            raiseChosen()
            if quiet { return }
            // the strip shows them too, once it is out
            if previews.isVisible { render() }
            return showPreviews()
        }
        guard Prefs.stage else { return }
        // like ⌘`, it passes over minimized windows
        startSwitch(windows: true) { choices, onStage in
            guard onStage else {
                log("switcher: windows, the app in front is not on stage")
                tell("No window to go round here · ⌥Tab switches apps")
                return nil
            }
            let open = Set(listed.flatMap(\.windows).filter { !$0.minimized }.map(\.id))
            choices[0].windows = choices[0].windows.filter { open.contains($0.id) }.sorted { $0.id < $1.id }
            let front = NSWorkspace.shared.frontmostApplication
            log("switcher: windows, \(front?.localizedName ?? "?") in front, \(choices[0].windows.count) to go round")
            let to = windowAfter(front.flatMap { lead[$0.processIdentifier] }, in: choices[0].windows.map(\.id))
            if to == nil { tell("\(front?.localizedName ?? "This app") has no other window · ⌥Tab switches apps") }
            return to.map { (0, $0) }
        }
    }

    /// A few words low on the main screen, gone by themselves, and spoken by VoiceOver.
    private func tell(_ text: String) {
        guard let area = NSScreen.screens.first?.visibleFrame else { return }
        let view = NSHostingView(rootView: Text(text).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 11).background(Color(white: 0.11).opacity(0.96), in: Capsule())
            .fixedSize())
        let size = view.fittingSize
        notice.contentView = view
        notice.setFrame(CGRect(x: area.midX - size.width / 2, y: area.minY + 90, width: size.width, height: size.height), display: true)
        notice.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        noticing?.cancel()
        noticing = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { notice.orderOut(nil) }
        }
    }

    /// Brings the highlighted window forward while ⌥ is still held. Only on stage: another app would change the stage
    /// under the switcher. Nor a minimized one, which passing over must not open.
    private func raiseChosen() {
        guard let now = switching else { return }
        let chosen = now.choices[now.tile].windows[now.window]
        guard stage.contains(chosen.pid), let entry = listed.first(where: { $0.id == chosen.pid }),
              let window = entry.windows.first(where: { $0.id == chosen.id && $0.here && !$0.minimized }) else { return }
        lead[chosen.pid] = chosen.id
        switchTo(window, of: entry.app)
    }

    /// The tile to preview: the switcher's highlight, or else the one under the pointer.
    private func previewed() -> (choice: Choice, chosen: Int?, middle: CGFloat)? {
        if let now = switching {
            let choice = now.choices[now.tile]
            return (choice, choice.windows[now.window].id, tileMiddle(now.tile, strip: panel.frame, tile: tileHeight(width)))
        }
        return hovered.map { ((apps: $0.apps, windows: windowsOf($0.apps)), nil, $0.y) }
    }

    /// Shown once the highlight, or the pointer, has stayed on a tile a moment. One window needs none: its card shows it.
    private func showPreviews() {
        if previewing != nil { return drawPreviews() }
        guard let choice = previewed()?.choice, choice.windows.count > 1 else { return }
        // longer for the pointer, which passes over cards on its way elsewhere
        let wait = switching == nil ? Int(WindowPrefs.delay("stripDelay", 0.3) * 1000) : 150
        previewing = Task {
            // a quick tap, or a highlight on its way past, is gone before this
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled else { return }
            // brings the strip out after ⌥`, for the previews to sit beside the highlighted card
            if switching != nil {
                render()
                appear()
            }
            drawPreviews()
            previews.orderFrontRegardless()
            guard let content = await windowsToCapture() else { return }
            for entry in listed where choice.apps.contains(entry.id) && !Task.isCancelled {
                await rememberPreviews(of: entry, from: content) { [weak self] _, _ in self?.drawPreviews() }
            }
        }
    }

    private func drawPreviews() {
        guard previewing != nil, let shown = previewed(), let area = NSScreen.screens.first?.visibleFrame else { return }
        let cards = shown.choice.windows.compactMap { place -> PreviewCard? in
            guard let entry = listed.first(where: { $0.id == place.pid }),
                  let window = entry.windows.first(where: { $0.id == place.id }) else { return nil }
            return PreviewCard(window: window, app: entry.app, picture: lastPreview(of: window.id))
        }
        let room = besideStrip(panel.frame, area: area)
        let layout = previewLayout(cards.count, area: room.size)
        let view = AnyView(PreviewsView(cards: cards, chosen: shown.chosen, columns: layout.columns,
                                        pick: { [weak self] pid, window, add in self?.pickPreview(pid, window: window, add: add) },
                                        hover: { [weak self] inside in self?.stayOnPreviews(inside) }))
        // the same view is kept, or a picture arriving mid-click would lose the click
        if let previewHost {
            previewHost.rootView = view
        } else {
            let host = FirstClickView(rootView: view)
            // or the cards' own size would resize the panel
            host.sizingOptions = []
            previewHost = host
            previews.contentView = host
        }
        previews.setFrame(previewFrame(layout.size, middle: shown.middle, room: room), display: true)
    }

    private func stopPreviews() {
        guard let task = previewing else { return }
        task.cancel()
        previewing = nil
        previews.orderOut(nil)
        previews.contentView = nil
        previewHost = nil
    }

    /// The pointer came onto a strip tile or left it. The switcher's keys decide while it is up.
    private func hover(_ apps: [pid_t], _ inside: Bool) {
        guard switching == nil else { return }
        if !inside {
            // the next tile may have reported the pointer before this one reported it gone
            guard pointed == apps else { return }
            pointed = nil
            // nothing up yet: a pointer that has left is not to be shown anything
            return previews.isVisible ? closeHoverSoon() : stopHovering()
        }
        pointed = apps
        hovering?.cancel()
        hovering = nil
        // back on the same tile, its previews stay as they are
        if hovered?.apps == apps, previewing != nil { return }
        let y = NSEvent.mouseLocation.y
        let show = { [weak self] in
            guard let self else { return }
            stopPreviews()
            hovered = (apps, y)
            showPreviews()
        }
        if !previews.isVisible { return show() }
        // others are up: they stay while the pointer may only be crossing this tile on its way to them
        hovering = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { show() }
        }
    }

    private func stayOnPreviews(_ inside: Bool) {
        guard switching == nil else { return }
        if !inside { return closeHoverSoon() }
        hovering?.cancel()
        hovering = nil
    }

    /// Not at once: there is a gap to cross between the strip and its previews.
    private func closeHoverSoon() {
        hovering?.cancel()
        hovering = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            stopHovering()
            pointerMoved()
        }
    }

    private func stopHovering() {
        hovering?.cancel()
        hovering = nil
        guard hovered != nil else { return }
        hovered = nil
        stopPreviews()
    }

    func makeStageUndo() -> () -> Void {
        let previous = stage, saved = groups, hidden = hidByStrip
        let front = NSWorkspace.shared.frontmostApplication
        return { [weak self] in
            guard let self, Prefs.stage else { return }
            self.working?.cancel()
            self.groups = saved
            self.stage = previous
            for app in NSWorkspace.shared.runningApplications where self.hidByStrip.subtracting(hidden).contains(app.processIdentifier) {
                app.unhide()
            }
            self.hidByStrip = hidden
            let active = self.listed.first { previous.contains($0.id) }?.app ?? front
            active?.activate()
            self.activated(active)
        }
    }

    func stageTogether(_ apps: Set<pid_t>, front: NSRunningApplication) {
        guard Prefs.stage else { return }
        stage = apps
        groups = regrouped(groups, stage: stage)
        picked = front.processIdentifier
        activated(front)
    }

    private func clickCard(_ pid: pid_t, window: Int, add: Bool) {
        guard NSEvent.modifierFlags.contains(.command) else { return pick(pid, window: window, add: add) }
        selectCard(pid, window: window)
    }

    private func selectCard(_ pid: pid_t, window id: Int) {
        guard let entry = listed.first(where: { $0.id == pid }),
              let window = entry.windows.first(where: { $0.id == id }) else { return }
        PanelPicker.shared.toggle(window, app: entry.app)
    }

    private func pickPreview(_ pid: pid_t, window: Int, add: Bool) {
        if NSEvent.modifierFlags.contains(.command) { return selectCard(pid, window: window) }
        // after the click is done: stopping the previews frees the view that took it
        DispatchQueue.main.async { [weak self] in
            self?.cancelSwitch()
            self?.pick(pid, window: window, add: add)
        }
    }

    /// `start` picks the first highlight, told whether the first tile is the one in front.
    private func startSwitch(windows: Bool, _ start: (inout [Choice], Bool) -> (Int, Int)?) {
        // asked again: a window opened since the last switch of app must be among them
        // shortcut: asked on the main thread, 0.3 s at most for an app that hangs
        listed = listed.map { stage.contains($0.id) ? listWindows(of: $0.app, patient: false) ?? $0 : $0 }
        // grouped apps stay on screen, so their front window has not been noted on leaving
        listed.filter { stage.contains($0.id) }.forEach(noteLead)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var choices: [Choice] = stripUnits(recentFirst(used, listed: listed.map(\.id)), groups: groups)
            .map { (apps: $0, windows: windowsOf($0)) }.filter { !$0.windows.isEmpty }
        guard let first = choices.first, let (tile, window) = start(&choices, front.map(first.apps.contains) ?? false) else { return }
        // the pointer's previews make way for the switcher's
        stopHovering()
        switching = (choices, tile, window)
        held?.cancel()
        held = nil
        quiet = windows
        if !quiet {
            render()
            appear()
            showPreviews()
        }
        // taken only now, so other apps keep these keys the rest of the time
        for (key, shortcut) in switchKeys where !key.register(shortcut) { log("switcher: \(shortcut.title) refused") }
        let released: (NSEvent) -> Void = { [weak self] event in
            if !event.modifierFlags.contains(.option) { MainActor.assumeIsolated { self?.endSwitch(add: false) } }
        }
        releases = [NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: released),
                    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { released($0); return $0 }].compactMap { $0 }
        // ⌥` switches on the tap itself
        if windows { raiseChosen() }
        // a quick tap may have let ⌥ go before anything watched for it
        if !NSEvent.modifierFlags.contains(.option) { endSwitch(add: false) }
    }

    /// ⌥ let go switches to the highlight; ⌥Space adds it to the stage instead.
    private func endSwitch(add: Bool) {
        guard let now = switching else { return }
        cancelSwitch()
        let window = now.choices[now.tile].windows[now.window]
        log("switcher: \(add ? "group" : "switch")")
        // ⌥` has switched already, and doing it again would undo a click made since
        if quiet && !add { return }
        pick(window.pid, window: window.id, add: add)
    }

    func cancelSwitch() {
        // the grid opening must not be left under previews the pointer asked for
        stopHovering()
        guard switching != nil else { return }
        switching = nil
        for (key, _) in switchKeys { key.unregister() }
        releases.forEach(NSEvent.removeMonitor)
        releases = []
        stopPreviews()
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

    /// Letting go on another card groups the app with it. Right of the strip, or on another monitor, puts it beside the
    /// stage, its window where it was dropped.
    private func carried(_ pid: pid_t, window id: Int, done: Bool, onto: [pid_t]?) {
        // or a strip brought out by a swipe would go away mid-drag
        held?.cancel()
        held = nil
        // nor may previews cover where the card is to be dropped
        stopHovering()
        let point = NSEvent.mouseLocation
        if let entry = listed.first(where: { $0.id == pid }),
           let window = entry.windows.first(where: { $0.id == id }) {
            if !done {
                SnapPicker.shared.begin(window, app: entry.app, strip: true)
            } else if SnapPicker.shared.finish(PanelChoice(window: window, app: entry.app)) {
                ghost.orderOut(nil)
                return
            }
        }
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
        // within the panel: a tile scrolled out of sight has its frame above or below it
        if switching == nil, panel.frame.contains(point), let onto {
            switch cardDrop(pid, onto: onto, stage: stage) {
            case .nothing: return
            case .beside: return pick(pid, window: id, add: true)
            case .group: break
            }
            groups = regrouped(groups, stage: Set(onto).union([pid]))
            log("stage: grouped \(onto.count + 1) in the strip")
            return render()
        }
        if point.x > panel.frame.maxX || NSScreen.screens.dropFirst().contains(where: { $0.frame.contains(point) }) {
            pick(pid, window: id, add: true, at: point)
        }
    }

    private func pick(_ pid: pid_t, window id: Int, add: Bool, at drop: CGPoint? = nil) {
        guard let entry = listed.first(where: { $0.id == pid }),
              let window = entry.windows.first(where: { $0.id == id && $0.here }) else { return }
        lead[pid] = id
        stopHovering()
        if add {
            stage.insert(pid)
            // saved here: another switch can cut `arrange` short before it gets to it
            groups = regrouped(groups, stage: stage)
        }
        picked = pid
        if !Prefs.stripKept { hide() }
        switchTo(window, of: entry.app)
        if let drop, let primary = NSScreen.screens.first, let place = frame(of: window.element) {
            let screen = NSScreen.screens.first { $0.frame.contains(drop) } ?? primary
            let area = topLeft(screen.visibleFrame, primaryHeight: primary.frame.height)
            let at = CGPoint(x: drop.x, y: primary.frame.height - drop.y)
            let code = setFrame(dropped(place.size, at: at, into: area), of: window)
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
