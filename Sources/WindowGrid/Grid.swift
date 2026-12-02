import AppKit
import SwiftUI

private let appColumns = 5
/// Pictures from earlier showings, so cards are not blank while new ones are taken and minimised windows keep theirs.
@MainActor private var lastPreviews: [Int: CGImage] = [:]

/// Only pictures of windows still listed are worth their memory.
func stillListed<Picture>(_ pictures: [Int: Picture], in apps: [AppWindows?]) -> [Int: Picture] {
    let listed = Set(apps.flatMap { $0?.windows.map(\.id) ?? [] })
    return pictures.filter { listed.contains($0.key) }
}

/// `apps` must be every app's list, or pictures of the others are dropped.
@MainActor func forgetPreviews(allBut apps: [AppWindows?]) { lastPreviews = stillListed(lastPreviews, in: apps) }

@MainActor func rememberPreviews(of entry: AppWindows, then show: @escaping @MainActor (Int, CGImage) -> Void = { _, _ in }) async {
    await capturePreviews(of: entry.windows, app: entry.id) { id, image in
        lastPreviews[id] = image
        show(id, image)
    }
}

let pickBlue = Color(red: 0x3f / 255, green: 0x6f / 255, blue: 0xe8 / 255)

private func counted(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

/// One showing of the grid: what is listed, which app's cards are open and where the highlight is.
@MainActor @Observable final class GridModel {
    let trusted: Bool
    private(set) var apps: [AppWindows?]
    private(set) var open: Int?
    private(set) var appCursor: Int?
    var cardCursor: Int?
    /// Cards opened by a click or the keys stay when the pointer wanders off.
    private(set) var pinned = false
    /// Where the open app's cards are, so a pointer over another app's icon between them is known not to be on a card.
    @ObservationIgnored var cards: [CGRect] = []
    /// Where the pointer may be without closing the open cards. Set by the view that draws them.
    @ObservationIgnored var zone: CGRect?
    var screenWidth: CGFloat = 1440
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

    func loadPreviews(of entry: AppWindows) {
        Task { [weak self] in
            await rememberPreviews(of: entry) { self?.previews[$0] = $1 }
        }
    }

    /// Takes every app's pictures as the grid opens, so they are mostly there before a hover asks for them.
    func loadAllPreviews() {
        // only here: the grid lists every app, so anything else belongs to a window that is gone
        forgetPreviews(allBut: apps)
        Task { [weak self] in
            for entry in self?.apps.compactMap({ $0 }) ?? [] {
                // stop once this showing of the grid is gone
                guard self != nil else { return }
                await rememberPreviews(of: entry) { self?.previews[$0] = $1 }
            }
        }
    }

    var openApp: AppWindows? { open.flatMap { apps[$0] } }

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
        later(open == nil ? 0 : 0.12) { [weak self] in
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
            pick(only, of: entry.app)
        } else { choose(app: slot) }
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
            let entry = app.isTerminated ? nil : listWindows(of: app, compact: closing)
            apps[slot] = entry
            guard let entry else { return show(nil, because: "no windows left") }
            // still there: most likely the app is asking about unsaved work, so bring that question into view
            if closing, let still = entry.windows.first(where: { $0.id == window.id && $0.here }) { pick(still, of: app) }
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

    func move(_ arrow: Arrow) {
        if let entry = openApp {
            stay()
            pinned = true
            cardCursor = step(from: cardCursor, arrow,
                              columns: wallPerRow(entry.seats.count),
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
        case 123: if !searching { move(.left) }
        case 124: if !searching { move(.right) }
        case 125: if searching { nextHit(1) } else { move(.down) }
        case 126: if searching { nextHit(-1) } else { move(.up) }
        default:
            if searching { return edit(code, text) }
            if code == 49 {
                if !isRepeat { startLooking() }
            } else if text == "/" {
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
        if code == 49 {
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

    private func nextHit(_ by: Int) {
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
            return count == 0 ? "“\(query)”: no windows match. Esc clears."
                : "“\(query)”: match \(hit + 1) of \(count). Return opens it, up and down arrows change match, Esc clears."
        }
        if let entry = openApp, !typed.isEmpty {
            let exact = cardCursor.map { ", or press Return for window \($0 + 1)" } ?? ""
            return "\(entry.name): \(typed)… type the next digit\(exact)."
        }
        if let entry = openApp, pinned {
            return "\(entry.name): press a window number, hold Space for a large preview, or Esc to go back."
        }
        return "Letters pick an app in grid order (A is the first). / searches, Space previews a card, arrows and Return work, Esc closes."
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

/// shortcut: blurs whatever is behind the grid, open windows included. The desktop picture alone could not be
/// loaded on macOS 27 (the reported file does not exist); drawing it needs another way to get it.
private struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct GridView: View {
    let model: GridModel

    var body: some View {
        GeometryReader { proxy in
            let screen = proxy.size
            let iconSize = max(48, min(max(66, (screen.height - 200) / 4 - 40), screen.width * 0.13, 128))
            ZStack {
                Backdrop()
                Color.black.opacity(0.35)
                if model.trusted {
                    icons(screen: screen, iconSize: iconSize)
                        .opacity(model.open == nil ? 1 : 0.3)
                        .animation(.easeOut(duration: 0.18), value: model.open)
                    if let slot = model.open, let entry = model.openApp {
                        if let frame = model.iconFrames[slot] {
                            // the id is out here so that each app's cards start closed and bloom again
                            FanView(model: model, entry: entry, icon: frame, screen: screen).id(entry.id)
                        }
                    }
                    Text(model.hint)
                        .font(.system(size: model.searching ? 16 : 12.5, weight: model.searching ? .semibold : .regular))
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.black.opacity(model.searching ? 0.8 : 0), in: Capsule())
                        .frame(maxWidth: screen.width - 40)
                        .position(x: screen.width / 2, y: screen.height - 24)
                        .allowsHitTesting(false)
                        // read out as a search or a half-typed number changes it
                        .onChange(of: model.hint) { _, hint in
                            if model.searching || !model.typed.isEmpty { AccessibilityNotification.Announcement(hint).post() }
                        }
                    if let look = model.looking { LookView(model: model, entry: look.app, seat: look.seat, screen: screen) }
                } else {
                    permission
                }
            }
            .coordinateSpace(.named("screen"))
            // .ended is ignored: it is not known whether moving onto a child view sends it
            .onContinuousHover(coordinateSpace: .named("screen")) { phase in
                if case .active(let point) = phase { model.pointer(at: point) }
            }
            .onAppear { model.screenWidth = screen.width }
        }
        .ignoresSafeArea()
    }

    private var permission: some View {
        VStack(spacing: 12) {
            Text("WindowGrid needs Accessibility access to list and switch windows.")
            Text("If it already looks switched on, remove it from the list and add it again. This happens after a rebuild.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Open Accessibility settings") {
                openPrivacySettings("Accessibility")
            }
            Text("Press Esc to close.").font(.callout).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).padding(24)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: 520)
    }

    private func icons(screen: CGSize, iconSize: CGFloat) -> some View {
        let width = min(200, screen.width / CGFloat(appColumns))
        // the shelf is 1.5 times the size wide, so this much leaves a clear gap between neighbours
        let iconSize = min(iconSize, width * 0.6)
        let height = max(96, min((screen.height - 200) / 4, 175), iconSize + 76)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 0), count: appColumns), spacing: 0) {
                    ForEach(model.apps.indices, id: \.self) { slot in
                        Group {
                            if let entry = model.apps[slot] {
                                appIcon(entry, slot: slot, size: iconSize)
                            } else {
                                Color.clear.accessibilityHidden(true)
                            }
                        }
                        .frame(width: width, height: height)
                        .id(slot)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: screen.height - 100)
                .padding(.vertical, 50)
                .contentShape(Rectangle())
                .onTapGesture { model.clickBackground() }
            }
            .onChange(of: model.appCursor) { _, slot in
                if let slot { scroll.scrollTo(slot) }
            }
        }
    }

    private func appIcon(_ entry: AppWindows, slot: Int, size: CGFloat) -> some View {
        let count = entry.windows.count
        return Button { model.click(app: slot) } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .bottom) {
                    miniShelf(entry, model: model, size: size)
                    AppImage(app: entry.app, size: size * 0.4)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                }
                .frame(width: size * 1.5, height: size * 1.0)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text("\(count)").font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.white, in: Capsule()).offset(x: 6, y: -6)
                        }
                    }
                    // over the icon, so the label needs no extra room in the cell
                    .overlay(alignment: .top) {
                        if count == 0 {
                            Text("not seen yet").font(.system(size: 11, weight: .semibold)).fixedSize()
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.black.opacity(0.75), in: Capsule()).padding(.top, size * 0.22)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screen")) } action: { model.iconFrames[slot] = $0 }
                Text(entry.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
            }
            .padding(6)
            .background(model.appCursor == slot ? pickBlue.opacity(0.45) : .clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(model.dimmed(slot: slot) ? 0.2 : 1)
        .onHover { inside in if inside { model.hover(app: slot) } else { model.leave(app: slot) } }
        .accessibilityLabel(count > 0 ? "\(entry.name), \(counted(count, "window"))"
                                      : "\(entry.name), no windows seen yet, opens the app")
    }
}

