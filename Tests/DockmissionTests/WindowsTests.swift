import Foundation
import AppKit
import Testing
@testable import Dockmission

@Test func countsOnlyOrdinaryWindows() {
    func record(pid: pid_t, layer: Int = 0, alpha: Double = 1, size: Double = 800) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
         kCGWindowBounds as String: ["Width": size, "Height": size]]
    }
    let counts = windowRecords([
        record(pid: 1), record(pid: 1), record(pid: 2),
        record(pid: 1, layer: 25), record(pid: 1, alpha: 0), record(pid: 1, size: 20), [:],
    ])
    #expect(counts == [1: 2, 2: 1])
}

@Test func nothingChangesSeat() {
    let same: (String, String) -> Bool = { $0.first == $1.first }
    // 1 is on another desktop, 2 was closed, 3 is still listed
    let closed = reseat(["1", "2", "3"], ["3 renamed", "1"], same: same) { $0 == "2" ? nil : $0 }
    #expect(closed == ["1", nil, "3 renamed"])
    // the first newcomer takes the empty seat, the next goes to the end
    let opened = reseat(closed, ["1", "3", "4", "5"], same: same) { $0 }
    #expect(opened == ["1", "4", "3", "5"])
}

@Test func aFullLogIsSetAsideOnce() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "x.log")
    for line in ["aaaa\n", "bbbb\n", "cccc\n", "dddd\n", "eeee\n"] { append(line, to: file, limit: 10) }
    #expect(try String(contentsOf: file, encoding: .utf8) == "eeee\n")
    #expect(try String(contentsOf: file.appendingPathExtension("old"), encoding: .utf8) == "cccc\ndddd\n")
}

@MainActor @Test func aSlowerOlderReadingDoesNotUndoANewerOne() {
    let app = NSRunningApplication.current
    let window = Window(id: 0, title: "New", minimized: false, element: AXUIElementCreateSystemWide())
    let newer = Reading(app: app, records: 0, live: [window], error: .success, gone: [], began: 2_000_000)
    let older = Reading(app: app, records: 0, live: [], error: .success, gone: [], began: 1_000_000)
    #expect(merge(newer)?.windows.first?.here == true)
    // the older read did not see the window; without the guard it would be flagged as remembered (here == false)
    #expect(merge(older)?.windows.first?.here == true)

    // one test, as `merge` remembers per app and tests run side by side
    let a = AXUIElementCreateApplication(1), b = AXUIElementCreateApplication(2), c = AXUIElementCreateApplication(3)
    var time = 3_000_000.0
    func read(_ live: [AXUIElement], gone: [AXUIElement] = [], error: AXError = .success, closed: Int? = nil) -> AppWindows? {
        time += 1
        let windows = live.map { Window(id: 0, title: "W", minimized: false, element: $0) }
        return merge(Reading(app: app, records: 0, live: windows, error: error, gone: gone, began: time), closed: closed)
    }
    let ids = read([a, b, c], gone: [window.element])!.seats.map { $0!.id }
    // an app that does not answer keeps its windows as they were
    let silent = read([], error: .cannotComplete)!
    #expect(silent.unread && silent.windows.map(\.id) == ids && silent.windows.allSatisfy(\.here))
    // a window keeps its id and place; a close that did not happen leaves the gaps alone
    #expect(read([a, c], gone: [b], closed: ids[2])!.seats.map { $0?.id } == [ids[0], nil, ids[2]])
    // once it is gone the places close up
    #expect(read([a], gone: [c], closed: ids[2])!.seats.map { $0?.id } == [ids[0]])
}
