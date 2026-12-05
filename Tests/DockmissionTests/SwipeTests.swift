import CoreGraphics
import Testing
@testable import Dockmission

private func fingers(_ n: Int, x: Double = 0.4, y: Double) -> [CGPoint] {
    (0..<n).map { CGPoint(x: x + Double($0) * 0.1, y: y) }
}

private func fires(_ frames: [[CGPoint]], every seconds: Double = 0.02) -> [Swipe] {
    var swipe = SwipeRecogniser()
    return frames.enumerated().compactMap { swipe.feed($0.element, time: Double($0.offset) * seconds) }
}

@Test func onlyAQuickThreeFingerSwipeFires() {
    let up = [fingers(1, y: 0.3), fingers(3, y: 0.3), fingers(3, y: 0.4), fingers(3, y: 0.5), fingers(3, y: 0.6)]
    #expect(fires(up) == [.up])
    // once per touch, again after lifting
    #expect(fires(up + [fingers(3, y: 0.9), []] + up) == [.up, .up])
    #expect(fires([fingers(3, y: 0.6), fingers(3, y: 0.3)]) == [.down])
    // going back up in the same touch does not reopen
    #expect(fires([fingers(3, y: 0.6), fingers(3, y: 0.3), fingers(3, y: 0.3), fingers(3, y: 0.7)]) == [.down])
    #expect(fires([fingers(3, x: 0.1, y: 0.3), fingers(3, x: 0.6, y: 0.5)]) == [])
    #expect(fires([fingers(2, y: 0.3), fingers(2, y: 0.6)]) == [])
    #expect(fires([fingers(3, y: 0.3), fingers(3, y: 0.35)]) == [])
    // too slow
    #expect(fires([fingers(3, y: 0.3), fingers(3, y: 0.6)], every: 1) == [])
    // four fingers belong to macOS, even once one lifts
    #expect(fires([fingers(3, y: 0.3), fingers(4, y: 0.3), fingers(3, y: 0.3), fingers(3, y: 0.7)]) == [])
}

@Test func onlyTwoFingersComingInFromTheLeftEdgeFire() {
    func fired(from x: Double, to end: Double, fingers n: Int = 2, taking time: Double = 0.2) -> Bool {
        var recogniser = EdgeRecogniser()
        let a = recogniser.feed(fingers(n, x: x, y: 0.5), time: 0)
        return recogniser.feed(fingers(n, x: end, y: 0.5), time: time) || a
    }
    #expect(fired(from: 0.03, to: 0.3))
    #expect(!fired(from: 0.4, to: 0.7))
    #expect(!fired(from: 0.03, to: 0.1))
    #expect(!fired(from: 0.03, to: 0.3, fingers: 3))
    #expect(!fired(from: 0.03, to: 0.3, taking: 1))
}

@Test func fourFingersCanBeChosenInstead() {
    func fired(_ n: Int) -> Bool {
        var swipe = SwipeRecogniser()
        _ = swipe.feed(fingers(n, y: 0.3), time: 0, count: 4)
        return swipe.feed(fingers(n, y: 0.6), time: 0.1, count: 4) == .up
    }
    let results = [fired(3), fired(4), fired(5)]
    #expect(results == [false, true, false])
}

@Test func theSwipeMacOSLeavesFreeIsSuggested() {
    let mine = ["TrackpadThreeFingerVertSwipeGesture": [0, 0], "TrackpadFourFingerVertSwipeGesture": [2, 2]]
    #expect(swipesTaken { mine[$0] ?? [] } == [4])
    #expect(swipesTaken { $0 == "TrackpadThreeFingerDrag" ? [1] : [] } == [3])
    // Mission Control off with App Exposé on: the setting stays non-zero, but up is free
    #expect(swipesTaken(missionControl: false) { mine[$0] ?? [] } == [])
    #expect(swipesTaken(missionControl: false) { $0 == "TrackpadThreeFingerDrag" ? [1] : [] } == [3])
    #expect(suggestedFingers(taken: [4]) == 3 && suggestedFingers(taken: [3]) == 4)
    #expect(suggestedFingers(taken: []) == 3 && suggestedFingers(taken: [3, 4]) == 3)
}

@Test func unfamiliarTouchDataIsRejected() {
    func read(state: Int32, x: Float, y: Float) -> [CGPoint]? {
        var bytes = [UInt8](repeating: 0, count: 96)
        return bytes.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: state, toByteOffset: 20, as: Int32.self)
            raw.storeBytes(of: x, toByteOffset: 32, as: Float.self)
            raw.storeBytes(of: y, toByteOffset: 36, as: Float.self)
            return fingerPositions(raw.baseAddress!, count: 1)
        }
    }
    #expect(read(state: 4, x: 0.5, y: 0.25) == [CGPoint(x: 0.5, y: 0.25)])
    #expect(read(state: 7, x: 0.5, y: 0.25) == [])
    #expect(read(state: 4, x: 900, y: 0.25) == nil)
    #expect(read(state: 4, x: .nan, y: 0.25) == nil)
    #expect(read(state: 99, x: 0.5, y: 0.25) == nil)
}
