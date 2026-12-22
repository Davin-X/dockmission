import Foundation
import Testing
@testable import Dockmission

@Test func secondBarOpensOnTheNotchAndStaysWhileThePointerIsNearIt() {
    // a laptop screen placed below and left of the main one
    let screen = CGRect(x: -1470, y: -200, width: 1470, height: 956)
    let left = CGRect(x: 0, y: 0, width: 646, height: 32), right = CGRect(x: 0, y: 0, width: 645, height: 32)
    let zone = notchZone(screen: screen, left: left, right: right)!
    #expect(zone == CGRect(x: -824, y: 724, width: 179, height: 32))
    #expect(notchZone(screen: screen, left: nil, right: nil) == nil)
    // the top row of the screen counts
    #expect(inNotch(CGPoint(x: zone.midX, y: screen.maxY), zone))
    #expect(!inNotch(CGPoint(x: zone.maxX + 1, y: screen.maxY), zone))
    let bar = CGRect(x: zone.midX - 150, y: zone.minY - 64, width: 300, height: 60)
    #expect(keepsBar(CGPoint(x: zone.midX, y: zone.minY - 2), zone: zone, bar: bar))
    #expect(keepsBar(CGPoint(x: bar.minX + 5, y: bar.midY), zone: zone, bar: bar))
    #expect(!keepsBar(CGPoint(x: bar.midX, y: bar.minY - 30), zone: zone, bar: bar))
}

@Test func onlyItemsWithoutRoomBesideTheNotchCountAsHidden() {
    let laptop = CGRect(x: 0, y: 0, width: 1470, height: 956), external = CGRect(x: 1470, y: -124, width: 1920, height: 1080)
    let fits = { (x: CGFloat) in fitsMenuBar(CGPoint(x: x, y: 950), screens: [laptop, external], room: 645) }
    // the same distance from the right edge counts the same on either screen
    #expect(fits(2752) && fits(832))
    #expect(!fits(2623) && !fits(703))
    #expect(!fits(-500))
}
