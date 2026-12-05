import CoreGraphics
import Testing
@testable import Dockmission

@Test func aWindowIsMatchedOnlyWhenSure() {
    let full = CGRect(x: 0, y: 33, width: 1470, height: 923)
    let small = CGRect(x: 100, y: 100, width: 600, height: 400)
    let all = [(frame: full, title: "A", onScreen: false), (frame: small, title: "B", onScreen: false),
               (frame: full, title: "C", onScreen: false), (frame: full, title: "C", onScreen: true)]
    func match(_ frame: CGRect, _ title: String, visible: Bool = false) -> Int? {
        matchWindow(frame: frame, title: title, visible: visible, among: all)
    }
    // the place alone is enough when only one window is there
    #expect(match(small.offsetBy(dx: 1, dy: 0), "renamed") == 1)
    // windows in the same place are told apart by title, and not guessed at
    #expect(match(full, "A") == 0)
    #expect(match(full, "C") == nil)
    #expect(match(full, "gone") == nil)
    // on the shown desktop the one on screen settles it, with or without a title to go by
    #expect(match(full, "C", visible: true) == 3)
    #expect(match(full, "gone", visible: true) == 3)
    #expect(match(small.offsetBy(dx: 50, dy: 0), "B") == nil)
}

@Test func aBrowserTitleWithItsNameAddedStillMatches() {
    let full = CGRect(x: 0, y: 33, width: 1470, height: 923)
    let two = [(frame: full, title: "Inbox", onScreen: true), (frame: full, title: "Inbox - Work", onScreen: true)]
    #expect(matchWindow(frame: full, title: "Inbox - Brave", visible: true, among: two) == 0)
    #expect(matchWindow(frame: full, title: "Inbox - Work - Brave", visible: true, among: two) == 1)
    #expect(matchWindow(frame: full, title: "Inboxes - Brave", visible: true, among: two) == nil)
}

@Test func aWhollyClearPictureIsOneThatDrewNothing() throws {
    let context = try #require(CGContext(data: nil, width: 400, height: 234, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    #expect(drewNothing(try #require(context.makeImage())))
    // black but solid is a picture
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 400, height: 234))
    #expect(!drewNothing(try #require(context.makeImage())))
}
