import SwiftUI

struct SavedPosition: Codable {
    let bundle: String
    let ordinal: Int
    let display: String
    let relative: CGRect
    /// The window server's number: lasts as long as the window does. Absent in older saves.
    let number: UInt32?

    init(bundle: String, ordinal: Int, display: String, frame: CGRect, area: CGRect, number: UInt32? = nil) {
        self.number = number
        self.bundle = bundle
        self.ordinal = ordinal
        self.display = display
        relative = CGRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                          width: frame.width / area.width, height: frame.height / area.height)
    }

    func resolve(in area: CGRect) -> CGRect {
        let width = min(area.width, (relative.width * area.width).rounded())
        let height = min(area.height, (relative.height * area.height).rounded())
        return CGRect(x: min(area.maxX - width, area.minX + max(0, (relative.minX * area.width).rounded())),
                      y: min(area.maxY - height, area.minY + max(0, (relative.minY * area.height).rounded())),
                      width: width, height: height)
    }
}

/// Which open window takes each saved place: the same window while it exists, else the closest of its app.
/// Minimised windows go last, and the ordinal only settles windows stacked in one spot. `open` holds nil for a window that cannot be placed.
/// shortcut: after a reboot a number can be reused by another window of the app; the preview shows the titles.
func matchWorkspace(_ wanted: [(bundle: String, ordinal: Int, number: UInt32?, frame: CGRect)],
                    open: [String: [(number: UInt32?, frame: CGRect, minimized: Bool)?]]) -> [(wanted: Int, window: Int)] {
    var pairs: [(wanted: Int, window: Int, other: Int, minimized: Int, distance: CGFloat, drift: Int)] = []
    for (i, saved) in wanted.enumerated() {
        for (j, window) in (open[saved.bundle] ?? []).enumerated() {
            guard let window else { continue }
            let distance = abs(window.frame.minX - saved.frame.minX) + abs(window.frame.minY - saved.frame.minY)
                + abs(window.frame.width - saved.frame.width) + abs(window.frame.height - saved.frame.height)
            let other = saved.number != nil && saved.number == window.number ? 0 : 1
            pairs.append((i, j, other, window.minimized ? 1 : 0, distance, abs(saved.ordinal - j)))
        }
    }
    var taken: [String: Set<Int>] = [:], matched: [Int: Int] = [:]
    for pair in pairs.sorted(by: { ($0.other, $0.minimized, $0.distance, $0.drift) < ($1.other, $1.minimized, $1.distance, $1.drift) }) {
        let bundle = wanted[pair.wanted].bundle
        guard matched[pair.wanted] == nil, taken[bundle]?.contains(pair.window) != true else { continue }
        matched[pair.wanted] = pair.window
        taken[bundle, default: []].insert(pair.window)
    }
    return matched.sorted { $0.key < $1.key }.map { (wanted: $0.key, window: $0.value) }
}

/// The first number not in use, as counting the list would repeat a name after a delete.
func freeWorkspaceName(taken: [String]) -> String {
    var number = 1
    while taken.contains("Workspace \(number)") { number += 1 }
    return "Workspace \(number)"
}

struct SavedWorkspace: Codable {
    let name: String
    let windows: [SavedPosition]

    static var all: [SavedWorkspace] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "windowWorkspaces") else { return [] }
            if let saved = try? JSONDecoder().decode([SavedWorkspace].self, from: data) { return saved }
            // an unreadable list is kept aside, because the next save would overwrite it
            UserDefaults.standard.set(data, forKey: "windowWorkspaces.unreadable")
            return []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "windowWorkspaces") }
    }
}

@MainActor final class ArrangementHistory {
    private struct Original {
        let choice: PanelChoice
        let rect: CGRect
        let minimized: Bool
        let hidden: Bool
    }
    private var originals: [Original] = []
    private var restoreStage: (() -> Void)?
    var canUndo: Bool { !originals.isEmpty }

    func remember(_ choices: [PanelChoice], starting: Bool, stage: () -> () -> Void) -> Bool {
        var saved = starting ? [] : originals
        for choice in choices where !saved.contains(where: { $0.choice.id == choice.id }) {
            guard let rect = frame(of: choice.window.element) else { return false }
            let hidden = saved.first { $0.choice.app == choice.app }?.hidden ?? choice.app.isHidden
            saved.append(Original(choice: choice, rect: rect,
                                  minimized: attribute(choice.window.element, kAXMinimizedAttribute) as? Bool ?? false, hidden: hidden))
        }
        if starting || originals.isEmpty { restoreStage = stage() }
        originals = saved
        return true
    }

    func undo() {
        var failed: [Original] = []
        for original in originals {
            let window = original.choice.window
            // a quit app's windows are gone for good, so there is nothing to try again
            if original.choice.app.isTerminated { continue }
            guard canTile(window) else { failed.append(original); continue }
            var ok = setFrame(original.rect, of: window) == .success
            if original.minimized { ok = minimiseWindow(window) == .success && ok }
            if !ok { failed.append(original) }
        }
        for original in originals where original.hidden { original.choice.app.hide() }
        restoreStage?()
        restoreStage = nil
        // the windows that would not move stay listed, so Undo can be tried again
        originals = failed
        if !failed.isEmpty { NSSound.beep() }
    }
}

/// Show actual destination rectangles without moving the underlying windows.
@MainActor final class LayoutPreview {
    static let shared = LayoutPreview()
    private var overlays: [NSPanel] = []
    private var controls: NSPanel?

    func dismiss() {
        for panel in overlays { panel.orderOut(nil) }
        overlays.removeAll()
        controls?.orderOut(nil)
        controls = nil
    }

    func show(_ frames: [CGRect], choices: [PanelChoice], on screen: NSScreen, apply: (() -> Void)? = nil) {
        dismiss()
        guard let primary = NSScreen.screens.first else { return }
        for (i, frame) in frames.enumerated() {
            let rect = topLeft(frame, primaryHeight: primary.frame.height).insetBy(dx: 5, dy: 5)
            let panel = DockPreviews.floating("Layout preview")
            panel.ignoresMouseEvents = true
            panel.hasShadow = false
            let title = i < choices.count ? choices[i].window.title : "Choose a window"
            let content = RoundedRectangle(cornerRadius: 16).fill(.blue.opacity(0.2))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.blue, lineWidth: 3))
                .overlay {
                    HStack {
                        if i < choices.count { AppImage(app: choices[i].app, size: 28) }
                        Text(title).lineLimit(2)
                    }.padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)).padding(12)
                }.frame(width: rect.width, height: rect.height)
            panel.setFrame(rect, display: true)
            panel.contentView = NSHostingView(rootView: content)
            panel.orderFrontRegardless()
            overlays.append(panel)
        }
        guard let apply else { return }
        let bar = DockPreviews.floating("Confirm layout")
        bar.ignoresMouseEvents = false
        bar.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        let view = HStack(spacing: 16) {
            Text("Layout preview").font(.headline)
            Button("Cancel") { self.dismiss() }
            Button("Apply") { self.dismiss(); apply() }.buttonStyle(.borderedProminent)
        }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        let host = FirstClickView(rootView: AnyView(view))
        let size = host.fittingSize
        bar.setFrame(CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 8,
                            width: size.width, height: size.height), display: true)
        bar.contentView = host
        controls = bar
        bar.orderFrontRegardless()
    }
}
