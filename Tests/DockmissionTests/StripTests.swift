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
