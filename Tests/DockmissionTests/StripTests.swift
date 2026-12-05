import CoreGraphics
import Testing
@testable import Dockmission

@Test func anAppOnTheStageKeepsItAndAnyOtherTakesItOver() {
    #expect(nextStage([1, 2], front: 2) == [1, 2])
    #expect(nextStage([1, 2], front: 3) == [3])
}

@Test func theStripShowsTheLastUsedFirst() {
    #expect(recentFirst([3, 1, 9], listed: [1, 2, 3, 4]) == [3, 1, 2, 4])
    // an app's windows: the one last in front leads its stack, unless it has gone
    #expect(recentFirst([7], listed: [5, 6, 7]) == [7, 5, 6])
    #expect(recentFirst([9], listed: [5, 6]) == [5, 6])
}

@Test func theStripComesOutAtTheEdgeAndStaysWhileThePointerIsOnIt() {
    let strip = CGRect(x: 0, y: 100, width: 156, height: 300)
    let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
    #expect(stripShows(false, pointer: CGPoint(x: 0, y: 580), screen: screen, strip: strip))
    #expect(stripShows(true, pointer: CGPoint(x: 0, y: 580), screen: screen, strip: strip))
    #expect(!stripShows(true, pointer: CGPoint(x: 100, y: 580), screen: screen, strip: strip))
    #expect(stripShows(false, pointer: CGPoint(x: 0, y: 200), screen: screen, strip: strip))
    #expect(!stripShows(false, pointer: CGPoint(x: 50, y: 200), screen: screen, strip: strip))
    #expect(stripShows(true, pointer: CGPoint(x: 150, y: 200), screen: screen, strip: strip))
    #expect(!stripShows(true, pointer: CGPoint(x: 300, y: 200), screen: screen, strip: strip))
    #expect(!stripShows(false, pointer: CGPoint(x: -500, y: 200), screen: screen, strip: strip))
}

@Test func theStripWidthStaysWithinItsLimits() {
    #expect(clampedStripWidth(20) == 110)
    #expect(clampedStripWidth(200) == 200)
    #expect(clampedStripWidth(900) == 300)
}

@Test func aWindowUnderTheStripIsMovedAndShrunkToFit() {
    let free = CGRect(x: 156, y: 25, width: 844, height: 700)
    #expect(fit(CGRect(x: 0, y: 100, width: 400, height: 300), into: free) == CGRect(x: 156, y: 100, width: 400, height: 300))
    #expect(fit(CGRect(x: 0, y: 0, width: 1000, height: 900), into: free) == free)
}

@Test func aDroppedWindowLandsUnderThePointerAndOnScreen() {
    let area = CGRect(x: 0, y: 30, width: 1000, height: 700), size = CGSize(width: 400, height: 300)
    #expect(dropped(size, at: CGPoint(x: 500, y: 200), into: area) == CGRect(x: 300, y: 186, width: 400, height: 300))
    #expect(dropped(size, at: CGPoint(x: 990, y: 720), into: area) == CGRect(x: 600, y: 430, width: 400, height: 300))
}

@Test func theSwitcherGoesRoundAtEitherEnd() {
    #expect(wrapped(0, by: 1, count: 3) == 1)
    #expect(wrapped(2, by: 1, count: 3) == 0)
    #expect(wrapped(0, by: -1, count: 3) == 2)
    #expect(wrapped(-1, by: 1, count: 3) == 0)
    #expect(wrapped(0, by: -1, count: 1) == 0)
}

@Test func aGroupComesBackWholeAndShowsAsOne() {
    // 1 and 2 were put together: leaving keeps the group, and either brings both back
    let groups = regrouped([], stage: [1, 2])
    #expect(regrouped(groups, stage: [3]) == [[1, 2]])
    #expect(nextStage([3], front: 2, groups: groups) == [1, 2])
    // an app moved into another group leaves its old one, which with one app is no group
    #expect(regrouped(groups, stage: [2, 3]) == [[2, 3]])
    // a card dropped onto a group in the strip joins it
    #expect(regrouped(groups, stage: [1, 2, 3]) == [[1, 2, 3]])
    #expect(stripUnits([3, 2, 4, 1], groups: groups) == [[3], [2, 1], [4]])
    // each app's leading window comes first, so one step goes to the other app
    #expect(stacked([[10, 11], [20]]) == [10, 20, 11])
}

@Test func aDroppedCardGroupsJoinsTheStageOrDoesNothing() {
    #expect(cardDrop(1, onto: [2], stage: [3]) == .group)
    #expect(cardDrop(1, onto: [3, 4], stage: [3]) == .beside)
    // onto itself or its own group, and the stage's card dragged
    #expect(cardDrop(1, onto: [1, 2], stage: [3]) == .nothing)
    #expect(cardDrop(3, onto: [2], stage: [3]) == .nothing)
}

