import AppKit
@preconcurrency import ApplicationServices

struct Window: Identifiable {
    let id: Int
    let title: String
    let minimized: Bool
    let element: AXUIElement
    /// False when it is only remembered: macOS did not list it this time, usually because it is on another desktop.
    var here = true
}

struct AppWindows: Identifiable {
    let app: NSRunningApplication
    /// One entry per seat, nil when empty. A window's number is its seat index + 1.
    let seats: [Window?]
    /// The app did not answer, so this is only what was remembered: no proof that a window is still there.
    var unread = false
    var windows: [Window] { seats.compactMap { $0 } }
    var id: pid_t { app.processIdentifier }
    var name: String { app.localizedName ?? "Unknown app" }
}

/// Ordinary-sized, visible-layer window records per process. Needs no Screen Recording: titles are not read.
func windowRecords(_ list: [[String: Any]]) -> [pid_t: Int] {
    var count: [pid_t: Int] = [:]
    for w in list {
        guard w[kCGWindowLayer as String] as? Int == 0,
              let pid = w[kCGWindowOwnerPID as String] as? pid_t,
              w[kCGWindowAlpha as String] as? Double ?? 1 > 0,
              let bounds = w[kCGWindowBounds as String] as? [String: Any],
              bounds["Width"] as? Double ?? 0 >= 100, bounds["Height"] as? Double ?? 0 >= 100
        else { continue }
        count[pid, default: 0] += 1
    }
    return count
}

/// Nothing changes seat. One that is gone for good leaves its seat empty; a newcomer takes the first empty seat, else the end.
func reseat<T>(_ old: [T?], _ current: [T], same: (T, T) -> Bool, missing: (T) -> T?) -> [T?] {
    var rest = current
    var seats = old.map { seat -> T? in
        guard let item = seat else { return nil }
        if let i = rest.firstIndex(where: { same(item, $0) }) { return rest.remove(at: i) }
        return missing(item)
    }
    for item in rest {
        if let gap = seats.firstIndex(where: { $0 == nil }) { seats[gap] = item } else { seats.append(item) }
    }
    return seats
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

/// In memory only: titles are private and are not saved to disk.
@MainActor private var memory: [pid_t: [Window?]] = [:]
// shortcut: window and app seats start over when Dockmission restarts; save app places by bundle id if that annoys.
@MainActor private var appSeats: [pid_t?] = []
@MainActor private var nextID = 0

/// What one app's Accessibility list says right now. Touches no shared state, so it may run off the main thread.
struct Reading {
    let app: NSRunningApplication
    let records: Int
    let live: [Window]
    let error: AXError
    /// Remembered windows that are not listed and no longer exist, so the main thread need not ask each one.
    let gone: [AXUIElement]
    /// When the read began: a reading older than one already merged is stale.
    let began: TimeInterval
}

func readWindows(of app: NSRunningApplication, records: Int, patient: Bool, remembered: [AXUIElement] = []) -> Reading {
    let began = ProcessInfo.processInfo.systemUptime
    let name = app.localizedName ?? "?"
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(axApp, 0.3)
    var value: CFTypeRef?
    var error = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value)
    if error == .cannotComplete && patient {
        // a slow app gets one longer try, unless this is a background scan
        AXUIElementSetMessagingTimeout(axApp, 1)
        error = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value)
    }
    if error != .success { log("list \(name): AX error \(error.rawValue)") }
    let live = (value as? [AXUIElement] ?? []).compactMap { element -> Window? in
        AXUIElementSetMessagingTimeout(element, 0.3)
        let kind = attribute(element, kAXSubroleAttribute) as? String
        guard kind == kAXStandardWindowSubrole || kind == kAXDialogSubrole else { return nil }
        let title = attribute(element, kAXTitleAttribute) as? String ?? ""
        return Window(id: 0, title: title.isEmpty ? "(untitled)" : title,
                      minimized: attribute(element, kAXMinimizedAttribute) as? Bool ?? false, element: element)
    }
    // a failed list says nothing about its windows, and asking each one would stall again
    let gone = error != .success ? [] : remembered.filter { old in
        guard !live.contains(where: { CFEqual($0.element, old) }) else { return false }
        var role: CFTypeRef?
        return AXUIElementCopyAttributeValue(old, kAXRoleAttribute as CFString, &role) == .invalidUIElement
    }
    return Reading(app: app, records: records, live: live, error: error, gone: gone, began: began)
}

