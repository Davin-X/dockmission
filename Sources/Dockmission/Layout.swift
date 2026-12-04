import Foundation

// Ported from design/index.html. Windows are held like a hand, in rows of seven at most.
// Empty seats count, so closing a window never switches the layout.

/// Cards in each row of a hand: rows of seven at most, shared evenly, so 18 windows are three rows of six.
func wallPerRow(_ seats: Int) -> Int { let rows = max(1, (seats + 6) / 7); return (seats + rows - 1) / max(1, rows) }

/// Dock cards are all one size, mostly picture, so the panel never jumps when a picture arrives.
let dockCard = CGSize(width: 168, height: 128)

/// As many cards across as fit, five at most.
func dockColumns(_ count: Int, width: CGFloat) -> Int { max(1, min(count, 5, Int((width - 30) / (dockCard.width + 10)))) }

func dockPanelSize(count: Int, columns: Int) -> CGSize {
    let rows = (count + columns - 1) / columns
    return CGSize(width: CGFloat(columns) * (dockCard.width + 10) + 14, height: CGFloat(rows) * (dockCard.height + 10) + 42)
}

/// Past this many windows the Dock lists them in a scrolling grid instead of a hand, which would not fit above the Dock.
let dockHandMost = 14
/// Extra room under a fan of cards for the app's label.
let dockLabelRoom: CGFloat = 22
/// How far above its icon the label's point ends; a little into the icon's frame, so the two look joined.
let dockLabelGap: CGFloat = -10
/// Whether the pointer is on the cards. The label's strip does not count: it lies over the tops of the icons,
/// where the Dock must still be heard when the pointer moves on to another app.
func isOverCards(_ point: CGPoint, panel: CGRect, labelled: Bool) -> Bool {
    panel.contains(point) && (!labelled || point.y >= panel.minY + dockLabelRoom)
}

/// Whether the pointer has come nearer the cards, as on a slanting way to one across the neighbouring icons.
func isNearingCards(from: CGPoint, to: CGPoint, panel: CGRect, labelled: Bool) -> Bool {
    let strip = labelled ? dockLabelRoom : 0
    func away(_ p: CGPoint) -> CGFloat {
        hypot(max(panel.minX - p.x, 0, p.x - panel.maxX), max(panel.minY + strip - p.y, 0, p.y - panel.maxY))
    }
    return away(from) - away(to) > 3
}

/// Dock cards fanned like the grid's hand, in rows of seven at most: the panel's size, and each card's centre and tilt
/// within it (y down). Windows are numbered 0... in the order shown.
func dockHand(count: Int, screenWidth: CGFloat) -> (size: CGSize, spots: [(center: CGPoint, tilt: Double)]) {
    let perRow = wallPerRow(count), rows = (count + perRow - 1) / max(1, perRow), margin: CGFloat = 16, gap: CGFloat = 24
    let spacing = fanSpacing(seats: perRow, cardWidth: dockCard.width, screenWidth: screenWidth)
    let width = CGFloat(perRow - 1) * spacing + dockCard.width + 48
    let dip = fanSpot(0, of: perRow, spacing: spacing).y
    let size = CGSize(width: width, height: 2 * margin + dockCard.height + CGFloat(rows - 1) * (dockCard.height + gap) + dip)
    let spots = (0..<count).map { i -> (center: CGPoint, tilt: Double) in
        let row = i / perRow, spot = fanSpot(i % perRow, of: min(perRow, count - row * perRow), spacing: spacing)
        return (CGPoint(x: width / 2 + spot.x, y: margin + dockCard.height / 2 + CGFloat(row) * (dockCard.height + gap) + spot.y), spot.tilt)
    }
    return (size, spots)
}

/// Where a window is shown large: above the cards, so it never covers the one pointed at. Many rows of cards leave
/// no room above, and then it goes over the middle of the screen, as clicks pass through it anyway.
func peekFrame(above panel: CGRect, screen: CGRect) -> CGRect {
    let width = min(900, screen.width * 0.7), height = min(560, screen.maxY - panel.maxY - 20)
    guard height >= 220 else {
        let tall = min(560, screen.height * 0.6)
        return CGRect(x: screen.midX - width / 2, y: screen.midY - tall / 2, width: width, height: tall)
    }
    let x = max(screen.minX + 8, min(panel.midX - width / 2, screen.maxX - width - 8))
    return CGRect(x: x, y: panel.maxY + 10, width: width, height: height)
}

