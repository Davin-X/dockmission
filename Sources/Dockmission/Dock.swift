import AppKit
import ApplicationServices
import SwiftUI

/// A click works at once, although the panel never becomes the active window.
final class FirstClickView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A window that did not close is brought forward only if the user has not moved on to something else of ours.
func mayBringForward(_ app: pid_t, showing: pid_t?, gridUp: Bool) -> Bool { !gridUp && (showing == nil || showing == app) }

/// Pointing at an app in the Dock shows its window cards above the icon. The Dock reports the icon under the
/// pointer as its list's selected item.
@MainActor final class DockPreviews {
    private let busy: () -> Bool
    private var dockID: pid_t?
    private var observer: AXObserver?
    private var list: AXUIElement?
    private var hovered: AXUIElement?
    private var pending: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var clicks: Any?
    private var heard = false
    /// What the panel shows now; nil while it is closed or fading out.
    private var shown: (model: GridModel, entry: AppWindows, icon: CGRect, zone: CGRect)?
    private var cards: [Int: CGRect] = [:]
    /// The icon the labelled cards stand on, as Accessibility gives it, and their view for a label that far along; nil without a label.
    private var standing: (spot: CGRect, view: (CGFloat) -> AnyView)?
    private var pointed: Int?
    /// Set by clicking "+ more": the scrolling list of every window, until the cards close.
    private var expanded = false
    private var cardHeard = false
    private var peeking: Task<Void, Never>?
    private var enlarged: CardRest?
    private lazy var panel = Self.floating("Dockmission Dock previews")
    /// The large view of one window. Clicks pass through it.
    private lazy var peek: NSPanel = {
        let peek = Self.floating("Dockmission Dock large preview")
        peek.ignoresMouseEvents = true
        return peek
    }()

