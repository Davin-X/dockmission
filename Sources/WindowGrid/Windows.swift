import AppKit
import ApplicationServices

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
    let windows: [Window]
    /// Window records macOS reports beyond the ones we can switch to.
    let extra: Int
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

/// Keeps first-seen order. An old item missing from `current` stays unless it is gone for good.
func remember<T>(_ old: [T], _ current: [T], same: (T, T) -> Bool, missing: (T) -> T?) -> [T] {
    var rest = current
    let kept = old.compactMap { item -> T? in
        if let i = rest.firstIndex(where: { same(item, $0) }) { return rest.remove(at: i) }
        return missing(item)
    }
    return kept + rest
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

/// In memory only: titles are private and are not saved to disk.
@MainActor private var memory: [pid_t: [Window]] = [:]
@MainActor private var nextID = 0

// shortcut: reads apps one by one on the main thread, so each hung app adds about 1 s; move off it if opening lags.
@MainActor func listWindows() -> [AppWindows] {
    let records = windowRecords(CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])
    let apps = NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated }
    memory = memory.filter { pid, _ in apps.contains { $0.processIdentifier == pid } }
    return apps.compactMap { app -> AppWindows? in
        let pid = app.processIdentifier
        let name = app.localizedName ?? "?"
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        var value: CFTypeRef?
        var error = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value)
        if error == .cannotComplete {
            // a slow app gets one longer try
            AXUIElementSetMessagingTimeout(axApp, 1)
            error = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value)
        }
        if error != .success { log("list \(name): AX error \(error.rawValue)") }
        let live = (value as? [AXUIElement] ?? []).compactMap { element -> Window? in
            let kind = attribute(element, kAXSubroleAttribute) as? String
            guard kind == kAXStandardWindowSubrole || kind == kAXDialogSubrole else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.3)
            let title = attribute(element, kAXTitleAttribute) as? String ?? ""
            return Window(id: 0, title: title.isEmpty ? "(untitled)" : title,
                          minimized: attribute(element, kAXMinimizedAttribute) as? Bool ?? false, element: element)
        }
        let merged = remember(memory[pid] ?? [], live, same: { CFEqual($0.element, $1.element) }) { old in
            var saved = old
            saved.here = false
            // a failed list says nothing about its windows, and asking each one would stall again
            if error != .success { return saved }
            var role: CFTypeRef?
            let state = AXUIElementCopyAttributeValue(old.element, kAXRoleAttribute as CFString, &role)
            return state == .invalidUIElement ? nil : saved
        }
        // a window keeps the id it was first given
        let windows = merged.map { window -> Window in
            if let known = memory[pid]?.first(where: { CFEqual($0.element, window.element) }) {
                return Window(id: known.id, title: window.title, minimized: window.minimized,
                              element: window.element, here: window.here)
            }
            nextID += 1
            return Window(id: nextID, title: window.title, minimized: window.minimized, element: window.element)
        }
        memory[pid] = windows
        let extra = max(0, (records[pid] ?? 0) - windows.count)
        log("list \(name): live \(live.count), remembered \(windows.filter { !$0.here }.count), merged \(windows.count), \(extra) other records")
        return windows.isEmpty && extra == 0 ? nil : AppWindows(app: app, windows: windows, extra: extra)
    }
    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
    NSApp.yieldActivation(to: app)
    let activated = app.activate()
    let name = app.localizedName ?? "?"
    log("switch \(name) window \(window.id): codes \(codes.map(\.rawValue)), activate \(activated)")
    // long enough for the desktop-switch animation to finish
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        let focused = attribute(axApp, kAXFocusedWindowAttribute).map { CFEqual($0, window.element) } ?? false
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        let listed = (attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] ?? []).contains { CFEqual($0, window.element) }
        log("check \(name) window \(window.id): was remembered \(!window.here), app in front \(front), chosen window focused \(focused), listed on this desktop \(listed)")
    }
}

/// App names and result codes only. Window titles are private and are never logged.
func log(_ message: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/WindowGrid.log")
    let line = Data("\(Date().ISO8601Format()) \(message)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    } else {
        try? line.write(to: url)
    }
}
