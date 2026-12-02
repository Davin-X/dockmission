import CoreGraphics
import Foundation

/// Recognises three fingers moving up. Fed every touch frame of one trackpad.
struct SwipeUp {
    private var start: (at: CGPoint, time: Double)?
    /// Set once fired, or once a fourth finger lands (that is a macOS gesture), until every finger lifts.
    private var done = false

    /// `fingers` are positions from 0 to 1 across the trackpad, y growing upward.
    mutating func feed(_ fingers: [CGPoint], time: Double) -> Bool {
        if fingers.isEmpty { done = false }
        if fingers.count > 3 { done = true }
        guard fingers.count == 3, !done else {
            start = nil
            return false
        }
        let middle = CGPoint(x: fingers.map(\.x).reduce(0, +) / 3, y: fingers.map(\.y).reduce(0, +) / 3)
        // resting fingers start over, so only a quick movement counts
        guard let from = start, time - from.time < 0.8 else {
            start = (middle, time)
            return false
        }
        let up = middle.y - from.at.y
        guard up >= 0.15, up > abs(middle.x - from.at.x) * 2 else { return false }
        done = true
        return true
    }
}

// Everything below uses Apple's private MultitouchSupport framework: there is no public way to see
// trackpad fingers while another app is in front. The layout of a touch is not documented and may change.
private let touchSize = 96, stateOffset = 20, xOffset = 32, yOffset = 36

/// Positions of the fingers on the glass, or nil when the data does not look like the layout we know.
func fingerPositions(_ touches: UnsafeRawPointer, count: Int) -> [CGPoint]? {
    guard (0...20).contains(count) else { return nil }
    var fingers: [CGPoint] = []
    for i in 0..<count {
        let touch = touches + i * touchSize
        let state = touch.load(fromByteOffset: stateOffset, as: Int32.self)
        let x = touch.load(fromByteOffset: xOffset, as: Float.self)
        let y = touch.load(fromByteOffset: yOffset, as: Float.self)
        guard (0...7).contains(state), (-0.1...1.1).contains(x), (-0.1...1.1).contains(y) else { return nil }
        // 3 and 4 are landing and touching; the others are hovering or lifting
        if state == 3 || state == 4 { fingers.append(CGPoint(x: Double(x), y: Double(y))) }
    }
    return fingers
}

private typealias FrameCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
private typealias Register = @convention(c) (UnsafeMutableRawPointer, FrameCallback) -> Void
private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void

private let lock = NSLock()
private var recognisers: [UnsafeMutableRawPointer?: SwipeUp] = [:]
private var onSwipe: (() -> Void)?
/// Keeps the devices alive.
private var devices: CFArray?
private var noted: Set<String> = []

/// Logs each stage once, so a swipe that does nothing shows how far it got. Call with the lock held.
private func noteOnce(_ message: String) {
    if noted.insert(message).inserted { log("swipe: \(message)") }
}

private let frameArrived: FrameCallback = { device, touches, count, time, _ in
    lock.lock()
    defer { lock.unlock() }
    noteOnce("first touch frame received")
    // an empty frame may come without a pointer
    let fingers = count == 0 ? [] : touches.flatMap { fingerPositions($0, count: Int(count)) }
    guard let fingers else {
        noteOnce("touch data not understood, ignoring")
        return 0
    }
    if fingers.count == 3 { noteOnce("three fingers seen") }
    if recognisers[device, default: SwipeUp()].feed(fingers, time: time), let onSwipe {
        noteOnce("swipe up recognised")
        DispatchQueue.main.async(execute: onSwipe)
    }
    return 0
}

/// Calls `action` on the main thread after each swipe. False when the framework or a trackpad is not there.
// shortcut: trackpads are found once; one connected later (and maybe any after sleep) needs a Dockmission restart.
func watchSwipes(_ action: @escaping () -> Void) -> Bool {
    guard let library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
          let create = dlsym(library, "MTDeviceCreateList"),
          let register = dlsym(library, "MTRegisterContactFrameCallback"),
          let start = dlsym(library, "MTDeviceStart"),
          let found = unsafeBitCast(create, to: CreateList.self)()?.takeRetainedValue(),
          CFArrayGetCount(found) > 0
    else { return false }
    devices = found
    onSwipe = action
    for i in 0..<CFArrayGetCount(found) {
        guard let device = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(found, i)) else { continue }
        unsafeBitCast(register, to: Register.self)(device, frameArrived)
        unsafeBitCast(start, to: Start.self)(device, 0)
    }
    return true
}
