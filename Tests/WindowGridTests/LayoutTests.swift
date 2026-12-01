import Foundation
import Testing
@testable import WindowGrid

@Test func fanUpToSevenThenGrid() {
    #expect(!isWall(7) && isWall(8))
    #expect(wallColumns(1440) == 5 && wallColumns(600) == 2 && wallColumns(320) == 1)
    #expect(fanSpot(0, of: 1).x == 0)
    #expect(fanSpot(0, of: 2).x == -fanSpot(1, of: 2).x)
    #expect(fanSpot(0, of: 5).x < fanSpot(1, of: 5).x)
    #expect(fanSpot(0, of: 5).tilt == -fanSpot(4, of: 5).tilt)
    #expect(fanSpot(2, of: 5).y < fanSpot(0, of: 5).y)
}

@Test func fanStaysOnScreen() {
    let screen = CGSize(width: 1440, height: 900), card = CGSize(width: 122, height: 156)
    let spots = (0..<7).map { CGPoint(x: fanSpot($0, of: 7).x, y: fanSpot($0, of: 7).y) }
    for x in [0.0, 656, 1312] {
        for y in [0.0, 386, 772] {
            let hand = placeHand(icon: CGRect(x: x, y: y, width: 128, height: 128), spots: spots, card: card, screen: screen)
            for spot in spots {
                let cx = hand.origin.x + spot.x * hand.scale, cy = hand.origin.y + spot.y * hand.scale
                #expect(cx - 61 * hand.scale >= 0 && cx + 61 * hand.scale <= screen.width)
                #expect(cy - 78 * hand.scale >= 0 && cy + 78 * hand.scale <= screen.height)
            }
        }
    }
}

@Test func searchAndNumberRules() {
    #expect(matches(" chrome INV ", "Chrome Invoice, November") && !matches("chrome git", "Chrome Invoice") && matches("", "x"))
    #expect(longer("1", [1, 12]) && !longer("2", [1, 2, 12]) && !longer("12", [1, 12]) && !longer("1", [1, 2, 9]))
    #expect(letterPlace("a") == 0 && letterPlace("C") == 2 && letterPlace("z") == 25)
    #expect(letterPlace("1") == nil && letterPlace("/") == nil && letterPlace("é") == nil && letterPlace("") == nil)
}

@Test func arrowsSkipEmptyPlaces() {
    // two rows of five; places 1, 5 and 7 are empty
    let places = [true, false, true, true, true, false, true, false, true]
    #expect(step(from: nil, .right, columns: 5, occupied: places) == 0)
    #expect(step(from: 0, .right, columns: 5, occupied: places) == 2)
    #expect(step(from: 2, .left, columns: 5, occupied: places) == 0)
    #expect(step(from: 0, .left, columns: 5, occupied: places) == 0)
    #expect(step(from: 2, .down, columns: 5, occupied: places) == 6)
    #expect(step(from: 6, .up, columns: 5, occupied: places) == 0 || step(from: 6, .up, columns: 5, occupied: places) == 2)
    #expect(step(from: 3, .up, columns: 5, occupied: places) == 3)
    #expect(step(from: nil, .down, columns: 5, occupied: [false, false]) == nil)
}
