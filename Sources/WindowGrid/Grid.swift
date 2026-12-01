import AppKit
import SwiftUI

private let appColumns = 5
/// Pictures from earlier showings, so cards are not blank while new ones are taken and minimised windows keep theirs.
@MainActor private var lastPreviews: [Int: CGImage] = [:]

@MainActor func rememberPreviews(of entry: AppWindows, then show: @escaping @MainActor (Int, CGImage) -> Void = { _, _ in }) async {
    await capturePreviews(of: entry.windows, app: entry.id) { id, image in
        lastPreviews[id] = image
        show(id, image)
    }
}

private let pickBlue = Color(red: 0x3f / 255, green: 0x6f / 255, blue: 0xe8 / 255)

private func counted(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

/// One showing of the grid: what is listed, which app's cards are open and where the highlight is.
@MainActor @Observable final class GridModel {
    let trusted: Bool
    let apps: [AppWindows?]
    private(set) var open: Int?
    private(set) var appCursor: Int?
    var cardCursor: Int?
    /// Cards opened by a click or the keys stay when the pointer wanders off.
    private(set) var pinned = false
    /// Where the pointer may be without closing the open cards. Set by the view that draws them.
    @ObservationIgnored var zone: CGRect?
    var screenWidth: CGFloat = 1440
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
        let listed = Set(apps.flatMap { $0?.windows.map(\.id) ?? [] })
        lastPreviews = lastPreviews.filter { listed.contains($0.key) }
        previews = lastPreviews
    }

    private func loadPreviews(of entry: AppWindows) {
        Task { [weak self] in
            await rememberPreviews(of: entry) { self?.previews[$0] = $1 }
        }
    }

    /// Takes every app's pictures as the grid opens, so they are mostly there before a hover asks for them.
    func loadAllPreviews() {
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
            cardCursor = nil
            zone = nil
            if let slot, let entry = apps[slot] { loadPreviews(of: entry) }
        }
        pinned = pin && slot != nil
        if open != nil, slot == nil { log("cards closed: \(reason)") }
        open = slot
    }

    func hover(app slot: Int) {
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
            close("opened an app")
        } else {
            show(slot, because: "icon clicked", pin: true)
        }
    }

    func pick(_ window: Window, of app: NSRunningApplication) {
        // switch while we are still the active app, so macOS lets us hand over focus
        switchTo(window, of: app)
        close("card picked")
    }

    func clickBackground() {
        if open != nil { show(nil, because: "background click or Esc") } else { close("background click or Esc") }
    }

    private func close(_ reason: String) {
        log("grid closed: \(reason)")
        dismiss()
    }

    func escape() { clickBackground() }

    func confirm() {
        if let entry = openApp, let i = cardCursor, let window = entry.seats[i] {
            pick(window, of: entry.app)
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
                              columns: isWall(entry.seats.count) ? wallColumns(screenWidth) : entry.seats.count,
                              occupied: entry.seats.map { $0 != nil })
        } else {
            timer?.cancel()
            appCursor = step(from: appCursor, arrow, columns: appColumns, occupied: apps.map { $0 != nil })
        }
    }

    /// True when the key was ours.
    func key(_ code: UInt16) -> Bool {
        switch code {
        case 53: escape()
        case 36, 76: if trusted { confirm() } else { return false }
        case 123: move(.left)
        case 124: move(.right)
        case 125: move(.down)
        case 126: move(.up)
        default: return false
        }
        return true
    }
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
                        if isWall(entry.seats.count) {
                            WallView(model: model, entry: entry, icon: model.iconFrames[slot], screen: screen).id(entry.id)
                        } else if let frame = model.iconFrames[slot] {
                            // the id is out here so that each app's cards start closed and bloom again
                            FanView(model: model, entry: entry, icon: frame, screen: screen).id(entry.id)
                        }
                    }
                    Text("Arrow keys move, Return opens, Esc goes back or closes.")
                        .font(.system(size: 12.5))
                        .position(x: screen.width / 2, y: screen.height - 24)
                        .allowsHitTesting(false)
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
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            Text("Press Esc to close.").font(.callout).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).padding(24)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: 520)
    }

    private func icons(screen: CGSize, iconSize: CGFloat) -> some View {
        let width = min(200, screen.width / CGFloat(appColumns))
        let height = max(96, min((screen.height - 200) / 4, 175), iconSize + 36)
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
        return Button { model.choose(app: slot) } label: {
            VStack(spacing: 8) {
                AppImage(app: entry.app, size: size)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text("\(count)").font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.white, in: Capsule()).offset(x: 6, y: -6)
                        }
                    }
                    // over the icon, so the label needs no extra room in the cell
                    .overlay(alignment: .bottom) {
                        if count == 0 {
                            Text("not seen yet").font(.system(size: 11, weight: .semibold)).fixedSize()
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.black.opacity(0.75), in: Capsule())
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
        .onHover { inside in if inside { model.hover(app: slot) } else { model.leave(app: slot) } }
        .accessibilityLabel(count > 0 ? "\(entry.name), \(counted(count, "window"))"
                                      : "\(entry.name), no windows seen yet, opens the app")
    }
}

