import AppKit
import Testing
@testable import WindowGrid

@MainActor @Test func cardsCloseOnlyOnceThePointerLeavesTheirArea() async throws {
    let window = Window(id: 1, title: "Sample", minimized: false, element: AXUIElementCreateSystemWide())
    let model = GridModel(trusted: true, apps: [AppWindows(app: .current, seats: [window], extra: 0),
                                                    AppWindows(app: .current, seats: [], extra: 0)]) {}
    // leaving before the cards open cancels the opening
    model.hover(app: 0)
    model.leave(app: 0)
    try await Task.sleep(for: .seconds(0.3))
    #expect(model.open == nil)
    model.hover(app: 0)
    try await Task.sleep(for: .seconds(0.3))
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
    try await Task.sleep(for: .seconds(0.8))
    #expect(model.open == nil)
    // a click pins them
    model.choose(app: 0)
    model.zone = CGRect(x: 0, y: 0, width: 100, height: 100)
    model.pointer(at: CGPoint(x: 500, y: 500))
    try await Task.sleep(for: .seconds(0.8))
    #expect(model.open == 0)
}
