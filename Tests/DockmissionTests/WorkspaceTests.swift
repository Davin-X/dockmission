import Foundation
import Testing
@testable import Dockmission

@Test func savedPositionsScaleWithDisplayAndStrip() throws {
    let area = CGRect(x: -1400, y: 32, width: 1200, height: 800)
    let frame = CGRect(x: -800, y: 432, width: 600, height: 400)
    let saved = SavedPosition(bundle: "example.app", ordinal: 1, display: "second", frame: frame, area: area)
    let data = try JSONEncoder().encode(saved)
    let decoded = try JSONDecoder().decode(SavedPosition.self, from: data)
    #expect(decoded.resolve(in: area) == frame)
    #expect(decoded.resolve(in: CGRect(x: 180, y: 20, width: 1600, height: 1000)) ==
            CGRect(x: 980, y: 520, width: 800, height: 500))
    let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(keys.keys) == ["bundle", "ordinal", "display", "relative"])
}

@Test func savedWindowsStayWithinUsableArea() {
    let screen = CGRect(x: 50, y: 20, width: 900, height: 600)
    let saved = SavedPosition(bundle: "a", ordinal: 0, display: "main",
                              frame: CGRect(x: -120, y: 200, width: 1200, height: 500), area: screen)
    #expect(saved.resolve(in: screen) == CGRect(x: 50, y: 120, width: 900, height: 500))
}

@Test func exclusionsUseWindowCentreOnOffsetDisplays() {
    let excluded = [CGRect(x: -1000, y: -80, width: 1000, height: 900)]
    #expect(WindowPrefs.excludes(CGRect(x: -800, y: 10, width: 940, height: 300), in: excluded))
    #expect(!WindowPrefs.excludes(CGRect(x: -100, y: 10, width: 940, height: 300), in: excluded))
}