    static func floating(_ title: String) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = title
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }

    /// `busy` is true while the full grid is up, which these must not cover.
    init(busy: @escaping () -> Bool) { self.busy = busy }

    func attach() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              dock.processIdentifier != dockID else { return }
        let element = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.3)
        let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        guard let list = children.first(where: { attribute($0, kAXRoleAttribute) as? String == kAXListRole }) else {
            return log("dock: no icon list found")
        }
        AXUIElementSetMessagingTimeout(list, 0.3)
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, me in
            guard let me else { return }
            MainActor.assumeIsolated { Unmanaged<DockPreviews>.fromOpaque(me).takeUnretainedValue().selectionChanged() }
        }
        guard AXObserverCreate(dock.processIdentifier, callback, &created) == .success, let created else {
            return log("dock: could not create an observer")
        }
        let error = AXObserverAddNotification(created, list, kAXSelectedChildrenChangedNotification as CFString,
                                              Unmanaged.passUnretained(self).toOpaque())
        guard error == .success else { return log("dock: could not watch, AX error \(error.rawValue)") }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = created
        self.list = list
        dockID = dock.processIdentifier
        let items = attribute(list, kAXChildrenAttribute) as? [AXUIElement] ?? []
        items.forEach(limitWait)
        let apps = items.filter(isApp)
        log("dock: watching, \(apps.count) app icons, \(apps.filter { running($0) != nil }.count) matched to running apps")
    }

    /// A timeout set on the Dock does not carry to its icons, and waiting on one would freeze us.
    private func limitWait(_ item: AXUIElement) { AXUIElementSetMessagingTimeout(item, 0.3) }

    private func isApp(_ item: AXUIElement) -> Bool { attribute(item, kAXSubroleAttribute) as? String == "AXApplicationDockItem" }

    private var selected: AXUIElement? {
        list.flatMap { (attribute($0, kAXSelectedChildrenAttribute) as? [AXUIElement])?.first }
    }

    private func running(_ item: AXUIElement) -> NSRunningApplication? {
        guard let url = attribute(item, kAXURLAttribute) as? URL else { return nil }
        let path = url.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
    }

    /// The screen the pointer is on is where the Dock is showing. `ax` is that screen as Accessibility gives it.
    private func dockSite() -> (screen: CGRect, ax: CGRect, edge: DockEdge)? {
        guard let primary = NSScreen.screens.first, let list, let strip = frame(of: list) else { return nil }
        let screen = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary).frame
        let ax = CGRect(x: screen.minX, y: primary.frame.height - screen.maxY, width: screen.width, height: screen.height)
        return (screen, ax, dockEdge(strip: strip, screen: ax))
    }

    private func selectionChanged() {
        pending?.cancel()
        guard Prefs.dockCards else { return }
        // over the cards, whatever the Dock says is not meant to replace them
        if shown != nil && isOverCards(NSEvent.mouseLocation, panel: panel.frame, labelled: standing != nil) { return }
        // nothing selected means the pointer left the Dock, perhaps for the cards: where it is decides
        guard let item = selected else { return }
        limitWait(item)
        if !heard {
            heard = true
            log("dock: hover reported")
        }
        if let hovered, CFEqual(hovered, item), shown != nil { return }
        // the first wait lets a hidden Dock finish sliding in; the shorter one only stops icons passed over
        let wait = shown == nil ? WindowPrefs.delay("dockDelay", 0.25) : min(0.12, WindowPrefs.delay("dockDelay", 0.25))
        pending = Task { [weak self] in
            var from = NSEvent.mouseLocation
            while true {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                guard shown != nil else { break }
                let at = NSEvent.mouseLocation, labelled = standing != nil
                // arrived on the cards, though the Dock may still name the icon crossed last
                if isOverCards(at, panel: panel.frame, labelled: labelled) { return }
                // on the way there the icons crossed do not take over; resting or turning away lets them
                if !isNearingCards(from: from, to: at, panel: panel.frame, labelled: labelled) { break }
                from = at
            }
            await self?.show(item)
        }
    }

    /// Resting on an icon with nothing to show closes open cards, which belong to the app the pointer has left.
    private func show(_ item: AXUIElement) async {
        // cards placed from a Dock that is still hidden would land on top of it
        var spot = frame(of: item)
        for _ in 0..<12 {
            guard let at = spot, let site = dockSite(), !hasSlidIn(at, on: site.ax) else { break }
            try? await Task.sleep(for: .seconds(0.05))
            if Task.isCancelled { return }
            spot = frame(of: item)
        }
        guard !busy() else { return }
        guard let current = selected, CFEqual(current, item) else { return log("dock: pointer moved on") }
        guard isApp(item) else { return leave("not an app icon") }
        guard let site = dockSite() else { return log("dock: no Dock position") }
        guard let app = running(item) else { return leave("icon matches no running app") }
        guard app.processIdentifier != getpid(), let spot else { return log("dock: no icon position") }
        guard hasSlidIn(spot, on: site.ax) else { return log("dock: icon still off screen \(spot.integral)") }
        // a frozen app must not freeze us; its remembered windows still show
        guard let entry = listWindows(of: app, patient: false), !entry.windows.isEmpty
        else { return leave("no windows seen for \(app.localizedName ?? "?")") }
        hovered = item
        present(entry, icon: spot, keeping: nil)
    }

    private func leave(_ why: String) {
        log("dock: \(why)")
        hide(why)
    }

    /// Draws the cards, or redraws them in place. An open panel glides to its new place instead of blinking.
    private func present(_ entry: AppWindows, icon spot: CGRect, keeping old: CGRect?) {
        guard let site = dockSite(), let main = NSScreen.screens.first else { return }
        stopWatching()
        let model = GridModel(trusted: true, apps: [entry]) { [weak self] in self?.hide("card picked") }
        let columns = dockColumns(entry.windows.count, width: site.screen.width)
        let count = entry.windows.count
        // past 14 windows the last card of the hand reads "+ more", and opens the full list
        let capped = count > dockHandMost && !expanded
        let hand = count <= dockHandMost || capped ? dockHand(count: capped ? dockHandMost : count, screenWidth: site.screen.width) : nil
        // shortcut: the label points down only, so cards beside a side Dock have none; draw a sideways one if asked for
        let labelled = hand != nil && site.edge == .bottom
        var size = hand?.size ?? dockPanelSize(count: count, columns: columns)
        if labelled { size.height += dockLabelRoom }
        // the label reaches down to the icon, over the Dock's own name tag
        let place = dockPanelFrame(item: spot, size: size, mainHeight: main.frame.height, screen: site.screen,
                                   edge: site.edge, gap: labelled ? dockLabelGap : 12)
        let id = UUID()
        let width = place.panel.width
        let view: (CGFloat) -> AnyView = { [weak self] at in
            AnyView(DockCards(model: model, entry: entry, columns: columns, hand: hand?.spots, more: capped ? count - (dockHandMost - 1) : 0,
                                     label: labelled ? (at: at, width: width) : nil,
                                     expand: { [weak self] in
                                         guard let self, let now = shown else { return }
                                         expanded = true
                                         present(now.entry, icon: now.icon, keeping: now.zone)
                                     },
                                     close: { [weak self] in self?.close($0) },
                                     minimise: { [weak self] in self?.minimise($0) },
                                     placed: { [weak self] in self?.cards[$0] = $1 }).id(id))
        }
        standing = labelled ? (spot, view) : nil
        if old == nil { log("dock: showing \(entry.name), \(entry.windows.count) windows, icon \(place.icon.integral), cards \(place.panel.integral)") }
        cards = [:]
        if let host = panel.contentView as? FirstClickView {
            host.rootView = view(place.icon.midX - place.panel.minX)
        } else {
            let host = FirstClickView(rootView: view(place.icon.midX - place.panel.minX))
            // the panel's size is ours to set, and to animate
            host.sizingOptions = []
            panel.contentView = host
        }
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.setFrame(place.panel.offsetBy(dx: 0, dy: -8), display: true)
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
            panel.animator().alphaValue = 1
            panel.animator().setFrame(place.panel, display: true)
        }
        // after closing a card the panel shrinks, perhaps from under the pointer, so the old room still counts
        var zone = hoverZone(icon: place.icon, cards: place.panel)
        if let old { zone = zone.union(old) }
        shown = (model, entry, spot, zone)
        model.loadPreviews(of: entry)
        keepWhilePointed(zone, panelFrame: place.panel)
    }

    private func close(_ window: Window) {
        guard let app = shown?.entry.app else { return }
        log("dock: close \(app.localizedName ?? "?") window \(window.id): code \(closeWindow(window).rawValue)")
        after(window) { [weak self] still in
            // still there: most likely the app is asking about unsaved work, so bring that question into view
            if let still {
                self?.hide("window did not close")
                switchTo(still, of: app)
            }
        }
    }

    private func minimise(_ window: Window) {
        guard let app = shown?.entry.app else { return }
        log("dock: minimise \(app.localizedName ?? "?") window \(window.id): code \(minimiseWindow(window).rawValue)")
        after(window) { _ in }
    }

    /// Gives the app a moment, then redraws the cards from what it now lists.
    private func after(_ window: Window, then check: @escaping @MainActor (Window?) -> Void) {
        guard let app = shown?.entry.app else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            let entry = app.isTerminated ? nil : listWindows(of: app)
            if let self, let now = shown, now.entry.id == app.processIdentifier {
                if let entry, !entry.windows.isEmpty { present(entry, icon: now.icon, keeping: now.zone) }
                else { hide("no windows left") }
            }
            guard let self, mayBringForward(app.processIdentifier, showing: shown?.entry.id, gridUp: busy()) else { return }
            check(entry?.unread == true ? nil : entry?.windows.first { $0.id == window.id && $0.here })
        }
    }

    /// The position is checked, because no mouse events reach us from both the Dock and our own panel. Cards are
    /// found the same way, as hover events cannot be counted on while another app is active.
    private func keepWhilePointed(_ zone: CGRect, panelFrame: CGRect) {
        // a click elsewhere, the Dock icon included, is meant for something else
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide("click elsewhere") }
        }
        watching = Task { [weak self] in
            var outside = 0
            var zone = zone, panelFrame = panelFrame
            var last: CGRect?
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.1))
                if Task.isCancelled { return }
                if let moved = self?.settle(panelFrame, last: &last) {
                    panelFrame = moved.panel
                    zone = zone.union(moved.zone)
                }
                let at = NSEvent.mouseLocation
                outside = zone.contains(at) ? 0 : outside + 1
                if outside == 3 { self?.hide("pointer at \(Int(at.x)),\(Int(at.y)) left \(zone.integral)") }
                // card places count down from the panel's top
                let inPanel = CGPoint(x: at.x - panelFrame.minX, y: panelFrame.maxY - at.y)
                // cards overlap: the one already pointed at keeps it, else the one on top
                let under = self?.cards.filter { $0.value.contains(inPanel) }.keys
                let seat = under.flatMap { $0.contains(self?.pointed ?? -1) ? self?.pointed : $0.max() }
                self?.point(at: panelFrame.contains(at) ? seat : nil,
                            panelFrame: panelFrame)
            }
        }
    }

    /// The Dock shrinks the icon once the pointer leaves it, and grows it again on return: labelled cards follow it
    /// down and up. Nil when they stay where they are.
    private func settle(_ panelFrame: CGRect, last: inout CGRect?) -> (panel: CGRect, zone: CGRect)? {
        guard let standing, let hovered, let now = shown, let spot = frame(of: hovered),
              let site = dockSite(), let main = NSScreen.screens.first else { return nil }
        defer { last = spot }
        // only a frame that has stopped changing, so the cards move once rather than chase the Dock's animation;
        // a Dock sliding out of sight takes nothing with it
        guard spot == last, abs(spot.minY - standing.spot.minY) > 8, hasSlidIn(spot, on: site.ax) else { return nil }
        let place = dockPanelFrame(item: spot, size: panelFrame.size, mainHeight: main.frame.height, screen: site.screen,
                                   gap: dockLabelGap)
        let panelFrame = CGRect(x: panelFrame.minX, y: place.panel.minY, width: panelFrame.width, height: panelFrame.height)
        self.standing?.spot = spot
        (panel.contentView as? FirstClickView)?.rootView = standing.view(place.icon.midX - panelFrame.minX)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
            panel.animator().setFrame(panelFrame, display: true)
        }
        let zone = hoverZone(icon: place.icon, cards: panelFrame)
        shown = (now.model, now.entry, spot, now.zone.union(zone))
        return (panelFrame, zone)
    }

    /// Highlights the card under the pointer, and once the pointer rests there shows its window as chosen in the menu.
    private func point(at seat: Int?, panelFrame: CGRect) {
        guard seat != pointed, let shown else { return }
        pointed = seat
        shown.model.cardCursor = seat
        dropPeek()
        guard let seat, let window = shown.entry.seats[seat] else { return }
        if !cardHeard {
            cardHeard = true
            log("dock: pointer on a card")
        }
        let stages = CardRest.chosen.stages
        peeking = Task { [weak self] in
            // the card's picture at first, which is all a minimised window has, then a sharper one that is not kept
            var picture = shown.model.previews[window.id]
            for stage in stages {
                try? await Task.sleep(for: .seconds(stage.wait))
                guard !Task.isCancelled, let place = self?.cards[seat],
                      let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: panelFrame.midX, y: panelFrame.midY)) })
                else { return }
                // card places count down from the panel's top
                let card = CGRect(x: panelFrame.minX + place.minX, y: panelFrame.maxY - place.maxY,
                                  width: place.width, height: place.height)
                // without room for this size, the one already showing stays
                guard let frame = restFrame(stage.size, card: card, panel: panelFrame, screen: screen.frame) else { continue }
                let show: @MainActor (CGImage) -> Void = { image in
                    guard !Task.isCancelled, let self, self.pointed == seat, self.shown?.model === shown.model else { return }
                    picture = image
                    self.enlarge(image, title: window.title, in: frame, size: stage.size)
                }
                if let picture { show(picture) }
                await capturePreviews(of: [window], app: shown.entry.id, longestSide: stage.size == .zoom ? 700 : 1600) { _, image in
                    show(image)
                }
            }
        }
    }

    private func enlarge(_ image: CGImage, title: String, in frame: CGRect, size: CardRest) {
        let host = NSHostingView(rootView: PeekView(image: image, title: title))
        // or the picture's own size would resize the panel
        host.sizingOptions = []
        peek.contentView = host
        peek.setFrame(frame, display: true)
        if !peek.isVisible { peek.orderFrontRegardless() }
        if enlarged != size {
            enlarged = size
            log("dock: \(size.rawValue) preview shown")
        }
    }

    private func dropPeek() {
        peeking?.cancel()
        peek.orderOut(nil)
        peek.contentView = nil
        enlarged = nil
    }

    private func stopWatching() {
        watching?.cancel()
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        pointed = nil
        dropPeek()
    }

    /// `at once` is for when the full grid is about to cover the screen.
    func hide(_ reason: String, atOnce: Bool = false) {
        if shown != nil { log("dock: cards closed: \(reason)") }
        stopWatching()
        shown = nil
        standing = nil
        hovered = nil
        expanded = false
        guard panel.isVisible else { return }
        let remove: @MainActor () -> Void = { [weak self] in
            // new cards may have opened while these faded
            guard let self, shown == nil else { return }
            panel.orderOut(nil)
            panel.contentView = nil
        }
        if atOnce || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return remove() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { remove() } })
    }
}