/// One app's windows, kept in their seats. Nil when it has nothing to show.
/// Once the window `closed` is gone the empty seats close up, which moves later windows earlier.
@MainActor func listWindows(of app: NSRunningApplication, records: Int = 0, closed: Int? = nil, patient: Bool = true) -> AppWindows? {
    guard !WindowPrefs.excluded(app) else { return nil }
    return merge(read(app, records: records, patient: patient), closed: closed)
}

/// The windows remembered for an app, to be checked for existence by the read.
@MainActor func remembered(_ app: NSRunningApplication) -> [AXUIElement] { memory[app.processIdentifier]?.compactMap { $0?.element } ?? [] }

@MainActor private func read(_ app: NSRunningApplication, records: Int, patient: Bool) -> Reading {
    readWindows(of: app, records: records, patient: patient, remembered: remembered(app))
}

@MainActor private var lastMerged: [pid_t: TimeInterval] = [:]

@MainActor func outsideDisplayRules(_ windows: [Window]) -> Bool {
    let displays = WindowPrefs.excludedDisplays()
    guard !displays.isEmpty else { return false }
    return windows.contains { window in
        guard window.here, let rect = frame(of: window.element) else { return false }
        return WindowPrefs.excludes(rect, in: displays)
    }
}

@MainActor func merge(_ reading: Reading, closed: Int? = nil) -> AppWindows? {
    let app = reading.app, records = reading.records, live = reading.live
    guard !WindowPrefs.excluded(app), !outsideDisplayRules(reading.error == .success ? live : memory[app.processIdentifier]?.compactMap { $0 } ?? []) else { return nil }
    let pid = app.processIdentifier
    let name = app.localizedName ?? "?"
    // a failed read says nothing about the windows, and a slower one that began before one already merged would undo it
    if reading.error != .success || reading.began < lastMerged[pid] ?? 0 {
        let seats = memory[pid] ?? []
        return seats.isEmpty && records == 0 ? nil : AppWindows(app: app, seats: seats, unread: reading.error != .success)
    }
    lastMerged[pid] = reading.began
    let known = memory[pid]?.compactMap { $0 } ?? []
    let merged = reseat(memory[pid] ?? [], live, same: { CFEqual($0.element, $1.element) }) { old in
        var saved = old
        saved.here = false
        return reading.gone.contains { CFEqual($0, old.element) } ? nil : saved
    }
    // a window keeps the id it was first given
    var seats = merged.map { seat -> Window? in
        guard let window = seat else { return nil }
        if let old = known.first(where: { CFEqual($0.element, window.element) }) {
            return Window(id: old.id, title: window.title, minimized: window.minimized,
                          element: window.element, here: window.here)
        }
        nextID += 1
        return Window(id: nextID, title: window.title, minimized: window.minimized, element: window.element)
    }
    let windows = seats.compactMap { $0 }
    if let closed, !windows.contains(where: { $0.id == closed }) { seats = windows }
    // an app with no windows left starts over with fresh seats
    memory[pid] = windows.isEmpty ? nil : seats
    let extra = max(0, records - windows.count)
    log("list \(name): live \(live.count), remembered \(windows.filter { !$0.here }.count), merged \(windows.count), \(extra) other records")
    return windows.isEmpty && extra == 0 ? nil : AppWindows(app: app, seats: windows.isEmpty ? [] : seats)
}

/// The apps with windows, in the order they were first seen. The slow Accessibility reads happen off the main
/// thread, all apps in parallel, with no second try for a slow one: what is remembered of it shows instead.
@MainActor func listWindowsInBackground() async -> [AppWindows?] {
    let (apps, records) = runningApps()
    return combine(await readInBackground(apps, records: records))
}

/// These apps' windows, read the same way without waiting for any other app. One with nothing to show is left out.
@MainActor func listInBackground(_ pids: Set<pid_t>) async -> [AppWindows] {
    let (apps, records) = runningApps()
    return await readInBackground(apps.filter { pids.contains($0.processIdentifier) }, records: records).compactMap { merge($0) }
}

@MainActor private func readInBackground(_ apps: [NSRunningApplication], records: [pid_t: Int]) async -> [Reading] {
    let known = Dictionary(uniqueKeysWithValues: apps.map { ($0.processIdentifier, remembered($0)) })
    return await withTaskGroup(of: Reading.self) { group in
        for app in apps {
            let seen = known[app.processIdentifier] ?? []
            group.addTask { readWindows(of: app, records: records[app.processIdentifier] ?? 0, patient: false, remembered: seen) }
        }
        return await group.reduce(into: []) { $0.append($1) }
    }
}

