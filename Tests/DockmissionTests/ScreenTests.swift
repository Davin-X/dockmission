import CoreGraphics
import Testing
@testable import Dockmission

@Test func theStripLeavesOtherScreensAlone() {
    let screen = CGSize(width: 1000, height: 800)
    #expect(onMain(CGRect(x: 100, y: 100, width: 200, height: 200), screen: screen))
    #expect(!onMain(CGRect(x: 1100, y: 100, width: 200, height: 200), screen: screen))
    #expect(onMain(nil, screen: screen))
    // the window in focus decides, whatever else the app has on the main screen
    #expect(!arranges(focused: false, windows: [true, false]))
    #expect(arranges(focused: nil, windows: [false, true]))
    #expect(!arranges(focused: nil, windows: []))
    #expect(hides(windows: [true, true]))
    #expect(!hides(windows: [true, false]))
    #expect(!hides(windows: []))
}
