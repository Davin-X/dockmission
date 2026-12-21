import Foundation
import Testing
@testable import Dockmission

@Test func fanInRowsOfSevenAtMost() {
    #expect(wallPerRow(7) == 7 && wallPerRow(8) == 4 && wallPerRow(18) == 6 && wallPerRow(15) == 5 && wallPerRow(20) == 7 && wallPerRow(22) == 6 && wallPerRow(0) == 0)
    #expect(fanSpot(0, of: 1).x == 0)
    #expect(fanSpot(0, of: 2).x == -fanSpot(1, of: 2).x)
    #expect(fanSpot(0, of: 5).x < fanSpot(1, of: 5).x)
    #expect(fanSpot(0, of: 5).tilt == -fanSpot(4, of: 5).tilt)
    #expect(fanSpot(2, of: 5).y < fanSpot(0, of: 5).y)
}

@Test func dockHandHoldsEveryCard() {
    for count in [1, 3, 7, 8, 14] {
        let hand = dockHand(count: count, screenWidth: 1470)
        let box = CGRect(origin: .zero, size: hand.size)
        #expect(hand.spots.count == count)
        #expect(hand.spots.allSatisfy { box.contains(CGRect(x: $0.center.x - dockCard.width / 2, y: $0.center.y - dockCard.height / 2, width: dockCard.width, height: dockCard.height)) })
    }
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
    // two rows of three: icons read on, cards stop at the row's end
    let full = Array(repeating: true, count: 6)
    #expect(step(from: 2, .right, columns: 3, occupied: full) == 3)
    #expect(step(from: 2, .right, columns: 3, occupied: full, withinRow: true) == 2)
    #expect(step(from: 3, .left, columns: 3, occupied: full, withinRow: true) == 3)
    #expect(step(from: 3, .right, columns: 3, occupied: full, withinRow: true) == 4)
}

@Test func dockCardsSitAboveTheIconAndStayOnScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let size = dockPanelSize(count: 3, columns: 3)
    // Accessibility counts y from the top: this icon is at the bottom of the screen
    let middle = dockPanelFrame(item: CGRect(x: 700, y: 886, width: 60, height: 64), size: size, mainHeight: 956, screen: screen)
    #expect(middle.icon == CGRect(x: 700, y: 6, width: 60, height: 64))
    #expect(middle.panel == CGRect(x: 730 - size.width / 2, y: 82, width: size.width, height: size.height))
    let left = dockPanelFrame(item: CGRect(x: 10, y: 886, width: 60, height: 64), size: size, mainHeight: 956, screen: screen)
    #expect(left.panel.minX == 8)
    let right = dockPanelFrame(item: CGRect(x: 1400, y: 886, width: 60, height: 64), size: size, mainHeight: 956, screen: screen)
    #expect(right.panel.maxX == 1462)
    // many rows stop below the top of the screen and scroll
    let tall = dockPanelFrame(item: CGRect(x: 700, y: 886, width: 60, height: 64),
                              size: dockPanelSize(count: 40, columns: 5), mainHeight: 956, screen: screen)
    #expect(tall.panel.maxY == 948)
}

@Test func dockCardsAndTheLargeViewFitTheScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    #expect(dockColumns(1, width: 1470) == 1)
    #expect(dockColumns(12, width: 1470) == 5)
    #expect(dockColumns(12, width: 800) == 4)
    #expect(dockPanelSize(count: 6, columns: 5).height == dockPanelSize(count: 10, columns: 5).height)
    let cards = CGRect(x: 8, y: 82, width: 256, height: 232)
    let large = peekFrame(above: cards, screen: screen)
    #expect(!large.intersects(cards))
    #expect(large.minX == 8 && large.maxY <= 956)
    // four rows of cards leave no room above them
    #expect(peekFrame(above: CGRect(x: 8, y: 82, width: 1224, height: 802), screen: screen).midY == screen.midY)
}

@Test func aHiddenDockIsNotSlidInYet() {
    #expect(hasSlidIn(CGRect(x: 470, y: 833, width: 103, height: 118), on: CGRect(x: 0, y: 0, width: 1470, height: 956)))
    #expect(!hasSlidIn(CGRect(x: 502, y: 956, width: 58, height: 74), on: CGRect(x: 0, y: 0, width: 1470, height: 956)))
}

