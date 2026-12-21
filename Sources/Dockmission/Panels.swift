import AppKit
import ApplicationServices

enum PanelLayout: String, CaseIterable {
    case halves = "2 — Left and Right"
    case top = "3 — One Above Two"
    case bottom = "3 — One Below Two"
    case quarters = "4 — Four Corners"

    // Accessibility coordinates start at the top left.
    func frames(in area: CGRect) -> [CGRect] {
        func pair(_ row: CGRect) -> [CGRect] {
            let (left, right) = row.divided(atDistance: floor(row.width / 2), from: .minXEdge)
            return [left, right]
        }
        let (upper, lower) = area.divided(atDistance: floor(area.height / 2), from: .minYEdge)
        switch self {
        case .halves: return pair(area)
        case .top: return [upper] + pair(lower)
        case .bottom: return [lower] + pair(upper)
        case .quarters: return pair(upper) + pair(lower)
        }
    }

    @MainActor func frontWindows(in area: CGRect, display: CGRect) async -> [PanelChoice] {
        let targets = frames(in: area)
        let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let visible = records.compactMap { record -> (pid_t, CGWindowID, CGRect)? in
            guard record[kCGWindowLayer as String] as? Int == 0,
                  let pid = record[kCGWindowOwnerPID as String] as? pid_t,
                  let number = record[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = record[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  display.contains(CGPoint(x: rect.midX, y: rect.midY)) else { return nil }
            return (pid, number, rect)
        }
        let apps = await listInBackground(Set(visible.map { $0.0 }))
        var candidates = Dictionary(uniqueKeysWithValues: apps.filter { !$0.unread }.map {
            ($0.id, $0.windows.filter { $0.here && !$0.minimized })
        })
        var selected: [PanelChoice] = []
        for (pid, number, rect) in visible {
            guard let index = candidates[pid]?.firstIndex(where: { window in
                if let id = windowNumber?(window.element) { return id == number }
                return frame(of: window.element) == rect
            }) else { continue }
            let window = candidates[pid]!.remove(at: index)
            guard canTile(window), let app = apps.first(where: { $0.id == pid })?.app else { continue }
            selected.append(PanelChoice(window: window, app: app))
            if selected.count == targets.count { break }
        }
        return selected
    }
}


func canTile(_ window: Window) -> Bool {
    let element = window.element
    return window.here && attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
        && attribute(element, "AXFullScreen") as? Bool != true
        && [kAXPositionAttribute, kAXSizeAttribute].allSatisfy { key in
            var writable = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(element, key as CFString, &writable) == .success && writable.boolValue
        }
}
