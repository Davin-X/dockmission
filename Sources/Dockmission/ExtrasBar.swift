import AppKit
import SwiftUI

/// The notch, the one part of a full menu bar with nothing else to point at. Nil on a screen without one.
/// Taken from the widths on either side, so it holds wherever the screen sits.
func notchZone(screen: CGRect, left: CGRect?, right: CGRect?) -> CGRect? {
    guard let left, let right, screen.width > left.width + right.width else { return nil }
    return CGRect(x: screen.minX + left.width, y: screen.maxY - left.height,
                  width: screen.width - left.width - right.width, height: left.height)
}

/// The pointer stops on the very top row of the screen, which `CGRect.contains` leaves out.
func inNotch(_ point: CGPoint, _ zone: CGRect) -> Bool {
    (zone.minX...zone.maxX).contains(point.x) && (zone.minY...zone.maxY).contains(point.y)
}

/// The bar stays while the pointer is on the notch, on the bar, or crossing the small gap between them.
func keepsBar(_ point: CGPoint, zone: CGRect, bar: CGRect) -> Bool {
    inNotch(point, zone) || bar.insetBy(dx: -12, dy: -12).contains(point)
}

/// Items are laid out from the right edge of whichever screen has the menu bar, so that distance says whether one has
/// room beside the notch. One that is on no screen has none. `room` is the width right of the notch.
func fitsMenuBar(_ item: CGPoint, screens: [CGRect], room: CGFloat) -> Bool {
    guard let screen = screens.first(where: { inNotch(item, $0) }) else { return false }
    return screen.maxX - item.x <= room
}

private struct Extra: @unchecked Sendable {
    let app: NSRunningApplication
    let element: AXUIElement
    /// As Accessibility gives it: from the top left of the main screen.
    let origin: CGPoint
}

/// Apple's own items have no app icon of their own to show.
private let systemHosts: Set = ["com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver"]

/// The error says why an app's items could not be read, which is not the same as it having none.
private func extras(of app: NSRunningApplication) -> (pid_t, [Extra], AXError) {
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    var bar: CFTypeRef?
    let code = AXUIElementCopyAttributeValue(root, "AXExtrasMenuBar" as CFString, &bar)
    guard code == .success, let bar,
          let items = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return (app.processIdentifier, [], code) }
    return (app.processIdentifier, items.map { Extra(app: app, element: $0, origin: frame(of: $0)?.origin ?? .zero) }, code)
}

/// A small bar under the notch with the menu bar items a crowded menu bar has no room for.
@MainActor final class ExtrasBar {
    static let shared = ExtrasBar()
    static let key = "secondMenuBar"
    private var pointer: Any?
    private var dismissals: [Any] = []
    private var opening: Task<Void, Never>?
    private var panel: NSPanel?
    private var reading = false
    // shortcut: an icon an app removes stays listed until the app quits, until that is seen to happen
    private var seen: [pid_t: [Extra]] = [:]

