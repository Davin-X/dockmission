import CoreGraphics
import Testing
@testable import Dockmission

private func fingers(_ n: Int, x: Double = 0.4, y: Double) -> [CGPoint] {
    (0..<n).map { CGPoint(x: x + Double($0) * 0.1, y: y) }
}

private func fires(_ frames: [[CGPoint]], every seconds: Double = 0.02) -> Int {
    var swipe = SwipeUp()
    return frames.enumerated().filter { swipe.feed($0.element, time: Double($0.offset) * seconds) }.count
}

@Test func onlyAQuickThreeFingerSwipeUpFires() {
    let up = [fingers(1, y: 0.3), fingers(3, y: 0.3), fingers(3, y: 0.4), fingers(3, y: 0.5), fingers(3, y: 0.6)]
    #expect(fires(up) == 1)
    // once per touch, again after lifting
    #expect(fires(up + [fingers(3, y: 0.9), []] + up) == 2)
    #expect(fires([fingers(3, y: 0.6), fingers(3, y: 0.3)]) == 0)
    #expect(fires([fingers(3, x: 0.1, y: 0.3), fingers(3, x: 0.6, y: 0.5)]) == 0)
    #expect(fires([fingers(2, y: 0.3), fingers(2, y: 0.6)]) == 0)
    #expect(fires([fingers(3, y: 0.3), fingers(3, y: 0.35)]) == 0)
    // too slow
    #expect(fires([fingers(3, y: 0.3), fingers(3, y: 0.6)], every: 1) == 0)
    // four fingers belong to macOS, even once one lifts
    #expect(fires([fingers(3, y: 0.3), fingers(4, y: 0.3), fingers(3, y: 0.3), fingers(3, y: 0.7)]) == 0)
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
