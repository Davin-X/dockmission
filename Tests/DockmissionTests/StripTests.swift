import CoreGraphics
import Testing
@testable import Dockmission

@Test func anAppOnTheStageKeepsItAndAnyOtherTakesItOver() {
    #expect(nextStage([1, 2], front: 2) == [1, 2])
    #expect(nextStage([1, 2], front: 3) == [3])
}

@Test func theStripShowsTheLastUsedFirstAndNeverTheStage() {
    #expect(stripOrder([3, 1, 9], listed: [1, 2, 3, 4], stage: [3]) == [1, 2, 4])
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
    #expect(stripUnits([3, 2, 4, 1], groups: groups) == [[3], [2, 1], [4]])
    // each app's leading window comes first, so one step goes to the other app
    #expect(stacked([[10, 11], [20]]) == [10, 20, 11])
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

@Test func theSwitchersOwnTileGoesOnTopAndMovesNoOther() {
    let area = CGRect(x: 0, y: 0, width: 800, height: 600)
    let strip = stripSpan(2, above: 0, tile: 100, area: area)
    let switching = stripSpan(3, above: 1, tile: 100, area: area)
    #expect(strip == (200, 200))
    #expect(switching == (200, 300))
    // with no room above, it stays on screen
    #expect(stripSpan(7, above: 1, tile: 100, area: area) == (0, 600))
}
