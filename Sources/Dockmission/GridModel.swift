import AppKit
import ScreenCaptureKit
import SwiftUI

/// Pictures from earlier showings, so cards are not blank while new ones are taken and minimised windows keep theirs.
@MainActor private(set) var previewGeneration = 0
@MainActor func clearPreviewCache() {
    previewGeneration += 1
    lastPreviews.removeAll()
    lastWallpapers.removeAll()
}
@MainActor private var lastPreviews: [Int: CGImage] = [:]

/// Only pictures of windows still listed are worth their memory.
func stillListed<Picture>(_ pictures: [Int: Picture], in apps: [AppWindows?]) -> [Int: Picture] {
    let listed = Set(apps.flatMap { $0?.windows.map(\.id) ?? [] })
    return pictures.filter { listed.contains($0.key) }
}

@MainActor func lastPreview(of window: Int) -> CGImage? { lastPreviews[window] }

/// `apps` must be every app's list, or pictures of the others are dropped.
@MainActor func forgetPreviews(allBut apps: [AppWindows?]) { lastPreviews = stillListed(lastPreviews, in: apps) }

@MainActor func rememberPreviews(of entry: AppWindows, from listed: SCShareableContent? = nil, then show: @escaping @MainActor (Int, CGImage) -> Void = { _, _ in }) async {
    await capturePreviews(of: entry.windows, app: entry.id, from: listed) { id, image in
        lastPreviews[id] = image
        show(id, image)
    }
}

/// One showing of the grid: what is listed, which app's cards are open and where the highlight is.
@MainActor @Observable final class GridModel {
    let trusted: Bool
    private(set) var apps: [AppWindows?]
    private(set) var open: Int?
    private(set) var appCursor: Int?
    var cardCursor: Int? {
        didSet { if let cardCursor, cardCursor >= dockHandMost - 1 { showsAll = true } }
    }
    /// The open fan shows every place: "+ more" was clicked, or a window behind it chosen.
    var showsAll = false
    /// Cards opened by a click or the keys stay when the pointer wanders off.
    private(set) var pinned = false
    /// Where the open app's cards are, so a pointer over another app's icon between them is known not to be on a card.
    @ObservationIgnored var cards: [CGRect] = []
    /// Where the pointer may be without closing the open cards. Set by the view that draws them.
    @ObservationIgnored var zone: CGRect?
    /// True once another app was asked to the front, so closing must not hand the keyboard back.
    @ObservationIgnored private(set) var handedOver = false
    /// Replaced by tests, which cannot switch real windows.
    @ObservationIgnored var switcher: @MainActor (Window, NSRunningApplication) -> Void = switchTo
    /// As private as the titles it is matched against: never logged or saved.
    private(set) var query = ""
    private(set) var searching = false
    private(set) var hit = 0
    /// Every seen window that fits the search, in grid order. Kept, as every icon and card asks.
    private(set) var found: [(slot: Int, seat: Int)] = []
    /// Window number typed so far.
    private(set) var typed = ""
    private var typing: Task<Void, Never>?
    /// The window shown large while Space is held.
    private(set) var looking: (app: AppWindows, seat: Int)?
    private(set) var largePreview: CGImage?
    /// Resting the pointer on a card shows its window large, as holding Space does; moving on takes it away.
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var lastPoint = CGPoint.zero
    private(set) var restedAt: CGPoint?
    // not view @State: the body reads these only while a fan is open, and then got a stale, empty copy in the built app
    var iconFrames: [Int: CGRect] = [:]
    private(set) var previews: [Int: CGImage]
    private let dismiss: () -> Void
    private var timer: Task<Void, Never>?
    private var closing: Task<Void, Never>?

    init(trusted: Bool, apps: [AppWindows?], dismiss: @escaping () -> Void) {
        self.trusted = trusted
        self.apps = apps
        self.dismiss = dismiss
        previews = lastPreviews
    }

