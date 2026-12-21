import SwiftUI
import AppKit

struct PanelChoice: Identifiable {
    let window: Window
    let app: NSRunningApplication
    var id: Int { window.id }
}

extension PanelLayout {
    var count: Int {
        switch self {
        case .halves: 2
        case .top, .bottom: 3
        case .quarters: 4
        }
    }
}

@MainActor @Observable final class PanelPicker {
    static let shared = PanelPicker()
    private(set) var choices: [PanelChoice] = []
    var message = ""
    @ObservationIgnored var apply: ((PanelLayout) -> Void)?
    @ObservationIgnored private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 480, height: 76),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = FirstClickView(rootView: AnyView(PickerBar(picker: self)))
        return panel
    }()

    func updateSelection(_ window: Window, app: NSRunningApplication) {
        message = ""
        if let index = choices.firstIndex(where: { $0.id == window.id }) {
            choices.remove(at: index)
            return
        }
        guard window.here, choices.count < 4 else {
            message = window.here ? "Remove a window first" : "Window on another desktop"
            return
        }
        choices.append(PanelChoice(window: window, app: app))
    }

    func toggle(_ window: Window, app: NSRunningApplication) {
        updateSelection(window, app: app)
        if !message.isEmpty { return NSSound.beep() }
        if choices.isEmpty { return clear() }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
           !panel.isVisible || panel.screen != screen {
            let area = screen.visibleFrame
            panel.setFrameTopLeftPoint(CGPoint(x: area.midX - panel.frame.width / 2, y: area.maxY - 12))
        }
        panel.orderFrontRegardless()
    }

    func clear() {
        choices.removeAll()
        message = ""
        panel.orderOut(nil)
    }
}

struct SelectionMark: View {
    let id: Int
    var body: some View {
        if let index = PanelPicker.shared.choices.firstIndex(where: { $0.id == id }) {
            RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3)
                .overlay(alignment: .bottomLeading) {
                    Text("\(index + 1)").font(.headline).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Color.accentColor, in: Circle()).padding(5)
                }
                .allowsHitTesting(false)
        }
    }
}

private struct PickerBar: View {
    let picker: PanelPicker
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Arrange Windows").font(.headline)
                Text(picker.message.isEmpty ? "⌘-click to pick 2–4" : picker.message)
                    .font(.caption).lineLimit(2)
            }
            Spacer(minLength: 0)
            ForEach(Array(picker.choices.enumerated()), id: \.element.id) { index, item in
                Button { picker.toggle(item.window, app: item.app) } label: {
                    VStack(spacing: 2) {
                        AppImage(app: item.app, size: 30)
                        Text("\(index + 1)").font(.caption.bold())
                    }
                }
                .buttonStyle(.plain)
                .help("Remove \(item.window.title)")
            }
            Divider().frame(height: 32)
            ForEach(PanelLayout.allCases.filter { $0.count == picker.choices.count }, id: \.self) { layout in
                Button { picker.apply?(layout) } label: {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(layout.frames(in: CGRect(x: 0, y: 0, width: 64, height: 48)).enumerated()), id: \.offset) { i, rect in
                            Text("\(i + 1)").font(.caption.bold()).foregroundStyle(.white)
                                .frame(width: rect.width - 2, height: rect.height - 2)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                                .offset(x: rect.minX, y: rect.minY)
                        }
                    }.frame(width: 64, height: 48, alignment: .topLeading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(layout.rawValue).accessibilityLabel(layout.rawValue)
            }
            Button { picker.clear() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                .buttonStyle(.plain).help("Cancel arrangement")
        }
        .padding(.horizontal, 14).frame(width: 480, height: 76)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