@MainActor private func runningApps() -> ([NSRunningApplication], [pid_t: Int]) {
    let records = windowRecords(CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])
    return (NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated && !WindowPrefs.excluded($0) }, records)
}

@MainActor private func combine(_ readings: [Reading]) -> [AppWindows?] {
    let started = Date()
    // asked afresh: an app launched during a slow read must not lose what a newer one remembered
    let alive = Set(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(\.processIdentifier))
    memory = memory.filter { alive.contains($0.key) }
    lastMerged = lastMerged.filter { pid, _ in memory[pid] != nil }
    let found = readings.compactMap { merge($0) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    // alphabetical the first time, then each app keeps its place until it quits
    appSeats = reseat(appSeats, found.map(\.id), same: ==) { pid in alive.contains(pid) ? pid : nil }
    log("listed \(readings.count) apps, merged in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    // each app keeps its order, but places of apps with nothing to show close up, so no gaps
    return appSeats.compactMap { pid in found.first { $0.id == pid } }.map { Optional($0) }
}

/// Order matters: choose the window before activating, or the app brings up its previous one.
@MainActor func switchTo(_ window: Window, of app: NSRunningApplication) {
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(axApp, 1)
    if app.isHidden { app.unhide() }
    var codes: [AXError] = []
    if window.minimized {
        codes.append(AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse))
    }
    codes.append(AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue))
    codes.append(AXUIElementPerformAction(window.element, kAXRaiseAction as CFString))
    // a click on a Dock card comes while another app is active, when macOS may ignore activate()
    if !NSApp.isActive { codes.append(AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)) }
    NSApp.yieldActivation(to: app)
    let activated = app.activate()
    let name = app.localizedName ?? "?"
    log("switch \(name) window \(window.id): codes \(codes.map(\.rawValue)), activate \(activated)")
    // long enough for the desktop-switch animation to finish
    // off the main thread: an app that has just hung would otherwise hold us up for a log line
    DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { @Sendable in
        let focused = attribute(axApp, kAXFocusedWindowAttribute).map { CFEqual($0, window.element) } ?? false
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        let listed = (attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? []).contains { CFEqual($0, window.element) }
        log("check \(name) window \(window.id): was remembered \(!window.here), app in front \(front), chosen window focused \(focused), listed on this desktop \(listed)")
    }
}

func setFrame(_ frame: CGRect, of window: Window) -> AXError {
    var origin = frame.origin, size = frame.size
    let position = AXValueCreate(.cgPoint, &origin)!
    let moved = AXUIElementSetAttributeValue(window.element, kAXPositionAttribute as CFString, position)
    let sized = AXUIElementSetAttributeValue(window.element, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    // again: an app may have held the first move back while the window still had its old size
    _ = AXUIElementSetAttributeValue(window.element, kAXPositionAttribute as CFString, position)
    return moved != .success ? moved : sized
}

/// Presses the window's own close button, so the app can still ask about unsaved work.
func closeWindow(_ window: Window) -> AXError {
    guard let button = attribute(window.element, kAXCloseButtonAttribute) else { return .attributeUnsupported }
    return AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
}

func minimiseWindow(_ window: Window) -> AXError {
    AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
}

/// For an app none of whose windows have been seen yet.
@MainActor func openApplication(_ app: NSRunningApplication) {
    if app.isHidden { app.unhide() }
    NSApp.yieldActivation(to: app)
    let activated = app.activate()
    log("open \(app.localizedName ?? "?"): activate \(activated)")
}

/// The main, swipe and freeze-watching threads all log, so lines are written one at a time.
private let logQueue = DispatchQueue(label: "log")

/// App names and result codes only. Window titles are private and are never logged.
func log(_ message: String) {
    // tests run outside the app, and their lines would bury the real ones
    guard Bundle.main.bundleIdentifier == "io.github.davin-x.dockmission" else { return }
    logQueue.async {
        append("\(Date().ISO8601Format()) \(message)\n",
               to: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Dockmission.log"))
    }
}

/// A full file is set aside as `.old`, replacing the one before, so the log never holds much more than twice `limit`.
func append(_ line: String, to url: URL, limit: Int = 1_000_000) {
    let files = FileManager.default
    if let size = (try? files.attributesOfItem(atPath: url.path))?[.size] as? Int, size >= limit {
        let old = url.appendingPathExtension("old")
        try? files.removeItem(at: old)
        try? files.moveItem(at: url, to: old)
    }
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    } else {
        try? Data(line.utf8).write(to: url)
    }
}