    /// Starts or stops watching the pointer, as the setting says.
    func update() {
        if !UserDefaults.standard.bool(forKey: Self.key) {
            if let pointer { NSEvent.removeMonitor(pointer) }
            pointer = nil
            close()
        } else if pointer == nil {
            pointer = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.moved() }
            }
            Task { _ = await read() }
        }
    }

    private func zone() -> (CGRect, NSScreen)? {
        let point = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            if let zone = notchZone(screen: screen.frame, left: screen.auxiliaryTopLeftArea,
                                    right: screen.auxiliaryTopRightArea), inNotch(point, zone) { return (zone, screen) }
        }
        return nil
    }

    private func moved() {
        guard panel == nil, !reading else { return }
        guard zone() != nil else {
            opening?.cancel()
            opening = nil
            return
        }
        guard opening == nil else { return }
        opening = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let (zone, screen) = zone() else { return }
            // from here it opens: the notch hides the pointer, which drifts off it while the apps are asked
            reading = true
            // what was seen before shows at once, and is read again afterwards for the next time
            let known = seen.values.flatMap { $0 }.filter { !$0.app.isTerminated }.sorted { $0.origin.x < $1.origin.x }
            let found = hidden(known.isEmpty ? await read() : known, on: screen)
            reading = false
            opening = nil
            // turned off while reading
            guard self.pointer != nil else { return }
            if !found.isEmpty { show(found, under: zone, on: screen) }
            if !known.isEmpty { _ = await read() }
        }
    }

    private func read() async -> [Extra] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != getpid() && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                && !systemHosts.contains($0.bundleIdentifier ?? "")
        }
        let readings = await withTaskGroup(of: (pid_t, [Extra], AXError).self) { group in
            for app in apps { group.addTask { extras(of: app) } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        var found: [pid_t: [Extra]] = [:]
        for (pid, items, code) in readings {
            if !items.isEmpty {
                found[pid] = items
            } else if let old = seen[pid] {
                log("second menu bar: \(old[0].app.localizedName ?? "?") not read, code \(code.rawValue), using what was seen")
                found[pid] = old
            }
        }
        // apps that have quit drop out here
        seen = found
        return found.values.flatMap { $0 }.sorted { $0.origin.x < $1.origin.x }
    }

    private func hidden(_ all: [Extra], on screen: NSScreen) -> [Extra] {
        let screens = NSScreen.screens.map(\.frame)
        let top = screens.first?.maxY ?? 0
        let room = screen.auxiliaryTopRightArea?.width ?? 0
        let found = all.filter {
            // a point below the top edge, so the flipped y lands inside the screen
            !fitsMenuBar(CGPoint(x: $0.origin.x, y: top - $0.origin.y - 1), screens: screens, room: room)
        }
        log("second menu bar: \(found.count) of \(all.count) do not fit: \(found.map { $0.app.localizedName ?? "?" }.joined(separator: ", "))")
        return found
    }

    private func show(_ found: [Extra], under zone: CGRect, on screen: NSScreen) {
        let panel = DockPreviews.floating("Second menu bar")
        let host = FirstClickView(rootView: AnyView(ExtrasRow(apps: found.map(\.app)) { [weak self] i in self?.press(found[i]) }))
        let size = host.fittingSize
        let x = min(max(zone.midX - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        panel.setFrame(CGRect(x: x, y: zone.minY - 4 - size.height, width: size.width, height: size.height), display: true)
        panel.contentView = host
        panel.orderFrontRegardless()
        self.panel = panel
        log("second menu bar: shown with \(found.count)")
        // global monitors, so a click on the bar itself does not count
        dismissals = [NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }, NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { MainActor.assumeIsolated { self?.close() } }
        }].compactMap { $0 }
        opening = Task {
            var away = 0
            while !Task.isCancelled && away < 2 {
                try? await Task.sleep(for: .milliseconds(200))
                away = keepsBar(NSEvent.mouseLocation, zone: zone, bar: panel.frame) ? 0 : away + 1
            }
            if !Task.isCancelled { close() }
        }
    }

    private func close() {
        opening?.cancel()
        opening = nil
        dismissals.forEach(NSEvent.removeMonitor)
        dismissals = []
        if panel != nil { log("second menu bar: closed") }
        panel?.orderOut(nil)
        panel = nil
    }

    private func press(_ extra: Extra) {
        close()
        // off the main thread: the call can last as long as the menu it opens
        Task.detached {
            let result = AXUIElementPerformAction(extra.element, kAXPressAction as CFString)
            log("menu bar item: \(extra.app.localizedName ?? "?"), code \(result.rawValue)")
            // cannotComplete only says the menu was still open when the wait ran out
            if result != .success && result != .cannotComplete { await MainActor.run { NSSound.beep() } }
        }
    }
}

private struct ExtrasRow: View {
    let apps: [NSRunningApplication]
    let press: (Int) -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(apps.indices, id: \.self) { i in
                    Button { press(i) } label: { AppImage(app: apps[i], size: 24).padding(4) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(apps[i].localizedName ?? "App")
                        .onHover { if $0 { hovered = apps[i].localizedName } }
                }
            }
            // always there, so the bar does not change size under the pointer
            Text(hovered ?? " ").font(.caption).lineLimit(1)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