    private(set) var refreshing = false

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            let updated = await listWindowsInBackground()
            cancelTyped()
            show(nil, because: "refresh")
            apps = updated
            appCursor = nil
            previews = stillListed(previews, in: apps)
            if searching { search(query) }
            loadAllPreviews()
            refreshing = false
            AccessibilityNotification.Announcement("Window list refreshed").post()
        }
    }

    var focusTitle: String? {
        guard let entry = openApp, let seat = cardCursor, entry.seats.indices.contains(seat),
              let window = entry.seats[seat] else { return nil }
        return "\(entry.name) — \(window.title)"
    }

    private(set) var missingPictures: Set<Int> = []

    func previewHelp(_ window: Window) -> String {
        if WindowPrefs.privacy { return "Private previews are on. Turn them off in Settings to see pictures." }
        if window.minimized { return "Restore this window and refresh the grid to take a new picture." }
        if !window.here { return "Visit this window’s desktop, then refresh the grid." }
        if missingPictures.contains(window.id) {
            return CGPreflightScreenCaptureAccess()
                ? "Bring the window forward and click Refresh. Some apps block capture."
                : "Allow Screen Recording in Settings, then quit and reopen Dockmission."
        }
        return "Drag into a layout or ⌘-click to arrange"
    }

    private func noteMissing(_ entry: AppWindows) {
        for window in entry.windows {
            if previews[window.id] == nil { missingPictures.insert(window.id) }
            else { missingPictures.remove(window.id) }
        }
    }

    func loadPreviews(of entry: AppWindows) {
        Task { [weak self] in
            await rememberPreviews(of: entry) { self?.previews[$0] = $1 }
            self?.noteMissing(entry)
        }
    }

    /// Takes every app's pictures as the grid opens, so they are mostly there before a hover asks for them.
    func loadAllPreviews() {
        // only here: the grid lists every app, so anything else belongs to a window that is gone
        forgetPreviews(allBut: apps)
        Task { [weak self] in
            let listed = await windowsToCapture()
            for entry in self?.apps.compactMap({ $0 }) ?? [] {
                // stop once the next opening has replaced this one; until then the pictures are still worth taking
                guard self != nil else { return }
                await rememberPreviews(of: entry, from: listed) { self?.previews[$0] = $1 }
                self?.noteMissing(entry)
            }
        }
    }

    var openApp: AppWindows? { open.flatMap { apps[$0] } }

    /// How many places an app's fan draws. With too many windows the last one drawn reads "+ more".
    func fanPlaces(_ entry: AppWindows) -> Int {
        !showsAll && entry.windows.count > dockHandMost ? dockHandMost : entry.seats.count
    }

    private func later(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { action() }
        }
    }

    private func show(_ slot: Int?, because reason: String, pin: Bool = false) {
        stay()
        if slot != open {
            cancelTyped()
            cardCursor = nil
            showsAll = false
            zone = nil
            cards = []
            if let slot, let entry = apps[slot] { loadPreviews(of: entry) }
        }
        pinned = pin && slot != nil
        if open != nil, slot == nil { log("cards closed: \(reason)") }
        open = slot
    }

    func hover(app slot: Int) {
        // while searching, the match decides what is open, not a resting pointer
        if !query.isEmpty { return }
        appCursor = slot
        stay()
        if open == slot { return }
        // opening is at once; switching waits a moment, so crossing an icon on the way to a card does not switch
        later(open == nil ? 0 : WindowPrefs.delay("gridDelay", 0.12)) { [weak self] in
            // an app with no cards must not close the open ones: its icon can lie under or beside them
            guard let self, apps[slot]?.seats.isEmpty == false else { return }
            show(slot, because: "another app hovered")
        }
    }

    /// Drops whatever is about to open or close.
    func stay() {
        timer?.cancel()
        closing?.cancel()
        closing = nil
    }

    /// Judged by position, because enter and leave events of single cards let them vanish on the way there.
    func pointer(at point: CGPoint) {
        lastPoint = point
        if let rested = restedAt, hypot(point.x - rested.x, point.y - rested.y) > 14 { endRest() }
        // by position, as tile hover events go missing under and beside open cards
        if let open, query.isEmpty, !cards.contains(where: { $0.contains(point) }),
           let slot = iconFrames.first(where: { $0.key != open && $0.value.contains(point) })?.key, apps[slot]?.seats.isEmpty == false {
            hover(app: slot)
        }
        guard !pinned, let zone else { return }
        if zone.contains(point) {
            closing?.cancel()
            closing = nil
        } else if closing == nil {
            closing = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.15))
                if !Task.isCancelled { self?.show(nil, because: "pointer at \(Int(point.x)),\(Int(point.y)) outside \(zone.integral)") }
            }
        }
    }

    /// Leaving an icon drops its opening if that has not happened yet.
    func leave(app slot: Int) {
        if appCursor == slot { timer?.cancel() }
    }

    func choose(app slot: Int) {
        guard let entry = apps[slot] else { return }
        appCursor = slot
        if entry.seats.isEmpty {
            // no window seen yet, so the best we can do is bring up the app
            openApplication(entry.app)
            handedOver = true
            close("opened an app")
        } else {
            show(slot, because: "icon clicked", pin: true)
        }
    }

    /// A click on the icon: one live window leaves nothing to choose, so go straight to it. Keys keep `choose`.
    func click(app slot: Int) {
        if let entry = apps[slot], entry.windows.count == 1, let only = entry.windows.first, only.here, !only.minimized {
            click(only, of: entry.app)
        } else { choose(app: slot) }
    }

    func click(_ window: Window, of app: NSRunningApplication) {
        if NSEvent.modifierFlags.contains(.command) {
            PanelPicker.shared.toggle(window, app: app)
        } else {
            pick(window, of: app)
        }
    }

    func pick(_ window: Window, of app: NSRunningApplication) {
        // switch while we are still the active app, so macOS lets us hand over focus
        switcher(window, app)
        handedOver = true
        close("card picked")
    }

    /// Closes or minimises a window, then draws that app's cards again from what it now lists. A closed window's seat
    /// is closed up, as an empty card is of no use to someone who just closed it.
    func act(on window: Window, of app: NSRunningApplication, closing: Bool) {
        let code = closing ? closeWindow(window) : minimiseWindow(window)
        log("grid: \(closing ? "close" : "minimise") \(app.localizedName ?? "?") window \(window.id): code \(code.rawValue)")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            guard let self, let slot = apps.firstIndex(where: { $0?.id == app.processIdentifier }) else { return }
            let entry = app.isTerminated ? nil : listWindows(of: app, closed: closing ? window.id : nil)
            relist(slot, entry)
            guard let entry else { return }
            // still there: most likely the app is asking about unsaved work, so bring that question into view,
            // but never once the user has left the grid
            if closing, !entry.unread, NSApp.keyWindow is GridPanel, let still = entry.windows.first(where: { $0.id == window.id && $0.here }) { pick(still, of: app) }
        }
    }

    /// Takes one app's new list. Seats may have moved, so the highlight follows its window and search matches are found afresh.
    func relist(_ slot: Int, _ entry: AppWindows?) {
        let picked = open == slot ? cardCursor.flatMap { apps[slot]?.seats[$0]?.id } : nil
        apps[slot] = entry
        if open == slot {
            cardCursor = picked.flatMap { id in entry?.seats.firstIndex { $0?.id == id } }
            if entry == nil { show(nil, because: "no windows left") }
        }
        if !query.isEmpty {
            found = matching()
            hit = max(0, min(hit, found.count - 1))
            showHit()
        }
    }

    /// Also what Esc does: one step back at a time.
    func clickBackground() {
        if !typed.isEmpty {
            cancelTyped()
            cardCursor = nil
        } else if searching {
            searching = false
            query = ""
            found = []
        } else if open != nil {
            show(nil, because: "background click or Esc")
        } else {
            close("background click or Esc")
        }
    }

    private func close(_ reason: String) {
        cancelTyped()
        log("grid closed: \(reason)")
        dismiss()
    }

    func escape() { clickBackground() }

    func confirm() {
        if !typed.isEmpty {
            openTyped()
        } else if let entry = openApp, let i = cardCursor, let window = entry.seats[i] {
            pick(window, of: entry.app)
        } else if let entry = openApp, entry.windows.count == 1 {
            // only one it can mean; with several, the first Return highlights one so nothing unchosen opens
            pick(entry.windows[0], of: entry.app)
        } else if let slot = open ?? appCursor {
            choose(app: slot)
            cardCursor = openApp?.seats.firstIndex { $0 != nil }
        }
    }

    /// The next app and its windows, the first one chosen. Unlike `choose`, never brings an app up by itself.
    private func tab(back: Bool) {
        cancelTyped()
        let filled = apps.indices.filter { apps[$0] != nil }
        let from = open ?? appCursor
        let next = back ? filled.last { $0 < from ?? .max } ?? filled.last : filled.first { $0 > from ?? -1 } ?? filled.first
        guard let next, let entry = apps[next] else { return }
        appCursor = next
        show(entry.seats.isEmpty ? nil : next, because: "tab", pin: true)
        cardCursor = openApp?.seats.firstIndex { $0 != nil }
    }

    func move(_ arrow: Arrow) {
        if let entry = openApp {
            stay()
            pinned = true
            cardCursor = step(from: cardCursor, arrow,
                              columns: wallPerRow(fanPlaces(entry)),
                              occupied: entry.seats.map { $0 != nil }, withinRow: true)
        } else {
            timer?.cancel()
            appCursor = step(from: appCursor, arrow, columns: appColumns, occupied: apps.map { $0 != nil })
        }
    }

    /// True when the key was ours. `text` is what the key types on the current keyboard layout.
    func key(_ code: UInt16, text: String = "", isRepeat: Bool = false) -> Bool {
        if code == 53 {
            escape()
            return true
        }
        guard trusted else { return false }
        switch code {
        case 36, 76:
            if !searching { confirm() } else if !query.isEmpty { openHit() }
        // taken even while searching, or SwiftUI would use it to move its own focus; Shift-Tab types a back tab
        case 48: if !searching { tab(back: text == "\u{19}") }
        case 123: if !searching { move(.left) }
        case 124: if !searching { move(.right) }
        case 125: if searching { nextHit(1) } else { move(.down) }
        case 126: if searching { nextHit(-1) } else { move(.up) }
        default:
            if searching { return edit(code, text) }
            if code == WindowPrefs.preview {
                if !isRepeat { startLooking() }
            } else if text == WindowPrefs.search {
                cancelTyped()
                show(nil, because: "search started")
                searching = true
            } else if let slot = letterPlace(text) {
                cancelTyped()
                if !isRepeat, apps.indices.contains(slot) { choose(app: slot) }
            } else if text.count == 1, text.first?.isASCII == true, text.first?.isNumber == true {
                // only for cards that were chosen: ones that merely open under the pointer take no numbers
                if !isRepeat, pinned { type(digit: text) }
            } else {
                return false
            }
        }
        return true
    }

    /// Letting go of Space.
    func keyUp(_ code: UInt16) {
        if code == WindowPrefs.preview {
            looking = nil
            largePreview = nil
        }
    }

    // shortcut: search takes typed characters only (no paste, caret or input-method composing); use a TextField if needed.
    private func edit(_ code: UInt16, _ text: String) -> Bool {
        if code == 51 {
            search(String(query.dropLast()))
        } else if !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) && $0.value != 127 }) {
            search(query + text)
        } else {
            return false
        }
        return true
    }

    private func matching() -> [(slot: Int, seat: Int)] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return apps.indices.flatMap { slot -> [(slot: Int, seat: Int)] in
            guard let entry = apps[slot] else { return [] }
            return entry.seats.indices.compactMap { seat in
                guard let window = entry.seats[seat], matches(query, "\(entry.name) \(window.title)") else { return nil }
                return (slot, seat)
            }
        }
    }

    private func search(_ text: String) {
        query = text
        found = matching()
        hit = 0
        showHit()
    }

    func nextHit(_ by: Int) {
        let count = found.count
        if count > 0 { hit = (hit + by + count) % count }
        showHit()
    }

    private func showHit() {
        let list = found
        guard list.indices.contains(hit) else { return show(nil, because: "no search match") }
        appCursor = list[hit].slot
        show(list[hit].slot, because: "search match", pin: true)
        cardCursor = list[hit].seat
    }

    private func openHit() {
        let list = found
        guard list.indices.contains(hit), let entry = apps[list[hit].slot], let window = entry.seats[list[hit].seat] else { return }
        pick(window, of: entry.app)
    }

    private func type(digit: String) {
        guard let entry = openApp else { return }
        typing?.cancel()
        typed += digit
        let numbers = entry.seats.indices.filter { entry.seats[$0] != nil }.map { $0 + 1 }
        cardCursor = numbers.first { String($0) == typed }.map { $0 - 1 }
        if !longer(typed, numbers) { return openTyped() }
        // its own task: the hover timers are cancelled whenever the pointer moves
        typing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { self?.openTyped() }
        }
    }

    private func openTyped() {
        let number = Int(typed)
        cancelTyped()
        guard let entry = openApp, let number, entry.seats.indices.contains(number - 1),
              let window = entry.seats[number - 1] else { return }
        pick(window, of: entry.app)
    }

    /// Also for when the grid goes out of sight: a number must not switch windows later, behind the user's back.
    func cancelTyped() {
        typing?.cancel()
        typed = ""
    }

    private func startLooking() {
        guard let entry = openApp, let seat = cardCursor, let window = entry.seats[seat] else { return }
        looking = (entry, seat)
        largePreview = previews[window.id]
        // a sharper picture just for this look; it is not kept
        let side: CGFloat = restedAt == nil ? 1600 : 1100
        Task { [weak self] in
            await capturePreviews(of: [window], app: entry.id, longestSide: side) { id, image in
                if let self, let now = self.looking, now.app.seats[now.seat]?.id == id { self.largePreview = image }
            }
        }
    }

    /// While searching or typing a number the highlight shows what Return opens, so the pointer leaves it alone.
    func point(atCard seat: Int) {
        stay()
        guard query.isEmpty && typed.isEmpty else { return }
        cardCursor = seat
        endRest()
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            guard let self, !Task.isCancelled, cardCursor == seat, looking == nil else { return }
            restedAt = lastPoint
            startLooking()
        }
    }

    private func endRest() {
        resting?.cancel()
        guard restedAt != nil else { return }
        restedAt = nil
        looking = nil
        largePreview = nil
    }

    /// What can be done now, shown at the bottom of the screen.
    var hint: String {
        if searching {
            if query.isEmpty { return "Search: type part of an app name or window title. Esc leaves search." }
            let count = found.count
            return count == 0 ? "“\(query)”: no windows match. Esc exits search."
                : "“\(query)”: match \(hit + 1) of \(count). Return opens it, up and down arrows change match, Esc exits search."
        }
        if let entry = openApp, !typed.isEmpty {
            let exact = cardCursor.map { ", or press Return for window \($0 + 1)" } ?? ""
            return "\(entry.name): \(typed)… type the next digit\(exact)."
        }
        if let entry = openApp, pinned {
            return "\(entry.name): press a window number, Tab for the next app, hold \(WindowPrefs.previewName) for a large preview, or Esc to go back."
        }
        return "Letters pick an app in grid order (A is the first). Tab steps through apps, \(WindowPrefs.search) searches, \(WindowPrefs.previewName) previews a card, arrows and Return work, Esc closes."
    }

    /// True for a card that a search or half-typed number has ruled out.
    func dimmed(app: pid_t, seat: Int) -> Bool {
        if !typed.isEmpty { return !String(seat + 1).hasPrefix(typed) }
        if !query.isEmpty { return !found.contains { apps[$0.slot]?.id == app && $0.seat == seat } }
        return false
    }

    /// True for an app with no window that fits the search.
    func dimmed(slot: Int) -> Bool { !query.isEmpty && !found.contains { $0.slot == slot } }
}