/// Mission Control in miniature: the app's first three windows side by side, the sides turned in, the same shape for every app.
@MainActor private func miniShelf(_ entry: AppWindows, model: GridModel, size: CGFloat) -> some View {
    let windows = entry.windows, tint = appTint(entry.app)
    let w = size * 0.86, h = size * 0.58, corner = size * 0.055
    // centre = first window, then left, then right
    let spots: [(slot: Int, x: CGFloat, turn: Double, up: CGFloat)] = [(1, -0.43, 38, 0), (2, 0.43, -38, 0), (0, 0, 0, 0.12)]
    return ZStack {
        ForEach(spots, id: \.slot) { spot in
            // two windows go one to each side, so the tile stays balanced
            let index = windows.count == 2 ? [0: -1, 1: 0, 2: 1][spot.slot]! : spot.slot
            let window = index >= 0 && index < windows.count ? windows[index] : nil
            ZStack {
                if let window, let picture = model.previews[window.id] {
                    Color.black.opacity(0.35)
                    Image(decorative: picture, scale: 1).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [tint.opacity(0.6), Color(white: 0.13)], startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(width: w, height: h)
            .overlay(alignment: .top) {
                HStack(spacing: size * 0.02) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: size * 0.035) }
                    Spacer()
                }
                .padding(.horizontal, size * 0.04).frame(height: size * 0.1).background(.black.opacity(0.35))
            }
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(.white.opacity(window == nil ? 0.5 : 0.3), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 6, y: 4)
            .rotation3DEffect(.degrees(spot.turn), axis: (0, 1, 0), perspective: 0.5)
            .offset(x: spot.x * size, y: -size * spot.up - size * 0.12 + size * 0.1)
            .scaleEffect(spot.slot == 0 ? 1 : 0.88)
            .opacity(window != nil ? 1 : windows.isEmpty ? 0.45 : 0)
            .zIndex(spot.slot == 0 ? 1 : 0)
        }
    }
    // one flat picture per tile: 3D turns, clips and shadows of fifteen tiles every frame made the pointer lag Extra headroom keeps the tilted tops from being cut.
    .frame(width: size * 1.5, height: size * 1.2)
    .drawingGroup()
    .accessibilityHidden(true)
}

