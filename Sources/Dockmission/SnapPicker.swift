import SwiftUI
import AppKit

struct SnapTarget: Equatable {
    let layout: PanelLayout
    let index: Int

    var order: [Int] { [index] + (0..<layout.count).filter { $0 != index } }

    func orderedFrames(in area: CGRect) -> [CGRect] {
        let frames = layout.frames(in: area)
        return order.map { frames[$0] }
    }

    // Both drawing and hit testing use top-left coordinates in the bar.
    static func cells(_ layout: PanelLayout) -> [CGRect] {
        let column = PanelLayout.allCases.firstIndex(of: layout)!
        return layout.frames(in: CGRect(x: 16 + 124 * column, y: 30, width: 112, height: 72))
    }

    static func hit(_ point: CGPoint) -> SnapTarget? {
        for layout in PanelLayout.allCases {
            if let index = cells(layout).firstIndex(where: { $0.contains(point) }) {
                return SnapTarget(layout: layout, index: index)
            }
        }
        return nil
    }
}

extension View {
    @MainActor func snapDrag(_ window: Window?, app: NSRunningApplication) -> some View {
        simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
            if let window { SnapPicker.shared.begin(window, app: app) }
        })
    }
}

@MainActor @Observable final class SnapPicker {
    static let shared = SnapPicker()
    private(set) var target: SnapTarget?
    private(set) var picked: [PanelChoice] = []
    private(set) var available: [PanelChoice]?
    var message = ""
    @ObservationIgnored private var source: PanelChoice?
    @ObservationIgnored private var tracking: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored var area: ((NSScreen) -> CGRect)?
    @ObservationIgnored var apply: ((SnapTarget, [PanelChoice], NSScreen) -> Bool)?
    @ObservationIgnored private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return panel
    }()

    private func display(on screen: NSScreen, choosing: Bool) {
        let frame: CGRect
        if choosing, let target, let area = area?(screen), let primary = NSScreen.screens.first {
            let next = target.orderedFrames(in: area)[picked.count]
            frame = topLeft(next, primaryHeight: primary.frame.height).insetBy(dx: 5, dy: 5)
        } else {
            frame = CGRect(x: screen.visibleFrame.midX - 252, y: screen.visibleFrame.maxY - 124, width: 504, height: 116)
        }
        if choosing { panel.contentView = nil }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.ignoresMouseEvents = !choosing
        if !panel.isVisible || choosing {
            panel.contentView = FirstClickView(rootView: AnyView(SnapBar(picker: self, choosing: choosing).frame(width: frame.width, height: frame.height)))
            panel.orderFrontRegardless()
        }
    }

    // Dock and fan cards can disappear as soon as the pointer leaves their bounds.
    // Keep tracking independently until release. Strip tiles supply their own end event.
    func begin(_ window: Window, app: NSRunningApplication, strip: Bool = false) {
        guard tracking == nil, window.here else { return }
        cancel()
        let choice = PanelChoice(window: window, app: app)
        source = choice
        track()
        tracking = Task {
            while !Task.isCancelled && NSEvent.pressedMouseButtons & 1 != 0 {
                track()
                try? await Task.sleep(for: .milliseconds(16))
            }
            if Task.isCancelled { return }
            if strip {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            _ = finish(choice)
        }
    }

    private func track() {
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
            target = nil
            return
        }
        display(on: screen, choosing: false)
        let hit = SnapTarget.hit(CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y))
        if target != hit {
            target = hit
            if let hit, let source, let area = area?(screen), !WindowPrefs.excludes(area, in: WindowPrefs.excludedDisplays()) {
                LayoutPreview.shared.show(hit.orderedFrames(in: area), choices: [source], on: screen)
            } else { LayoutPreview.shared.dismiss() }
        }
    }

    func finish(_ choice: PanelChoice) -> Bool {
        guard tracking != nil else { return false }
        track()
        tracking?.cancel()
        tracking = nil
        guard let target, let screen = panel.screen else { cancel(); return false }
        guard canTile(choice.window) else { cancel(); NSSound.beep(); return true }
        start(target, on: screen, with: [choice])
        return true
    }

    func start(_ target: SnapTarget, on screen: NSScreen, with choices: [PanelChoice]) {
        cancel()
        PanelPicker.shared.clear()
        self.target = target
        if !choices.isEmpty && apply?(target, choices, screen) != true {
            message = "Couldn’t move a window. Choose another."
        } else {
            picked = choices
        }
        if picked.count == target.layout.count { return cancel() }
        display(on: screen, choosing: true)
        loading = Task {
            let apps = await listWindowsInBackground()
            if Task.isCancelled { return }
            available = apps.compactMap { $0 }.filter { !$0.unread }.flatMap { entry in
                entry.windows.filter(\.here).map { PanelChoice(window: $0, app: entry.app) }
            }
        }
    }

    func choose(_ choice: PanelChoice) {
        guard let target, let screen = panel.screen, !picked.contains(where: { $0.id == choice.id }) else { return }
        guard canTile(choice.window) else { message = "This window can’t be resized. Choose another."; return }
        message = ""
        let next = picked + [choice]
        guard apply?(target, next, screen) == true else {
            message = "Couldn’t move this window. Choose another."
            return
        }
        picked = next
        if next.count == target.layout.count { cancel() }
        else { display(on: screen, choosing: true) }
    }

    func cancel() {
        LayoutPreview.shared.dismiss()
        tracking?.cancel()
        tracking = nil
        loading?.cancel()
        loading = nil
        panel.orderOut(nil)
        target = nil
        source = nil
        picked = []
        available = nil
        message = ""
    }
}

