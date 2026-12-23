import AppKit
import Testing
@testable import Dockmission

/// Waits for a timer's result: on a busy Mac timers run late, so a fixed wait fails by chance.
@MainActor private func settle(_ done: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !done(), ContinuousClock.now < end { try await Task.sleep(for: .seconds(0.02)) }
}

@MainActor @Test func cardsCloseOnlyOnceThePointerLeavesTheirArea() async throws {
    let window = Window(id: 1, title: "Sample", minimized: false, element: AXUIElementCreateSystemWide())
    let model = GridModel(trusted: true, apps: [AppWindows(app: .current, seats: [window]),
                                                    AppWindows(app: .current, seats: [])]) {}
    // leaving before the cards open cancels the opening
    model.hover(app: 0)
    model.leave(app: 0)
    try await Task.sleep(for: .seconds(0.3))
    #expect(model.open == nil)
    model.hover(app: 0)
    try await settle { model.open == 0 }
    // resting on an app with no windows does not close them
    model.hover(app: 1)
    try await Task.sleep(for: .seconds(0.5))
    #expect(model.open == 0)
    model.zone = CGRect(x: 0, y: 0, width: 100, height: 100)
    // leaving the icon, or stepping out and back, keeps them
    model.leave(app: 0)
    model.pointer(at: CGPoint(x: 500, y: 500))
    model.pointer(at: CGPoint(x: 50, y: 50))
    try await Task.sleep(for: .seconds(0.8))
    #expect(model.open == 0)
    model.pointer(at: CGPoint(x: 500, y: 500))
    try await settle { model.open == nil }
    #expect(model.open == nil)
    // a click pins them
    model.choose(app: 0)
    model.zone = CGRect(x: 0, y: 0, width: 100, height: 100)
    model.pointer(at: CGPoint(x: 500, y: 500))
    try await Task.sleep(for: .seconds(0.8))
    #expect(model.open == 0)
}

@MainActor @Test func clickingALoneLiveWindowSwitchesStraightToIt() {
    func window(minimized: Bool = false, here: Bool = true) -> Window {
        Window(id: 7, title: "Only", minimized: minimized, element: AXUIElementCreateSystemWide(), here: here)
    }
    var picked = 0
    for (seat, expected) in [(window(), 1), (window(minimized: true), 0), (window(here: false), 0)] {
        let model = GridModel(trusted: true, apps: [AppWindows(app: .current, seats: [seat])]) {}
        model.switcher = { _, _ in picked += 1 }
        model.click(app: 0)
        #expect(picked == expected)
        picked = 0
    }
}

@MainActor private func sample(closed: @escaping () -> Void = {}) -> GridModel {
    func window(_ id: Int, _ title: String) -> Window {
        Window(id: id, title: title, minimized: false, element: AXUIElementCreateSystemWide())
    }
    // twelve seats, the second one empty, so that 1 could still become 10, 11 or 12
    var many: [Window?] = (1...12).map { window($0, "Sheet \($0)") }
    many[1] = nil
    return GridModel(trusted: true, apps: [AppWindows(app: .current, seats: [window(20, "Invoice March"), window(21, "Notes")]),
                                           nil,
                                           AppWindows(app: .current, seats: many)], dismiss: closed)
}

@MainActor @Test func lettersAndNumbersPickAWindow() async throws {
    var picked: [Int] = []
    let model = sample()
    model.switcher = { window, _ in picked.append(window.id) }
    func press(_ text: String) { _ = model.key(0, text: text) }
    // a number does nothing until cards are chosen
    press("1")
    #expect(model.typed.isEmpty && picked.isEmpty)
    // the gap keeps its letter
    press("b")
    #expect(model.open == nil)
    press("c")
    #expect(model.open == 2 && model.pinned)
    // 1 waits, Esc drops it but keeps the cards
    press("1")
    #expect(model.typed == "1" && model.cardCursor == 0 && picked.isEmpty)
    #expect(model.dimmed(app: model.openApp!.id, seat: 2) && !model.dimmed(app: model.openApp!.id, seat: 9))
    _ = model.key(53)
    #expect(model.typed.isEmpty && model.open == 2)
    // two digits open at once, a lone one that cannot grow too
    press("1"); press("2")
    #expect(picked == [12])
    press("3")
    #expect(picked == [12, 3])
    // left alone, the number typed opens after a moment
    press("1")
    try await settle { picked.count == 3 }
    #expect(picked == [12, 3, 1])
    // and not once the grid is out of sight
    press("1")
    model.cancelTyped()
    try await Task.sleep(for: .seconds(1.5))
    #expect(picked == [12, 3, 1])
}