@MainActor private var tints: [pid_t: Color] = [:]

/// The average colour of an app's icon, to tint a card that has no picture yet.
@MainActor private func appTint(_ app: NSRunningApplication) -> Color {
    if let known = tints[app.processIdentifier] { return known }
    var pixel = [UInt8](repeating: 0, count: 4)
    var tint = Color(white: 0.3)
    if let image = app.icon?.cgImage(forProposedRect: nil, context: nil, hints: nil),
       let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let alpha = max(1, Double(pixel[3]))
        tint = Color(red: Double(pixel[0]) / alpha, green: Double(pixel[1]) / alpha, blue: Double(pixel[2]) / alpha)
    }
    tints[app.processIdentifier] = tint
    return tint
}

struct AppImage: View {
    let app: NSRunningApplication
    let size: CGFloat

    var body: some View {
        Image(nsImage: app.icon ?? NSImage(named: NSImage.applicationIconName) ?? NSImage())
            .resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// One seat: a window's card, or the empty place it left.
private struct SeatView: View {
    let model: GridModel
    let entry: AppWindows
    let index: Int
    var tilt: Double = 0
    var lifts = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The round buttons show only on the chosen card, and move with it as it lifts.
    private func controls(_ window: Window, picked: Bool) -> some View {
        func button(_ symbol: String, _ colour: Color, _ label: String, closing: Bool) -> some View {
            Button { model.act(on: window, of: entry.app, closing: closing) } label: {
                Image(systemName: symbol).font(.system(size: 10, weight: .heavy)).foregroundStyle(.black.opacity(0.75))
                    .frame(width: 20, height: 20).background(colour, in: Circle()).shadow(color: .black.opacity(0.6), radius: 3)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
        }
        return HStack(spacing: 6) {
            if !window.minimized { button("minus", Color(red: 1, green: 0.74, blue: 0.18), "Minimise \(window.title)", closing: false) }
            button("xmark", Color(red: 1, green: 0.37, blue: 0.34), "Close \(window.title)", closing: true)
        }
        .padding(6)
        .opacity(picked ? 1 : 0)
        // an unseen button must never close a window
        .allowsHitTesting(picked)
        .rotationEffect(.degrees(picked && lifts ? 0 : tilt))
        .scaleEffect(picked ? (lifts ? 1.07 : 1.03) : 1)
        .offset(y: picked && lifts ? -12 : 0)
    }

    var body: some View {
        if let window = entry.seats[index] {
            let picked = model.cardCursor == index
            let state = [window.minimized ? "minimised" : nil, window.here ? nil : "saved from another desktop"]
                .compactMap { $0 }.joined(separator: ", ")
            // the pointer area stays put while the card lifts, so a card cannot slide out from under the pointer
            Button { model.pick(window, of: entry.app) } label: {
                VStack(spacing: 0) {
                    ZStack {
                        if let preview = model.previews[window.id] {
                            Color.black.opacity(0.3)
                            Image(decorative: preview, scale: 1).resizable().scaledToFit().padding(5)
                        } else {
                            LinearGradient(colors: [appTint(entry.app).opacity(0.55), Color(white: 0.14)], startPoint: .top, endPoint: .bottom)
                            AppImage(app: entry.app, size: 44)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(window.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                        if !state.isEmpty {
                            Text(state).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(picked ? pickBlue : Color.black.opacity(0.45))
                }
                .background(Color(white: 0.19))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(picked ? Color.white.opacity(0.85) : .white.opacity(0.22), lineWidth: picked ? 1.5 : 1))
                .overlay(alignment: .topLeading) {
                    Text("\(index + 1)").font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.black).frame(minWidth: 26, minHeight: 26)
                        .background(.white, in: RoundedRectangle(cornerRadius: 7)).offset(x: -6, y: -8)
                }
                .shadow(color: picked ? pickBlue.opacity(0.8) : .black.opacity(0.5), radius: picked ? 16 : 10, y: picked ? 2 : 6)
                .rotationEffect(.degrees(picked && lifts ? 0 : tilt))
                .scaleEffect(picked ? (lifts ? 1.07 : 1.03) : 1)
                .offset(y: picked && lifts ? -12 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: picked)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // darkened, not see-through, so titles behind do not smear into it
            .overlay(alignment: .topTrailing) { controls(window, picked: picked) }
            .brightness(model.dimmed(app: entry.id, seat: index) ? -0.2 : 0)
            .saturation(model.dimmed(app: entry.id, seat: index) ? 0.3 : 1)
            .help(window.title)
            .onHover { inside in
                if inside { model.point(atCard: index) }
            }
            .accessibilityLabel("\(entry.name): \(window.title), window \(index + 1)\(state.isEmpty ? "" : ", \(state)")")
        } else {
            Text("Empty").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.11).opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5])))
                .rotationEffect(.degrees(tilt))
                .onHover { inside in if inside { model.stay() } }
                .accessibilityLabel("Empty seat \(index + 1)")
        }
    }
}

/// One window shown large. The pointer passes through, so the card underneath stays the chosen one.
private struct LookView: View {
    let model: GridModel
    let entry: AppWindows
    let seat: Int
    let screen: CGSize
    private var medium: Bool { model.restedAt != nil }