@Test func restingOnACardFollowsTheChoice() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let panel = CGRect(x: 400, y: 134, width: 370, height: 180)
    let card = CGRect(x: 412, y: 146, width: 168, height: 128)
    #expect(restFrame(.off, card: card, panel: panel, screen: screen) == nil)
    #expect(restFrame(.large, card: card, panel: panel, screen: screen) == peekFrame(above: panel, screen: screen))
    let zoom = restFrame(.zoom, card: card, panel: panel, screen: screen)
    #expect(zoom == CGRect(x: 328, y: 280, width: 336, height: 256))
    // never over the card, never off screen, nothing without room
    let low = CGRect(x: 10, y: 146, width: 168, height: 128), high = CGRect(x: 10, y: 700, width: 168, height: 128)
    #expect(restFrame(.zoom, card: low, panel: panel, screen: screen)?.minX == 8)
    #expect(restFrame(.zoom, card: high, panel: panel, screen: screen) == nil)
}

@Test func restingLongerStepsFromMediumToLarge() {
    #expect(CardRest.steps.stages.map(\.size) == [.zoom, .large])
    #expect(CardRest.large.stages.map(\.size) == [.large])
    #expect(CardRest.zoom.stages.map(\.size) == [.zoom])
    #expect(CardRest.off.stages.isEmpty)
}

@Test func aSideDockPutsTheCardsBesideTheIconAndOnItsOwnScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956), size = dockPanelSize(count: 3, columns: 3)
    #expect(dockEdge(strip: CGRect(x: 0, y: 100, width: 80, height: 700), screen: screen) == .left)
    #expect(dockEdge(strip: CGRect(x: 1400, y: 100, width: 80, height: 700), screen: screen) == .right)
    #expect(dockEdge(strip: CGRect(x: 200, y: 880, width: 900, height: 76), screen: screen) == .bottom)
    // a hidden side Dock waits past its edge
    #expect(!hasSlidIn(CGRect(x: -70, y: 300, width: 60, height: 60), on: screen))
    #expect(hasSlidIn(CGRect(x: 8, y: 300, width: 60, height: 60), on: screen))
    let left = dockPanelFrame(item: CGRect(x: 8, y: 300, width: 60, height: 60), size: size, mainHeight: 956, screen: screen, edge: .left)
    #expect(left.panel.minX == 80 && left.panel.midY == left.icon.midY)
    let right = dockPanelFrame(item: CGRect(x: 1400, y: 300, width: 60, height: 60), size: size, mainHeight: 956, screen: screen, edge: .right)
    #expect(right.panel.maxX == 1388)
    // near the top the cards slide down to stay on screen
    let top = dockPanelFrame(item: CGRect(x: 8, y: 0, width: 60, height: 60), size: size, mainHeight: 956, screen: screen, edge: .left)
    #expect(top.panel.maxY == 948)
    // a screen above the main one: its icons have negative y, and still land on it
    let above = CGRect(x: 0, y: 956, width: 1920, height: 1080)
    let up = dockPanelFrame(item: CGRect(x: 900, y: -80, width: 60, height: 60), size: size, mainHeight: 956, screen: above)
    #expect(above.contains(up.panel))
}

@Test func crowdedCardsOverlapInsteadOfLeavingTheScreen() {
    #expect(fanSpacing(seats: 7, cardWidth: 122, screenWidth: 1470) == 118)
    let tight = fanSpacing(seats: 14, cardWidth: 122, screenWidth: 1470)
    #expect(tight < 118 && 13 * tight + 122 <= 1410)
    #expect(abs(fanSpot(0, of: 14, spacing: tight).tilt) < abs(fanSpot(0, of: 14).tilt))
}

@Test func aMediumLookStaysBesideTheCards() {
    let screen = CGSize(width: 1470, height: 956)
    let zone = CGRect(x: 300, y: 600, width: 800, height: 300)
    let look = lookFrame(avoiding: zone, screen: screen)
    #expect(!look.intersects(zone) && CGRect(origin: .zero, size: screen).contains(look))
    // a wall taking most of the screen leaves the sides, and the look shrinks to fit
    let wall = CGRect(x: 280, y: 12, width: 910, height: 880)
    let side = lookFrame(avoiding: wall, screen: screen)
    #expect(!side.intersects(wall) && side.width <= 520)
}