@MainActor @Test func tabStepsThroughAppsWithoutOpeningOne() {
    var picked: [Int] = []
    var closes = 0
    let window = Window(id: 7, title: "Only", minimized: false, element: AXUIElementCreateSystemWide())
    let model = GridModel(trusted: true, apps: [AppWindows(app: .current, seats: [nil, window]), nil,
                                                AppWindows(app: .current, seats: [])]) { closes += 1 }
    model.switcher = { window, _ in picked.append(window.id) }
    func tab(back: Bool = false) { #expect(model.key(48, text: back ? "\u{19}" : "\t")) }
    // the first app, and its first real window
    tab()
    #expect(model.open == 0 && model.appCursor == 0 && model.cardCursor == 1 && model.pinned)
    // the empty place is skipped; an app without windows is only highlighted
    tab()
    #expect(model.open == nil && model.appCursor == 2 && closes == 0)
    // around the end both ways
    tab()
    #expect(model.open == 0)
    tab(back: true)
    #expect(model.appCursor == 2 && closes == 0)
    tab(back: true)
    _ = model.key(36)
    #expect(picked == [7])
    // nothing chosen yet: backwards starts at the last
    let fresh = sample()
    _ = fresh.key(48, text: "\u{19}")
    #expect(fresh.open == 2 && fresh.cardCursor == 0)
    // while searching it is taken and changes nothing
    _ = fresh.key(0, text: "/")
    #expect(fresh.key(48, text: "\t") && fresh.searching && fresh.query.isEmpty && fresh.open == nil)
}

@MainActor @Test func searchFindsWithoutMovingAnything() {
    var picked: [Int] = []
    var closes = 0
    let model = sample { closes += 1 }
    model.switcher = { window, _ in picked.append(window.id) }
    func press(_ text: String, _ code: UInt16 = 0) { _ = model.key(code, text: text) }
    press("/")
    for c in "sheet 1" { press(String(c), c == " " ? 49 : 0) }
    // Sheet 1, 10, 11 and 12, and Space was typed, not a preview
    #expect(model.query == "sheet 1" && model.found.map(\.seat) == [0, 9, 10, 11] && model.looking == nil)
    #expect(model.open == 2 && model.cardCursor == 0 && model.dimmed(slot: 0) && !model.dimmed(slot: 2))
    press("", 126)
    #expect(model.cardCursor == 11)
    press("", 125)
    #expect(model.cardCursor == 0)
    press("x")
    #expect(model.found.isEmpty && model.open == nil)
    press("", 36)
    #expect(closes == 0)
    press("", 51)
    #expect(model.query == "sheet 1")
    _ = model.key(53)
    #expect(!model.searching && model.query.isEmpty && closes == 0)
    press("/"); press("i"); press("n"); press("v")
    model.point(atCard: 1)
    #expect(model.cardCursor == 0)
    press("", 36)
    #expect(picked == [20] && closes == 1)
}

@MainActor @Test func spaceShowsTheChosenCardOnlyWhileHeld() {
    let model = sample()
    _ = model.key(49, text: " ")
    #expect(model.looking == nil)
    _ = model.key(0, text: "a")
    model.cardCursor = 1
    _ = model.key(49, text: " ")
    #expect(model.looking?.seat == 1)
    model.keyUp(49)
    #expect(model.looking == nil)
}

@MainActor @Test func oneReturnOpensAnOnlyWindowButNeverAnUnchosenOne() {
    var picked: [Int] = []
    let only = Window(id: 7, title: "Only", minimized: false, element: AXUIElementCreateSystemWide())
    let model = GridModel(trusted: true, apps: [AppWindows(app: .current, seats: [nil, only])]) {}
    model.switcher = { window, _ in picked.append(window.id) }
    _ = model.key(0, text: "a")
    _ = model.key(36)
    #expect(picked == [7])
    let two = sample()
    two.switcher = { window, _ in picked.append(window.id) }
    _ = two.key(0, text: "a")
    _ = two.key(36)
    #expect(picked == [7] && two.cardCursor == 0)
    _ = two.key(36)
    #expect(picked == [7, 20])
}

@MainActor @Test func closingHandsTheKeyboardBackUnlessAnotherAppWasChosen() {
    let escaped = sample()
    escaped.escape()
    #expect(!escaped.handedOver)
    let picked = sample()
    picked.switcher = { _, _ in }
    _ = picked.key(0, text: "a")
    _ = picked.key(0, text: "1")
    #expect(picked.handedOver)
}

@MainActor @Test func closingAWindowLeavesNoHighlightOrMatchOnASeatThatIsGone() {
    var picked: [Int] = []
    func windows(_ ids: [Int]) -> AppWindows {
        AppWindows(app: .current, seats: ids.map { Window(id: $0, title: "Note \($0)", minimized: false, element: AXUIElementCreateSystemWide()) })
    }
    let model = GridModel(trusted: true, apps: [windows([1, 2, 3])]) {}
    model.switcher = { window, _ in picked.append(window.id) }
    // the highlighted last card is closed: nothing is highlighted, and Space and Return pick nothing unchosen
    model.choose(app: 0)
    model.cardCursor = 2
    model.relist(0, windows([1, 2]))
    _ = model.key(49, text: " ")
    #expect(model.cardCursor == nil && model.looking == nil)
    _ = model.key(36)
    #expect(picked.isEmpty)
    // an earlier card is closed: the highlight stays on its window
    model.cardCursor = 1
    model.relist(0, windows([2]))
    #expect(model.cardCursor == 0)
    // while searching, the matches follow the new seats
    _ = model.key(0, text: "/")
    for c in "note" { _ = model.key(0, text: String(c)) }
    model.relist(0, windows([5, 6]))
    _ = model.key(126)
    model.relist(0, windows([5]))
    _ = model.key(36)
    #expect(model.found.map(\.seat) == [0] && picked == [5])
    model.relist(0, nil)
    #expect(model.found.isEmpty && model.open == nil)
}

@MainActor @Test func windowsBehindMoreAreShownWhenChosenAndArrowsFollowTheDrawnRows() {
    func app(_ seats: [Window?]) -> AppWindows { AppWindows(app: .current, seats: seats) }
    let many: [Window?] = (1...15).map { Window(id: $0, title: "Page \($0)", minimized: false, element: AXUIElementCreateSystemWide()) }
    let model = GridModel(trusted: true, apps: [app(many), app(Array(many.prefix(14)) + [nil])]) {}
    model.choose(app: 0)
    // fourteen places drawn, in rows of seven
    #expect(model.fanPlaces(model.openApp!) == 14)
    model.cardCursor = 0
    model.move(.down)
    #expect(model.cardCursor == 7 && !model.showsAll)
    // a search match behind "+ more" opens the whole fan, and another app starts closed again
    _ = model.key(0, text: "/")
    for c in "page 15" { _ = model.key(0, text: String(c)) }
    #expect(model.cardCursor == 14 && model.showsAll && model.fanPlaces(model.openApp!) == 15)
    _ = model.key(53)
    model.choose(app: 1)
    // fourteen windows are all drawn, however many places they sit in
    #expect(!model.showsAll && model.fanPlaces(model.openApp!) == 15)
}

@MainActor @Test func picturesOfGoneWindowsAreDropped() {
    let window = Window(id: 3, title: "Kept", minimized: false, element: AXUIElementCreateSystemWide())
    let apps = [nil, AppWindows(app: .current, seats: [nil, window])]
    #expect(stillListed([3: "a", 4: "b"], in: apps) == [3: "a"])
}

@Test func aWindowIsNotBroughtForwardOverOtherCardsOrTheGrid() {
    #expect(mayBringForward(1, showing: nil, gridUp: false) && mayBringForward(1, showing: 1, gridUp: false))
    #expect(!mayBringForward(1, showing: 2, gridUp: false) && !mayBringForward(1, showing: nil, gridUp: true))
}

@MainActor @Test func restingOnAnotherIconSwitchesCardsUnlessOverACard() async throws {
    let model = sample()
    model.iconFrames = [0: CGRect(x: 0, y: 0, width: 100, height: 100), 2: CGRect(x: 120, y: 0, width: 100, height: 100)]
    model.hover(app: 0)
    try await settle { model.open == 0 }
    #expect(model.open == 0)
    // over a card that lies on the other icon: stays
    model.cards = [CGRect(x: 110, y: 0, width: 60, height: 100)]
    model.pointer(at: CGPoint(x: 140, y: 50))
    try await Task.sleep(for: .seconds(0.4))
    #expect(model.open == 0)
    // on the part of the icon no card covers: switches, with no hover event
    model.pointer(at: CGPoint(x: 200, y: 50))
    try await settle { model.open == 2 }
    #expect(model.open == 2)
}

@MainActor @Test func panelPicksFollowWindowOrderAcrossCards() {
    let picker = PanelPicker()
    func pick(_ id: Int, here: Bool = true) {
        let window = Window(id: id, title: "Same title", minimized: false,
                            element: AXUIElementCreateSystemWide(), here: here)
        picker.updateSelection(window, app: .current)
    }
    pick(8, here: false)
    #expect(picker.choices.isEmpty)
    for id in [8, 2, 5, 3, 7] { pick(id) }
    #expect(picker.choices.map(\.id) == [8, 2, 5, 3])
    pick(2)
    #expect(picker.choices.map(\.id) == [8, 5, 3])
    #expect(PanelLayout.allCases.filter { $0.count == picker.choices.count } == [.top, .bottom])
    pick(2)
    #expect(picker.choices.map(\.id) == [8, 5, 3, 2])
    for layout in PanelLayout.allCases {
        #expect(layout.frames(in: CGRect(x: 0, y: 0, width: 800, height: 600)).count == layout.count)
    }
}
