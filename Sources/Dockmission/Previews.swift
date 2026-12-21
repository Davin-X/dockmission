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

func frame(of element: AXUIElement) -> CGRect? {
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
let windowNumber: ((AXUIElement) -> CGWindowID?)? = {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil } // RTLD_DEFAULT
    typealias Call = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    let call = unsafeBitCast(symbol, to: Call.self)
    return { element in
        var number: CGWindowID = 0
        return call(element, &number) == .success && number != 0 ? number : nil
    }
}()

/// Every window on the Mac, which is slow enough to ask for once when many apps are wanted.
@MainActor func windowsToCapture() async -> SCShareableContent? {
    guard !WindowPrefs.privacy, CGPreflightScreenCaptureAccess() else { return nil }
    do {
        return try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    } catch {
        log("previews: window list failed, code \((error as NSError).code)")
        return nil
    }
}

/// Some apps (VS Code is one) draw nothing while hidden, yet the capture succeeds, wholly clear.
func drewNothing(_ image: CGImage) -> Bool {
    var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
    return pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 32 * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        return stride(from: 3, to: buffer.count, by: 4).allSatisfy { buffer[$0] < 20 }
    }
}

/// Takes a picture of each window that can be found and hands them over as they arrive.
/// Pictures of windows are as private as their titles: they stay in memory and are never saved or logged.
@MainActor func capturePreviews(of windows: [Window], app: pid_t, longestSide: CGFloat = 400, from listed: SCShareableContent? = nil, deliver: @escaping @MainActor (Int, CGImage) -> Void) async {
    // a minimised window has nothing to draw, so it keeps the picture taken before
    guard !WindowPrefs.privacy, !outsideDisplayRules(windows) else { return }
    if let owner = NSRunningApplication(processIdentifier: app), WindowPrefs.excluded(owner) { return }
    let generation = previewGeneration
    let wanted = windows.filter { !$0.minimized }
    guard !wanted.isEmpty else { return }
    var content = listed
    if content == nil { content = await windowsToCapture() }
    guard let content else { return }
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
            // a clear one counts as failed, so the picture taken before is kept
            if generation == previewGeneration, !WindowPrefs.privacy, let image, !drewNothing(image) { deliver(id, image) } else { failed += 1 }
        }
    }
    log("previews \(NSRunningApplication(processIdentifier: app)?.localizedName ?? "?"): \(wanted.count) windows, \(matched) matched, \(failed) failed")
}

/// Over a full-screen app macOS puts a black window above the wallpaper and takes the wallpaper itself off screen.
/// `titles` are those of the windows on screen under the desktop icons.
func showsWallpaper(_ titles: [String]) -> Bool { !titles.isEmpty && !titles.contains("Fullscreen Backdrop") }

/// The last one of each screen, so the next opening has it at once.
@MainActor var lastWallpapers: [CGDirectDisplayID: CGImage] = [:]

/// The desktop picture as it is on screen: reading its file failed on macOS 27, so the windows that draw it are captured.
@MainActor func captureWallpaper(of id: CGDirectDisplayID) async -> CGImage? {
    guard !WindowPrefs.privacy else { return nil }
    let generation = previewGeneration
    guard CGPreflightScreenCaptureAccess() else { return lastWallpapers[id] }
    let content: SCShareableContent
    do {
        content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    } catch {
        log("wallpaper: window list failed, code \((error as NSError).code)")
        return lastWallpapers[id]
    }
    guard let display = content.displays.first(where: { $0.displayID == id }) else { return lastWallpapers[id] }
    // everything under the desktop icons
    let layers = content.windows.filter { $0.windowLayer < Int(CGWindowLevelForKey(.desktopIconWindow)) && $0.frame.intersects(display.frame) }
    let filter = SCContentFilter(display: display, including: layers)
    let settings = SCStreamConfiguration()
    settings.width = Int(display.frame.width * CGFloat(filter.pointPixelScale))
    settings.height = Int(display.frame.height * CGFloat(filter.pointPixelScale))
    settings.showsCursor = false
    // shortcut: over a full-screen app this keeps the last desktop's picture, or the blur if there is none yet
    guard showsWallpaper(layers.map { $0.title ?? "" }) else {
        log("wallpaper: not on screen, keeping the last")
        return lastWallpapers[id]
    }
    let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
    log("wallpaper: \(layers.count) windows, captured \(image != nil)")
    guard generation == previewGeneration, !WindowPrefs.privacy else { return nil }
    if let image { lastWallpapers[id] = image }
    return lastWallpapers[id]
}
