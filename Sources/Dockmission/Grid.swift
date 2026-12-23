import AppKit
import SwiftUI

let appColumns = 5

let pickBlue = Color(red: 0x3f / 255, green: 0x6f / 255, blue: 0xe8 / 255)

func counted(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

/// Blurs whatever is behind the grid, open windows included.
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
    var openSettings: () -> Void
    var display = CGMainDisplayID()
    @AppStorage(Background.key) private var background = Background.wallpaper
    @State private var wallpaper: CGImage?

    var body: some View {
        GeometryReader { proxy in
            let screen = proxy.size
            let iconSize = max(48, min(max(66, (screen.height - 200) / 4 - 40), screen.width * 0.13, 128))
            ZStack {
                switch WindowPrefs.privacy ? Background.solid : background {
                case .wallpaper:
                    // the blur stays underneath for when there is no picture, as without Screen Recording
                    Backdrop()
                    if let image = wallpaper ?? lastWallpapers[display] {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .frame(width: screen.width, height: screen.height).clipped()
                    }
                    Color.black.opacity(0.25)
                case .blur:
                    Backdrop()
                    Color.black.opacity(0.35)
                case .solid: Color(white: 0.1)
                }
                if model.trusted {
                    icons(screen: screen, iconSize: iconSize)
                        .opacity(model.open == nil ? 1 : 0.6)
                        .animation(.easeOut(duration: 0.18), value: model.open)
                    if let slot = model.open, let entry = model.openApp, !entry.windows.isEmpty {
                        if let frame = model.iconFrames[slot] {
                            // the id is out here so that each app's cards start closed and bloom again
                            FanView(model: model, entry: entry, icon: frame, screen: screen).id(entry.id)
                        }
                    }
                    controls
                        .position(x: screen.width / 2, y: 44)
                        .onChange(of: model.focusTitle) { _, title in
                            if let title, NSWorkspace.shared.isVoiceOverEnabled {
                                AccessibilityNotification.Announcement(title).post()
                            }
                        }
                    Text(model.hint)
                        .font(.system(size: model.searching ? 16 : 12.5, weight: model.searching ? .semibold : .regular))
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.black.opacity(model.searching ? 0.8 : 0.65), in: Capsule())
                        .frame(maxWidth: max(100, screen.width - 320))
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
            // clear of the menu bar and the notch
            .overlay(alignment: .bottomTrailing) { settingsButton.padding(16) }
        }
        .ignoresSafeArea()
        .task { if background == .wallpaper { wallpaper = await captureWallpaper(of: display) } }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                if !model.searching { _ = model.key(0, text: WindowPrefs.search) }
            } label: {
                Label(model.searching ? (model.query.isEmpty ? "Type an app or window title" : model.query) : "Search  \(WindowPrefs.search)", systemImage: "magnifyingglass")
                    .lineLimit(1).frame(maxWidth: 280, alignment: .leading)
            }
            if model.searching {
                Text("\(model.found.count) \(model.found.count == 1 ? "match" : "matches")").monospacedDigit()
                    .accessibilityValue(model.hint)
                    .accessibilityAdjustableAction { direction in
                        model.nextHit(direction == .increment ? 1 : -1)
                    }
            }
            Button { model.refresh() } label: {
                Label(model.refreshing ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
            }.disabled(model.refreshing)
            if WindowPrefs.privacy || !CGPreflightScreenCaptureAccess() {
                Button(WindowPrefs.privacy ? "Private previews" : "Enable previews", action: openSettings)
            }
            Button(model.searching ? "Esc  Exit search" : model.open == nil ? "Esc  Close" : "Esc  Back") { model.escape() }
        }
        .font(.system(size: 14, weight: .medium))
        .buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 10)
        .background(.black.opacity(0.82), in: Capsule())
        .overlay(Capsule().stroke(model.searching ? Color.accentColor : .white.opacity(0.22), lineWidth: 2))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var settingsButton: some View {
        Button(action: openSettings) {
            Label("Settings  ⌘,", systemImage: "gearshape.fill").font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
    }

    private var permission: some View {
        VStack(spacing: 12) {
            Text("Dockmission needs Accessibility access to list and switch windows.")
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
                            Text(entry.unread ? "App busy" : "No windows").font(.system(size: 11, weight: .semibold)).fixedSize()
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.black.opacity(0.75), in: Capsule()).padding(.top, size * 0.22)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screen")) } action: { model.iconFrames[slot] = $0 }
                Text(entry.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    // the wallpaper may be white
                    .shadow(color: .black.opacity(0.9), radius: 2, y: 1)
            }
            .padding(6)
            .background(model.appCursor == slot ? pickBlue.opacity(0.45) : .clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(count == 0 ? "No accessible window yet. Open a window on this desktop, then click Refresh. Check Accessibility in Settings if it stays empty." : entry.name)
        .accessibilityAction(named: "Show windows") { model.choose(app: slot) }
        .snapDrag(count == 1 ? entry.windows.first : nil, app: entry.app)
        .opacity(model.dimmed(slot: slot) ? 0.2 : 1)
        .onHover { inside in if inside { model.hover(app: slot) } else { model.leave(app: slot) } }
        .accessibilityLabel(count > 0 ? "\(entry.name), \(counted(count, "window"))"
                                      : "\(entry.name), no accessible windows, open the app and refresh")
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

@MainActor private var tints: [String: Color] = [:]

/// The average colour of an app's icon, to tint a card that has no picture yet.
@MainActor private func appTint(_ app: NSRunningApplication) -> Color {
    // by app, not by process, so relaunches do not pile up
    let key = app.bundleIdentifier ?? app.localizedName ?? ""
    if let known = tints[key] { return known }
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
    tints[key] = tint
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
            let state = [window.minimized ? "minimised" : nil, window.here ? nil : "other desktop"]
                .compactMap { $0 }.joined(separator: ", ")
            // the pointer area stays put while the card lifts, so a card cannot slide out from under the pointer
            Button { model.click(window, of: entry.app) } label: {
                VStack(spacing: 0) {
                    ZStack {
                        if let preview = model.previews[window.id] {
                            Color.black.opacity(0.3)
                            Image(decorative: preview, scale: 1).resizable().scaledToFit().padding(5)
                        } else {
                            LinearGradient(colors: [appTint(entry.app).opacity(0.55), Color(white: 0.14)], startPoint: .top, endPoint: .bottom)
                            VStack {
                                AppImage(app: entry.app, size: 44)
                                if model.missingPictures.contains(window.id) && !WindowPrefs.privacy {
                                    Text("Preview unavailable").font(.caption2)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(window.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(2)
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
                .overlay { SelectionMark(id: window.id) }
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
            .accessibilityAction(named: "Read full title") { AccessibilityNotification.Announcement(window.title).post() }
            .accessibilityAction(named: "Add or remove from arrangement") { PanelPicker.shared.toggle(window, app: entry.app) }
            .snapDrag(window, app: entry.app)
            .help("\(window.title) · \(model.previewHelp(window))")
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
            let frame = lookFrame(avoiding: zone, screen: screen, size: CGSize(width: 660, height: 480))
            VStack(spacing: 8) {
                if let image = model.largePreview {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    AppImage(app: entry.app, size: 96)
                }
                Text("\(entry.name): \(window.title)").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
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
                    Text("\(entry.name): \(window.title)").font(.system(size: 17, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: screen.width * 0.9, maxHeight: screen.height * 0.86)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let seats = model.fanPlaces(entry)
        let capped = seats < entry.seats.count
        let card = seats == 1 ? CGSize(width: 290, height: 220) : CGSize(width: 176, height: 174)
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
                    if capped && i == seats - 1 {
                        MoreCard(count: entry.seats.dropFirst(i).compactMap { $0 }.count).onTapGesture { model.showsAll = true }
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
        .onChange(of: model.showsAll) { _, _ in setZone() }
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
