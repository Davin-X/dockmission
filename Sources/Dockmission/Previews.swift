import AppKit
import ApplicationServices
import ScreenCaptureKit

/// Which captured window is the one at `frame`. nil when it cannot be told for sure: no picture beats a wrong one.
/// `visible` is true for a window listed on the desktop being shown, so its match is the one on screen.
func matchWindow(frame: CGRect, title: String, visible: Bool,
                 among candidates: [(frame: CGRect, title: String, onScreen: Bool)]) -> Int? {
    let here = candidates.indices.filter {
        let other = candidates[$0].frame
        return abs(other.minX - frame.minX) <= 2 && abs(other.minY - frame.minY) <= 2
            && abs(other.width - frame.width) <= 2 && abs(other.height - frame.height) <= 2
    }
    if here.count == 1 { return here[0] }
    let named = here.filter { candidates[$0].title == title }
    if named.count == 1 { return named[0] }
    // browsers add " - Name" to the title they give Accessibility; the longest title that starts it is the one
    let starts = here.filter { !candidates[$0].title.isEmpty && title.hasPrefix(candidates[$0].title + " - ") }
    let longest = starts.map { candidates[$0].title.count }.max()
    let closest = starts.filter { candidates[$0].title.count == longest }
    if closest.count == 1 { return closest[0] }
    guard visible else { return nil }
    // some apps keep a second, hidden window in the very same place
    let shown = (named.isEmpty ? here : named).filter { candidates[$0].onScreen }
    return shown.count == 1 ? shown[0] : nil
}

private func frame(of element: AXUIElement) -> CGRect? {
    var position: CFTypeRef?, size: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
          AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
          let position, let size else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
          AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
    return rect
}

/// The system's own number for a window, which tells windows apart that share a title and a place. This uses a private
/// call, found at run time; nil if the system no longer has it, and the matching by place and title is used instead.
private let windowNumber: ((AXUIElement) -> CGWindowID?)? = {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil } // RTLD_DEFAULT
    typealias Call = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    let call = unsafeBitCast(symbol, to: Call.self)
    return { element in
        var number: CGWindowID = 0
        return call(element, &number) == .success && number != 0 ? number : nil
    }
}()

/// Takes a picture of each window that can be found and hands them over as they arrive.
/// Pictures of windows are as private as their titles: they stay in memory and are never saved or logged.
@MainActor func capturePreviews(of windows: [Window], app: pid_t, longestSide: CGFloat = 400, deliver: @escaping @MainActor (Int, CGImage) -> Void) async {
    // a minimised window has nothing to draw, so it keeps the picture taken before
    let wanted = windows.filter { !$0.minimized }
    guard !wanted.isEmpty, CGPreflightScreenCaptureAccess() else { return }
    let content: SCShareableContent
    do {
        content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    } catch {
        log("previews: window list failed, code \((error as NSError).code)")
        return
    }
    let shared = content.windows.filter { $0.owningApplication?.processID == app && $0.windowLayer == 0 }
    let candidates = shared.map { (frame: $0.frame, title: $0.title ?? "", onScreen: $0.isOnScreen) }
    var matched = 0, failed = 0
    await withTaskGroup(of: (Int, CGImage?).self) { group in
        for window in wanted {
            guard let place = frame(of: window.element) else {
                log("previews: no position for window \(window.id)")
                continue
            }
            let numbered = windowNumber?(window.element).flatMap { number in shared.firstIndex { $0.windowID == number } }
            guard let i = numbered ?? matchWindow(frame: place, title: window.title, visible: window.here, among: candidates) else {
                // counts only, as titles are private
                let near = candidates.filter { abs($0.frame.minX - place.minX) <= 2 && abs($0.frame.minY - place.minY) <= 2
                    && abs($0.frame.width - place.width) <= 2 && abs($0.frame.height - place.height) <= 2 }
                log("previews: no match for window \(window.id): number \(windowNumber == nil ? "call missing" : windowNumber?(window.element) == nil ? "not given" : "not in capture list"), same place \(near.count), same title \(near.filter { $0.title == window.title }.count), "
                    + "on screen \(near.filter(\.onScreen).count), untitled \(near.filter { $0.title.isEmpty }.count), "
                    + "title inside \(near.filter { !$0.title.isEmpty && window.title.contains($0.title) }.count)")
                continue
            }
            matched += 1
            let target = shared[i]
            let id = window.id
            group.addTask {
                // the default is about twice the size of a card, which keeps capture quick and memory small
                let scale = min(1, longestSide / max(target.frame.width, target.frame.height, 1))
                let settings = SCStreamConfiguration()
                settings.width = max(1, Int(target.frame.width * scale))
                settings.height = max(1, Int(target.frame.height * scale))
                settings.showsCursor = false
                settings.ignoreShadowsSingleWindow = true
                let image = try? await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: settings)
                return (id, image)
            }
        }
        for await (id, image) in group {
            if let image { deliver(id, image) } else { failed += 1 }
        }
    }
    log("previews \(NSRunningApplication(processIdentifier: app)?.localizedName ?? "?"): \(wanted.count) windows, \(matched) matched, \(failed) failed")
}
