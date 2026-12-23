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

@Test func restoreFindsTheSameWindowThenTheNearest() {
    let left = CGRect(x: 0, y: 0, width: 500, height: 800), right = CGRect(x: 500, y: 0, width: 500, height: 800)
    let wanted: [(bundle: String, ordinal: Int, number: UInt32?, frame: CGRect)] =
        [("a", 0, 11, left), ("a", 1, 12, right), ("gone", 0, 13, left)]
    // the two windows have been dragged across: the numbers put each back where it was
    #expect(matchWorkspace(wanted, open: ["a": [(11, right, false), (12, left, false)]]).map(\.window) == [0, 1])
    // reopened, so new numbers: the nearest window wins, whatever the order, and nil cannot be placed
    let reopened = matchWorkspace(wanted, open: ["a": [(21, right.offsetBy(dx: 4, dy: 0), false), nil, (22, left, false)]])
    #expect(reopened.map(\.wanted) == [0, 1])
    #expect(reopened.map(\.window) == [2, 0])
    // stacked windows fall back to their order, and one window fills only one place
    #expect(matchWorkspace(wanted, open: ["a": [(nil, left, false), (nil, left, false)]]).map(\.window) == [0, 1])
    #expect(matchWorkspace(wanted, open: ["a": [(nil, right, false)]]).map(\.wanted) == [1])
    // a minimised window in the saved spot loses to a visible one, unless it is the same window
    #expect(matchWorkspace([("a", 0, 11, left)], open: ["a": [(21, left, true), (22, right, false)]]).map(\.window) == [1])
    #expect(matchWorkspace([("a", 0, 11, left)], open: ["a": [(11, left, true), (22, left, false)]]).map(\.window) == [0])
}

@Test func suggestedWorkspaceNameIsFree() {
    #expect(freeWorkspaceName(taken: []) == "Workspace 1")
    #expect(freeWorkspaceName(taken: ["Workspace 2"]) == "Workspace 1")
    #expect(freeWorkspaceName(taken: ["Workspace 1", "Work", "Workspace 2"]) == "Workspace 3")
}