/// Where a medium look goes in the grid (y down): beside the cards, never over them. Takes the side with the most room,
/// shrinking to fit it.
func lookFrame(avoiding zone: CGRect, screen: CGSize, size: CGSize = CGSize(width: 520, height: 380)) -> CGRect {
    let gap: CGFloat = 8, hint: CGFloat = 40
    let sides = [CGRect(x: 0, y: 0, width: screen.width, height: zone.minY - gap),
                 CGRect(x: 0, y: zone.maxY + gap, width: screen.width, height: screen.height - zone.maxY - gap - hint),
                 CGRect(x: 0, y: 0, width: zone.minX - gap, height: screen.height),
                 CGRect(x: zone.maxX + gap, y: 0, width: screen.width - zone.maxX - gap, height: screen.height)]
    func scale(_ r: CGRect) -> CGFloat { max(0, min(1, r.width / size.width, r.height / size.height)) }
    let room = sides.max { scale($0) < scale($1) }!
    let fit = CGSize(width: size.width * scale(room), height: size.height * scale(room))
    return CGRect(x: room.midX - fit.width / 2, y: room.midY - fit.height / 2, width: fit.width, height: fit.height)
}

/// What resting on a Dock card does, chosen in Settings.
enum CardRest: String, CaseIterable {
    case steps, large, zoom, off
    var title: String {
        switch self {
        case .steps: "Medium, then large"
        case .large: "Large preview"
        case .zoom: "Medium preview"
        case .off: "Off"
        }
    }
    /// The previews to show one after another, each after resting that many seconds more.
    var stages: [(wait: Double, size: CardRest)] {
        switch self {
        case .steps: [(0.5, .zoom), (1, .large)]
        case .large, .zoom: [(0.5, self)]
        case .off: []
        }
    }
    static let key = "dockCardRest"
    static var chosen: CardRest { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .steps }
}

/// Where the window is shown while the pointer rests on `card`; nil to show nothing. Window coordinates, y up.
func restFrame(_ rest: CardRest, card: CGRect, panel: CGRect, screen: CGRect) -> CGRect? {
    switch rest {
    case .off, .steps: return nil
    case .large: return peekFrame(above: panel, screen: screen)
    case .zoom:
        // above the card, so its buttons stay in reach; less than card height is no zoom at all
        let width = dockCard.width * 2, height = min(dockCard.height * 2, screen.maxY - card.maxY - 14)
        guard height >= dockCard.height else { return nil }
        let x = max(screen.minX + 8, min(card.midX - width / 2, screen.maxX - width - 8))
        return CGRect(x: x, y: card.maxY + 6, width: width, height: height)
    }
}

enum DockEdge { case bottom, left, right }

/// Which edge the Dock is on. Both are as Accessibility gives them, so a hidden Dock still sits past its edge.
func dockEdge(strip: CGRect, screen: CGRect) -> DockEdge {
    strip.width > strip.height ? .bottom : strip.midX < screen.midX ? .left : .right
}

/// False while a hidden Dock is still off its screen or sliding in. Both are as Accessibility gives them.
func hasSlidIn(_ item: CGRect, on screen: CGRect) -> Bool { screen.insetBy(dx: -1, dy: -1).contains(item) }

/// Where the cards go beside a Dock icon: above a bottom Dock, else next to a side one. `item` is as Accessibility
/// gives it, y down from the top of the main screen (`mainHeight` tall); the result and `screen` are window
/// coordinates, y up.
func dockPanelFrame(item: CGRect, size: CGSize, mainHeight: CGFloat, screen: CGRect,
                    edge: DockEdge = .bottom, gap: CGFloat = 12) -> (icon: CGRect, panel: CGRect) {
    let icon = CGRect(x: item.minX, y: mainHeight - item.maxY, width: item.width, height: item.height)
    let width = min(size.width, screen.width - 16)
    if edge == .bottom {
        let bottom = icon.maxY + gap
        let x = max(screen.minX + 8, min(icon.midX - width / 2, screen.maxX - width - 8))
        return (icon, CGRect(x: x, y: bottom, width: width, height: min(size.height, screen.maxY - bottom - 8)))
    }
    let height = min(size.height, screen.height - 16)
    let x = edge == .left ? icon.maxX + 12 : icon.minX - 12 - width
    let y = max(screen.minY + 8, min(icon.midY - height / 2, screen.maxY - height - 8))
    return (icon, CGRect(x: max(screen.minX + 8, x), y: y, width: width, height: height))
}