@Test func appsReadAgainReplaceTheirOldEntries() {
    struct Entry: Identifiable, Equatable { let id: Int, windows: Int }
    let old = [Entry(id: 1, windows: 1), Entry(id: 2, windows: 1), Entry(id: 3, windows: 1)]
    // 2 has a new window, 3 was read and has none left, 4 is new, 1 was not read
    let now = updated(old, with: [Entry(id: 4, windows: 1), Entry(id: 2, windows: 2)], read: [2, 3, 4])
    #expect(now == [Entry(id: 1, windows: 1), Entry(id: 2, windows: 2), Entry(id: 4, windows: 1)])
}

@Test func aQuickTapLandsOnTheNextTileOrWindow() {
    #expect(tabTarget(count: 3, onStage: true) == 1)
    // the desktop in front: the first tile is the way back
    #expect(tabTarget(count: 3, onStage: false) == 0)
    #expect(tabTarget(count: 1, onStage: true) == nil)
    // three windows: tap after tap reaches each
    #expect(windowAfter(4, in: [4, 7, 9]) == 1)
    #expect(windowAfter(7, in: [4, 7, 9]) == 2)
    #expect(windowAfter(9, in: [4, 7, 9]) == 0)
    #expect(windowAfter(nil, in: [4, 7]) == 0)
    #expect(windowAfter(4, in: [4]) == nil)
}

@Test func theStripIsCentredAndStaysOnScreen() {
    let area = CGRect(x: 0, y: 0, width: 800, height: 600)
    #expect(stripSpan(2, tile: 100, area: area) == (200, 200))
    #expect(stripSpan(7, tile: 100, area: area) == (0, 600))
}

@Test func theWindowPreviewsFitTheScreen() {
    let area = CGSize(width: 1440, height: 800)
    #expect(previewLayout(2, area: area).columns == 2)
    #expect(previewLayout(9, area: area).columns == 4)
    // three rows fit; more are scrolled to
    #expect(previewLayout(9, area: area).size.height == 588)
    #expect(previewLayout(40, area: area).size.height == 800)
    #expect(previewLayout(3, area: CGSize(width: 200, height: 800)).columns == 1)
}

@Test func thePreviewsSitBesideTheirCard() {
    let area = CGRect(x: 0, y: 0, width: 1440, height: 800), strip = CGRect(x: 0, y: 100, width: 150, height: 600)
    let room = besideStrip(strip, area: area), size = CGSize(width: 300, height: 200)
    func at(_ row: Int) -> CGRect { previewFrame(size, middle: tileMiddle(row, strip: strip, tile: 100), room: room) }
    #expect(at(2) == CGRect(x: 158, y: 350, width: 300, height: 200))
    // kept on screen at the top
    #expect(previewFrame(CGSize(width: 300, height: 400), middle: 650, room: room).maxY == 800)
    // a card below what fits counts as the strip's last
    #expect(at(20) == at(5))
}

@Test func theStripStaysOutUnderItsPreviews() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), strip = CGRect(x: 0, y: 100, width: 150, height: 600)
    let previews = CGRect(x: 158, y: 300, width: 500, height: 200), over = CGPoint(x: 500, y: 400)
    #expect(stripShows(true, pointer: over, screen: screen, strip: strip, previews: previews))
    #expect(!stripShows(true, pointer: over, screen: screen, strip: strip))
    #expect(!stripShows(false, pointer: over, screen: screen, strip: strip, previews: previews))
}

@Test func otherMonitorsAreReckonedFromThePrimary() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let from = CGPoint(x: 40, y: 400)
    #expect(leftOffEdge(from: from, to: CGPoint(x: -30, y: 400), screen: screen))
    #expect(!leftOffEdge(from: from, to: CGPoint(x: 10, y: 400), screen: screen))
    #expect(!leftOffEdge(from: CGPoint(x: -30, y: 400), to: CGPoint(x: -60, y: 400), screen: screen))
    #expect(!leftOffEdge(from: from, to: CGPoint(x: -30, y: 1200), screen: screen))
    // above the primary is negative; to the right is only further along
    #expect(topLeft(CGRect(x: 0, y: 900, width: 1440, height: 800), primaryHeight: 900).minY == -800)
    #expect(topLeft(CGRect(x: 1440, y: 0, width: 800, height: 600), primaryHeight: 900) == CGRect(x: 1440, y: 300, width: 800, height: 600))
}