@Test func theBlackOfAFullScreenAppIsNotTakenForTheWallpaper() {
    #expect(showsWallpaper(["Display 1 Backstop", "Wallpaper"]))
    #expect(!showsWallpaper(["Wallpaper", "Display 1 Backstop", "Fullscreen Backdrop"]))
    #expect(!showsWallpaper([]))
}

@Test func labelStripLeavesTheNextIconToTheDock() {
    // a resting Dock icon, and its neighbour to the left, as Accessibility gives them on a 956pt screen
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let place = dockPanelFrame(item: CGRect(x: 997, y: 880, width: 56, height: 71), size: CGSize(width: 689, height: 200),
                               mainHeight: 956, screen: screen, gap: dockLabelGap)
    let nextTop = CGPoint(x: 970, y: place.icon.maxY - 1)
    #expect(place.panel.contains(nextTop))
    #expect(!isOverCards(nextTop, panel: place.panel, labelled: true))
    #expect(isOverCards(CGPoint(x: 970, y: place.panel.minY + 100), panel: place.panel, labelled: true))
    // slanting up across the neighbour is on the way to the cards; sliding along the Dock under them, or resting, is not
    let icon = CGPoint(x: 1025, y: 40)
    #expect(isNearingCards(from: icon, to: nextTop, panel: place.panel, labelled: true))
    #expect(!isNearingCards(from: icon, to: CGPoint(x: 950, y: 40), panel: place.panel, labelled: true))
    #expect(!isNearingCards(from: nextTop, to: nextTop, panel: place.panel, labelled: true))
}

@Test func panelsDivideOddSizedDisplaysFromTheTopLeft() {
    let area = CGRect(x: -901, y: 25, width: 901, height: 601)
    let upper = CGRect(x: -901, y: 25, width: 901, height: 300)
    let lower = CGRect(x: -901, y: 325, width: 901, height: 301)
    #expect(PanelLayout.halves.frames(in: area) == [
        CGRect(x: -901, y: 25, width: 450, height: 601),
        CGRect(x: -451, y: 25, width: 451, height: 601)
    ])
    let above = PanelLayout.halves.frames(in: upper)
    let below = PanelLayout.halves.frames(in: lower)
    #expect(PanelLayout.top.frames(in: area) == [upper] + below)
    #expect(PanelLayout.bottom.frames(in: area) == [lower] + above)
    #expect(PanelLayout.quarters.frames(in: area) == above + below)
}

@Test func dropTargetsCoverEveryPanelAndFillRemainingSlotsInOrder() {
    for layout in PanelLayout.allCases {
        let cells = SnapTarget.cells(layout)
        for (index, rect) in cells.enumerated() {
            let target = SnapTarget(layout: layout, index: index)
            #expect(SnapTarget.hit(CGPoint(x: rect.midX, y: rect.midY)) == target)
            #expect(target.order.first == index)
            #expect(target.order.sorted() == Array(cells.indices))
            #expect(Array(target.order.dropFirst()) == cells.indices.filter { $0 != index })
        }
    }
    #expect(SnapTarget.hit(CGPoint(x: 65, y: 12)) == nil)
    #expect(SnapTarget.hit(CGPoint(x: 134, y: 50)) == nil)
    #expect(SnapTarget.hit(CGPoint(x: 370, y: 200)) == nil)
}

@Test func partialLayoutsKeepTheDroppedWindowInItsChosenPanel() {
    let area = CGRect(x: 188, y: 31, width: 1200, height: 800)
    let target = SnapTarget(layout: .bottom, index: 2)
    let frames = target.orderedFrames(in: area)
    #expect(frames[0] == CGRect(x: 788, y: 31, width: 600, height: 400))
    #expect(frames[1] == CGRect(x: 188, y: 431, width: 1200, height: 400))
    #expect(frames[2] == CGRect(x: 188, y: 31, width: 600, height: 400))
    #expect(topLeft(frames[1], primaryHeight: 900) == CGRect(x: 188, y: 69, width: 1200, height: 400))
}