private struct AppImage: View {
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

    var body: some View {
        if let window = entry.seats[index] {
            let picked = model.cardCursor == index
            let state = [window.minimized ? "minimised" : nil, window.here ? nil : "saved from another desktop"]
                .compactMap { $0 }.joined(separator: ", ")
            // the pointer area stays put while the card lifts, so a card cannot slide out from under the pointer
            Button { model.pick(window, of: entry.app) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    if let preview = model.previews[window.id] {
                        // the picture takes whatever room the title leaves
                        Color.clear.overlay { Image(decorative: preview, scale: 1).resizable().scaledToFit() }
                        Text(window.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(2)
                    } else {
                        AppImage(app: entry.app, size: 32)
                        Text(window.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(4)
                        Spacer(minLength: 0)
                    }
                    if !state.isEmpty {
                        Text(state).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                    }
                }
                .padding(EdgeInsets(top: 22, leading: 7, bottom: 7, trailing: 7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(picked ? pickBlue : Color(white: 0.19), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(picked ? 0.8 : 0.3)))
                .overlay(alignment: .topLeading) {
                    Text("\(index + 1)").font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.black).frame(minWidth: 26, minHeight: 26)
                        .background(.white, in: RoundedRectangle(cornerRadius: 7)).offset(x: -6, y: -8)
                }
                .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
                .rotationEffect(.degrees(picked && lifts ? 0 : tilt))
                .scaleEffect(picked ? (lifts ? 1.07 : 1.03) : 1)
                .offset(y: picked && lifts ? -12 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: picked)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(window.title)
            .onHover { inside in
                if inside { model.stay(); model.cardCursor = index }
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

private struct FanView: View {
    let model: GridModel
    let entry: AppWindows
    let icon: CGRect
    let screen: CGSize
    @State private var bloomed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let seats = entry.seats.count
        let card = seats == 1 ? CGSize(width: 200, height: 180) : CGSize(width: 122, height: 156)
        let spots = (0..<seats).map { fanSpot($0, of: seats) }
        let hand = placeHand(icon: icon, spots: spots.map { CGPoint(x: $0.x, y: $0.y) }, card: card, screen: screen)
        ZStack {
            // the app stays lit on its icon; the pointer passes through to the real one
            AppImage(app: entry.app, size: icon.width).position(x: icon.midX, y: icon.midY).allowsHitTesting(false)
            ForEach(0..<seats, id: \.self) { i in
                SeatView(model: model, entry: entry, index: i, tilt: spots[i].tilt, lifts: true)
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
        .onAppear {
            let cards = spots.map { spot in
                CGRect(x: hand.origin.x + (spot.x - card.width / 2) * hand.scale, y: hand.origin.y + (spot.y - card.height / 2) * hand.scale,
                       width: card.width * hand.scale, height: card.height * hand.scale)
            }
            model.zone = hoverZone(icon: icon, cards: cards.dropFirst().reduce(cards[0]) { $0.union($1) })
            bloomed = true
        }
    }
}

private struct WallView: View {
    let model: GridModel
    let entry: AppWindows
    let icon: CGRect?
    let screen: CGSize
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let columns = wallColumns(screen.width)
        let rows = (entry.seats.count + columns - 1) / columns
        let width = CGFloat(columns) * 200 + CGFloat(columns - 1) * 14 + 36
        // the top edge is fixed, so a new row never moves the cards above it
        let top = max(12, screen.height / 2 - 300)
        let height = min(CGFloat(rows) * 182 + 68, screen.height - top - 12)
        VStack(alignment: .leading, spacing: 0) {
            Text("\(entry.name)  ·  \(counted(entry.windows.count, "window"))")
                .font(.system(size: 16, weight: .semibold)).padding(EdgeInsets(top: 14, leading: 18, bottom: 10, trailing: 18))
            ScrollViewReader { scroll in
                // shortcut: past 3 rows on a small screen the grid scrolls; add paging or filtering if that is common
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(200), spacing: 14), count: columns), spacing: 16) {
                        ForEach(entry.seats.indices, id: \.self) { i in
                            SeatView(model: model, entry: entry, index: i).frame(height: 166).id(i)
                        }
                    }
                    .padding(EdgeInsets(top: 12, leading: 18, bottom: 18, trailing: 18))
                }
                .onChange(of: model.cardCursor) { _, i in
                    if let i { scroll.scrollTo(i) }
                }
            }
        }
        .frame(width: width, height: height)
        .background(Color(white: 0.11).opacity(0.96), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.35)))
        .contentShape(Rectangle())
        .onTapGesture {}
        .onHover { inside in if inside { model.stay() } }
        .onAppear {
            let wall = CGRect(x: (screen.width - width) / 2, y: top, width: width, height: height)
            model.zone = hoverZone(icon: icon ?? wall, cards: wall)
            shown = true
        }
        .scaleEffect(shown ? 1 : 1.02)
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shown)
        .position(x: screen.width / 2, y: top + height / 2)
    }
}
