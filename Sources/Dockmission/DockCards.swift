import SwiftUI

/// An app's windows as picture-first cards, in seat order. The pointer is followed by position (see `DockPreviews`),
/// so each card reports where it is.
struct DockCards: View {
    let model: GridModel
    let entry: AppWindows
    let columns: Int
    /// Each card's centre and tilt when they are fanned out; nil for the scrolling grid.
    let hand: [(center: CGPoint, tilt: Double)]?
    /// Windows left out of the hand, shown as a last "+ more" card; 0 when all are there.
    let more: Int
    /// Where the icon is under a fan, from the panel's left, and the panel's width; nil for no label.
    let label: (at: CGFloat, width: CGFloat)?
    let expand: () -> Void
    let close: (Window) -> Void
    let minimise: (Window) -> Void
    /// Where a card is, from the panel's top left.
    let placed: (Int, CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let hand { fan(hand) } else { grid }
    }

    private func fan(_ hand: [(center: CGPoint, tilt: Double)]) -> some View {
        let all = entry.seats.indices.filter { entry.seats[$0] != nil }
        let shown = more > 0 ? Array(all.prefix(hand.count - 1)) : all
        return ZStack(alignment: .topLeading) {
            if more > 0 {
                Button(action: expand) { MoreCard(count: more) }
                    .buttonStyle(.plain)
                    .frame(width: dockCard.width, height: dockCard.height)
                    .rotationEffect(.degrees(hand[hand.count - 1].tilt))
                    .position(hand[hand.count - 1].center)
            }
            ForEach(Array(shown.enumerated()), id: \.element) { place, seat in
                if let window = entry.seats[seat] {
                    let picked = model.cardCursor == seat
                    card(window, seat: seat)
                        .rotationEffect(.degrees(picked ? 0 : hand[place].tilt))
                        .position(hand[place].center)
                        .zIndex(picked ? 1 : 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottomLeading) { if let label { owner(label.at, width: label.width) } }
        .coordinateSpace(.named("dock"))
    }

    /// Ties the cards to their app, also once the pointer has left the Dock and the icon has shrunk back.
    private func owner(_ at: CGFloat, width: CGFloat) -> some View {
        let fill = Color(white: 0.11)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                AppImage(app: entry.app, size: 22)
                Text(entry.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.leading, 5).padding(.trailing, 11).frame(height: 30)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.3)))
            // centred on the icon, but never past the panel's sides
            .alignmentGuide(.leading) { -max(0, min(at - $0.width / 2, width - $0.width)) }
            Path { $0.addLines([.zero, CGPoint(x: 16, y: 0), CGPoint(x: 8, y: 8)]) }
                .fill(fill).frame(width: 16, height: 8)
                .alignmentGuide(.leading) { _ in 8 - at }
        }
        .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
        .allowsHitTesting(false)
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(height: 18)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(dockCard.width), spacing: 10), count: columns), spacing: 10) {
                    // empty seats are left out: nothing here is picked by number
                    ForEach(entry.seats.indices.filter { entry.seats[$0] != nil }, id: \.self) { seat in
                        if let window = entry.seats[seat] { card(window, seat: seat) }
                    }
                }
                // room for the pointed card to grow without being cut off
                .padding(5)
            }
            .padding(-5)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.11).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.3)))
        .coordinateSpace(.named("dock"))
    }

    private func card(_ window: Window, seat: Int) -> some View {
        let picked = model.cardCursor == seat
        let state = [window.minimized ? "minimised" : nil, window.here ? nil : "other desktop"]
            .compactMap { $0 }.joined(separator: ", ")
        return Button { model.click(window, of: entry.app) } label: {
            VStack(spacing: 4) {
                Text(window.title).font(.system(size: 11, weight: .medium)).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                Color.clear
                    .overlay {
                        if let preview = model.previews[window.id] {
                            Image(decorative: preview, scale: 1).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        } else {
                            AppImage(app: entry.app, size: 44)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if !state.isEmpty {
                            Text(state).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.75), in: Capsule())
                        }
                    }
            }
            .padding(5)
            .frame(width: dockCard.width, height: dockCard.height)
            .overlay { SelectionMark(id: window.id) }
            .background(picked ? pickBlue : Color(white: 0.2), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.18)))
            .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .snapDrag(window, app: entry.app)
        .help("\(window.title) · \(model.previewHelp(window))")
        .accessibilityLabel("\(entry.name): \(window.title)\(state.isEmpty ? "" : ", \(state)")")
        // the round buttons show only under the pointer, so VoiceOver gets the same actions from the card
        .accessibilityAction(named: "Close window") { close(window) }
        .accessibilityAction(named: "Minimise window") { if !window.minimized { minimise(window) } }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                control("xmark", Color(red: 1, green: 0.37, blue: 0.34), "Close \(window.title)") { close(window) }
                // a click on the card already brings a minimised window back
                if !window.minimized {
                    control("minus", Color(red: 1, green: 0.74, blue: 0.18), "Minimise \(window.title)") { minimise(window) }
                }
            }
            // over the picture's corner, leaving the title its whole line
            .padding(.top, 31)
            .padding(.leading, 9)
            .opacity(picked ? 1 : 0)
            // an unseen button must never close a window
            .allowsHitTesting(picked)
        }
        // slight, so it stays clear of its neighbours
        .scaleEffect(picked ? 1.05 : 1)
        .animation(still ? nil : .easeOut(duration: 0.12), value: picked)
        // outside the growth, so the pointer's target never changes
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("dock")) } action: { placed(seat, $0) }
    }

    private func control(_ symbol: String, _ colour: Color, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .heavy)).foregroundStyle(.black.opacity(0.75))
                .frame(width: 20, height: 20).background(colour, in: Circle())
                .shadow(color: .black.opacity(0.6), radius: 3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// One window shown large over its Dock cards.
struct PeekView: View {
    let image: CGImage
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
            Text(title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color(white: 0.11).opacity(0.96), in: RoundedRectangle(cornerRadius: 16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}
