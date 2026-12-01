import Foundation

// Ported from design/index.html. Up to 7 seats are held like a hand, from 8 a still grid.
// Empty seats count, so closing a window never switches the layout.
func isWall(_ seats: Int) -> Bool { seats > 7 }

/// Depends only on the screen width, so a new window never moves a card.
func wallColumns(_ width: CGFloat) -> Int { max(1, min(5, Int((width - 50) / 214))) }

/// Window 1 on the left, evenly spaced, the ends dipping and tilting outward.
func fanSpot(_ i: Int, of seats: Int) -> (x: CGFloat, y: CGFloat, tilt: Double) {
    let k = CGFloat(i) - CGFloat(seats - 1) / 2
    return (k * 118, k * k * 4.5, Double(k) * 3)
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

/// A is the first place in the grid. Empty places keep their letter, so a quit app moves nobody's.
// shortcut: A-Z reach 26 places; search covers the rest, add two-letter keys if that is not enough.
func letterPlace(_ text: String) -> Int? {
    guard text.count == 1, let c = text.lowercased().first?.asciiValue, (97...122).contains(c) else { return nil }
    return Int(c) - 97
}

enum Arrow { case left, right, up, down }

/// The next occupied place for an arrow key. Empty places are skipped; with nowhere to go it stays put.
func step(from: Int?, _ arrow: Arrow, columns: Int, occupied: [Bool]) -> Int? {
    let filled = occupied.indices.filter { occupied[$0] }
    guard let from else { return filled.first }
    switch arrow {
    case .left: return filled.last { $0 < from } ?? from
    case .right: return filled.first { $0 > from } ?? from
    case .up, .down:
        // the nearest row that way with something in it, then the nearest column
        let row = from / columns, column = from % columns
        let ahead = filled.filter { arrow == .up ? $0 / columns < row : $0 / columns > row }
        return ahead.min { (abs($0 / columns - row), abs($0 % columns - column)) < (abs($1 / columns - row), abs($1 % columns - column)) } ?? from
    }
}