/// How far apart fanned cards are: 118, less when that would not fit across the screen, so that they overlap.
func fanSpacing(seats: Int, cardWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
    seats < 2 ? 118 : max(30, min(118, (screenWidth - 60 - cardWidth) / CGFloat(seats - 1)))
}

/// Window 1 on the left, evenly spaced, the ends dipping and tilting outward; less so when crowded.
func fanSpot(_ i: Int, of seats: Int, spacing: CGFloat = 118) -> (x: CGFloat, y: CGFloat, tilt: Double) {
    let k = CGFloat(i) - CGFloat(seats - 1) / 2, ease = spacing / 118
    return (k * spacing, k * k * 4.5 * ease, Double(k) * 3 * Double(ease))
}

/// The cards go above the app icon, else below, else wherever they fit; sideways they slide to stay on screen.
/// A card ends up at `origin + spot * scale`.
func placeHand(icon: CGRect, spots: [CGPoint], card: CGSize, screen: CGSize) -> (origin: CGPoint, scale: CGFloat) {
    let cx = icon.midX, cy = icon.midY, pad: CGFloat = 14
    let xs = spots.map(\.x), ys = spots.map(\.y)
    let minX = (xs.min() ?? 0) - card.width / 2 - pad, maxX = (xs.max() ?? 0) + card.width / 2 + pad
    let minY = (ys.min() ?? 0) - card.height / 2 - 20, maxY = (ys.max() ?? 0) + card.height / 2 + 8
    let scale = min(1, screen.width / (maxX - minX), screen.height / (maxY - minY))
    func within(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(v, high)) }
    let ox = within(cx, -minX * scale, screen.width - maxX * scale) - cx
    let over = spots.filter { abs(ox + $0.x * scale) < (card.width * scale + icon.width) / 2 }
    let lowest = over.map(\.y).max() ?? 0
    let above = -(icon.width / 2 + 14) - (lowest + card.height / 2) * scale
    let below = icon.width / 2 + 32 - minY * scale - 14
    let fitsAbove = cy + above + minY * scale >= 0, fitsBelow = cy + below + maxY * scale <= screen.height
    let wanted = fitsAbove || (!fitsBelow && cy > screen.height / 2) ? above : below
    let oy = within(cy + wanted, -minY * scale, screen.height - maxY * scale) - cy
    return (CGPoint(x: cx + ox, y: cy + oy), scale)
}

/// The icon, its cards and everything between them: the pointer may roam here without closing the cards.
func hoverZone(icon: CGRect, cards: CGRect) -> CGRect { icon.union(cards).insetBy(dx: -24, dy: -24) }

/// Every typed word must appear in the app name or window title.
func matches(_ query: String, _ text: String) -> Bool {
    query.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
}

/// Whether another digit could still reach a different window, so typing is worth waiting for.
func longer(_ digits: String, _ numbers: [Int]) -> Bool {
    numbers.contains { String($0) != digits && String($0).hasPrefix(digits) }
}

/// A is the first place in the grid. Window places keep their letter when a window closes; app places close up when an app has no windows.
// shortcut: A-Z reach 26 places; search covers the rest, add two-letter keys if that is not enough.
func letterPlace(_ text: String) -> Int? {
    guard text.count == 1, let c = text.lowercased().first?.asciiValue, (97...122).contains(c) else { return nil }
    return Int(c) - 97
}

enum Arrow { case left, right, up, down }

/// The next occupied place for an arrow key. Empty places are skipped; with nowhere to go it stays put.
func step(from: Int?, _ arrow: Arrow, columns: Int, occupied: [Bool], withinRow: Bool = false) -> Int? {
    let filled = occupied.indices.filter { occupied[$0] }
    guard let from else { return filled.first }
    switch arrow {
    case .left, .right:
        // the app icons read on into the next row; cards stop at the end of theirs
        let next = arrow == .left ? filled.last { $0 < from } : filled.first { $0 > from }
        guard let next, !withinRow || next / columns == from / columns else { return from }
        return next
    case .up, .down:
        // the nearest row that way with something in it, then the nearest column
        let row = from / columns, column = from % columns
        let ahead = filled.filter { arrow == .up ? $0 / columns < row : $0 / columns > row }
        return ahead.min { (abs($0 / columns - row), abs($0 % columns - column)) < (abs($1 / columns - row), abs($1 % columns - column)) } ?? from
    }
}