private struct SnapBar: View {
    let picker: SnapPicker
    let choosing: Bool

    var body: some View {
        VStack(spacing: 0) {
            if choosing {
                HStack {
                    Text(picker.message.isEmpty ? "Choose a window for this panel" : picker.message)
                        .font(.headline)
                    Spacer()
                    Button { picker.cancel() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                        .buttonStyle(.plain).help("Stop arranging").accessibilityLabel("Stop arranging")
                }.padding(14)
                Divider()
                if let available = picker.available {
                    let remaining = available.filter { item in !picker.picked.contains { $0.id == item.id } }
                    if remaining.isEmpty { Text("No other windows on this desktop").padding() }
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 12)], spacing: 12) {
                            ForEach(remaining) { item in
                                Button { picker.choose(item) } label: {
                                    VStack(spacing: 6) {
                                        Color.clear.frame(height: 94).overlay {
                                            if let image = lastPreview(of: item.id) {
                                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                                            } else {
                                                AppImage(app: item.app, size: 48)
                                            }
                                        }
                                        HStack {
                                            AppImage(app: item.app, size: 18)
                                            Text(item.window.title).lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                    }
                                    .padding(9)
                                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).help(item.window.title)
                            }
                        }.padding(12)
                    }
                } else { ProgressView().padding(); Spacer() }
            } else {
                Text("Drop into a panel").font(.headline).frame(height: 30)
                HStack(spacing: 12) {
                    ForEach(PanelLayout.allCases, id: \.self) { layout in diagram(layout) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func diagram(_ layout: PanelLayout) -> some View {
        let cells = SnapTarget.cells(layout)
        return ZStack(alignment: .topLeading) {
            ForEach(cells.indices, id: \.self) { index in
                let rect = cells[index]
                let selected = picker.target == SnapTarget(layout: layout, index: index)
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? Color.blue : Color.primary.opacity(0.18))
                    .frame(width: rect.width - 4, height: rect.height - 4)
                    .offset(x: rect.minX - cells[0].minX + 2, y: rect.minY - 30 + 2)
            }
        }.frame(width: 112, height: 72, alignment: .topLeading)
    }
}
