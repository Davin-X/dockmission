import CoreGraphics
import Foundation

/// Which finger counts macOS already uses for an upward swipe. `read` looks up one trackpad setting.
/// The vertical setting covers up and down; `missionControl` false means up is off and only App Exposé (down) is on.
func swipesTaken(missionControl: Bool = true, _ read: (String) -> [Int]) -> Set<Int> {
    func up(_ key: String) -> Bool { missionControl && read(key).contains { $0 != 0 } }
    var taken: Set<Int> = []
    // three-finger drag takes any three-finger movement, whatever the Dock says
    if up("TrackpadThreeFingerVertSwipeGesture") || read("TrackpadThreeFingerDrag").contains(where: { $0 != 0 }) { taken.insert(3) }
    if up("TrackpadFourFingerVertSwipeGesture") { taken.insert(4) }
    return taken
}

/// The built-in and the Bluetooth trackpad keep their settings apart.
func swipesTakenByMacOS() -> Set<Int> {
    let trackpads = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
        .compactMap { UserDefaults(suiteName: $0) }
    let missionControl = UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "showMissionControlGestureEnabled") as? Bool ?? true
    return swipesTaken(missionControl: missionControl) { key in trackpads.compactMap { $0.object(forKey: key) as? Int } }
}

/// Three unless macOS has it and four is free.
func suggestedFingers(taken: Set<Int>) -> Int { taken.contains(3) && !taken.contains(4) ? 4 : 3 }

enum Swipe { case up, down, fromLeft }

/// Recognises two fingers coming in from the left edge of the trackpad, which macOS leaves free.
// shortcut: the app in front still sees this as a sideways scroll; swallowing it would need an event tap.
struct EdgeRecogniser {
    private var start: (at: CGPoint, time: Double)?
    /// Set when two fingers began away from the edge, a third landed or it fired, until every finger lifts.
    private var done = false

    mutating func feed(_ fingers: [CGPoint], time: Double) -> Bool {
        if fingers.isEmpty { done = false }
        if fingers.count > 2 { done = true }
        guard fingers.count == 2, !done else {
            start = nil
            return false
        }
        let middle = CGPoint(x: (fingers[0].x + fingers[1].x) / 2, y: (fingers[0].y + fingers[1].y) / 2)
        guard let from = start else {
            if min(fingers[0].x, fingers[1].x) <= 0.1 { start = (middle, time) } else { done = true }
            return false
        }
        // fingers resting at the edge are not a swipe
        if time - from.time >= 0.8 { done = true }
        let across = middle.x - from.at.x
        guard !done, across >= 0.15, across > abs(middle.y - from.at.y) * 2 else { return false }
        done = true
        return true
    }
}

/// Recognises the chosen number of fingers moving up or down. Fed every touch frame of one trackpad.
struct SwipeRecogniser {
    private var start: (at: CGPoint, time: Double)?
    /// Set once fired, or once one finger too many lands (that is a macOS gesture), until every finger lifts.
    private var done = false

    /// `fingers` are positions from 0 to 1 across the trackpad, y growing upward.
    mutating func feed(_ fingers: [CGPoint], time: Double, count: Int = 3) -> Swipe? {
        if fingers.isEmpty { done = false }
        if fingers.count > count { done = true }
        guard fingers.count == count, !done else {
            start = nil
            return nil
        }
        let middle = CGPoint(x: fingers.map(\.x).reduce(0, +) / CGFloat(count), y: fingers.map(\.y).reduce(0, +) / CGFloat(count))
        // resting fingers start over, so only a quick movement counts
        guard let from = start, time - from.time < 0.8 else {
            start = (middle, time)
            return nil
        }
        let rise = middle.y - from.at.y
        guard abs(rise) >= 0.15, abs(rise) > abs(middle.x - from.at.x) * 2 else { return nil }
        done = true
        return rise > 0 ? .up : .down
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
private var recognisers: [UnsafeMutableRawPointer?: SwipeRecogniser] = [:]
private var edges: [UnsafeMutableRawPointer?: EdgeRecogniser] = [:]
private var onSwipe: ((Swipe) -> Void)?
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
    let wanted = Prefs.swipeFingers
    if fingers.count == wanted { noteOnce("\(wanted) fingers seen") }
    if let swipe = recognisers[device, default: SwipeRecogniser()].feed(fingers, time: time, count: wanted), let onSwipe {
        noteOnce("swipe \(swipe) recognised")
        DispatchQueue.main.async { onSwipe(swipe) }
    }
    if edges[device, default: EdgeRecogniser()].feed(fingers, time: time), let onSwipe {
        noteOnce("swipe from the left edge recognised")
        DispatchQueue.main.async { onSwipe(.fromLeft) }
    }
    return 0
}

/// Calls `action` on the main thread after each swipe. False when the framework or a trackpad is not there.
// shortcut: trackpads are found once, so one connected later needs a Dockmission restart; watch for new devices if users report it.
func watchSwipes(_ action: @escaping (Swipe) -> Void) -> Bool {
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