    var body: some View {
        if let window = entry.seats[seat], medium, let zone = model.zone {
            let frame = lookFrame(avoiding: zone, screen: screen)
            VStack(spacing: 8) {
                if let image = model.largePreview {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    AppImage(app: entry.app, size: 96)
                }
                Text("\(entry.name): \(window.title)").font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            .padding(12)
            .frame(width: frame.width, height: frame.height)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .shadow(radius: 20)
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false)
        } else if let window = entry.seats[seat] {
            ZStack {
                Color.black.opacity(0.65)
                VStack(spacing: 14) {
                    if let image = model.largePreview {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    } else {
                        AppImage(app: entry.app, size: 128)
                    }
                    Text("\(entry.name): \(window.title)").font(.system(size: 17, weight: .semibold)).lineLimit(2)
                }
                .frame(maxWidth: min(900, screen.width * 0.8), maxHeight: screen.height * 0.75)
                .fixedSize(horizontal: false, vertical: model.largePreview == nil)
            }
            .allowsHitTesting(false)
        }
    }
}

private struct FanView: View {
    let model: GridModel
    let entry: AppWindows
    let icon: CGRect
    let screen: CGSize
    @State private var bloomed = false
    @State private var all = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let total = entry.seats.count
        // past 14 windows the last place is a "+ more" card, until it is clicked or a hidden window is chosen
        let capped = total > 14 && !all
        let seats = capped ? 14 : total
        let card = seats == 1 ? CGSize(width: 200, height: 180) : CGSize(width: 122, height: 156)
        // many windows make more rows, each one a hand like the others
        let perRow = wallPerRow(seats), rows = (seats + perRow - 1) / perRow
        let spacing = fanSpacing(seats: perRow, cardWidth: card.width, screenWidth: screen.width)
        let spots = (0..<seats).map { i -> (x: CGFloat, y: CGFloat, tilt: Double) in
            let row = i / perRow
            let spot = fanSpot(i % perRow, of: min(perRow, seats - row * perRow), spacing: spacing)
            return (spot.x, spot.y + (CGFloat(row) - CGFloat(rows - 1) / 2) * (card.height + 24), spot.tilt)
        }
        let hand = placeHand(icon: icon, spots: spots.map { CGPoint(x: $0.x, y: $0.y) }, card: card, screen: screen)
        func setZone() {
            let cards = spots.map { spot in
                CGRect(x: hand.origin.x + (spot.x - card.width / 2) * hand.scale, y: hand.origin.y + (spot.y - card.height / 2) * hand.scale,
                       width: card.width * hand.scale, height: card.height * hand.scale)
            }
            model.cards = cards
            model.zone = hoverZone(icon: icon, cards: cards.dropFirst().reduce(cards[0]) { $0.union($1) })
        }
        return ZStack {
            // the app stays lit on its icon; the pointer passes through to the real one
            AppImage(app: entry.app, size: icon.width * 0.267).position(x: icon.midX, y: icon.maxY - icon.width * 0.133).allowsHitTesting(false)
            ForEach(0..<seats, id: \.self) { i in
                Group {
                    if capped && i == 13 {
                        MoreCard(count: total - 13).onTapGesture { all = true }
                    } else {
                        SeatView(model: model, entry: entry, index: i, tilt: spots[i].tilt, lifts: true)
                    }
                }
                    .frame(width: card.width, height: card.height)
                    // each card grows out of the icon, one just after the other
                    .scaleEffect(hand.scale * (bloomed ? 1 : 0.2))
                    .opacity(bloomed ? 1 : 0)
                    .position(bloomed ? CGPoint(x: hand.origin.x + spots[i].x * hand.scale, y: hand.origin.y + spots[i].y * hand.scale)
                                      : CGPoint(x: icon.midX, y: icon.midY))
                    .animation(reduceMotion ? nil : .timingCurve(0.2, 0.9, 0.3, 1.25, duration: 0.28).delay(Double(i) * 0.022), value: bloomed)
                    .zIndex(model.cardCursor == i ? 1 : 0)
            }
        }
        .onAppear { setZone(); bloomed = true }
        .onChange(of: all) { _, _ in setZone() }
        .onChange(of: model.cardCursor) { _, seat in if let seat, seat >= 13 { all = true } }
    }
}

struct MoreCard: View {
    let count: Int

    var body: some View {
        Text("+\(count) more").font(.system(size: 18, weight: .semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.3)))
            .contentShape(Rectangle())
            .accessibilityLabel("\(count) more windows, show all")
            .accessibilityAddTraits(.isButton)
    }
}
