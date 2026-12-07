import AppKit
import SwiftUI

/// What the recording window shows; the app delegate keeps it current.
final class RecordingControls: ObservableObject {
    @Published var elapsed = 0
    @Published var isPaused = false
    @Published var hasMicrophone = true
    @Published var isMicrophoneMuted = false

    var onPause: () -> Void = {}
    var onMicrophone: () -> Void = {}
    var onStop: () -> Void = {}

    var time: String {
        elapsed >= 3600
            ? String(format: "%d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60)
            : String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
    }
}

/// A small always-on-top window shown while recording: time, state, pause, microphone, stop.
/// It floats over full-screen meetings, can be dragged anywhere and never takes the focus.
final class RecordingPanel {
    static let shared = RecordingPanel()
    private static let originKey = "RecordingPanelOrigin"
    private var panel: NSPanel?
    private var moveObserver: NSObjectProtocol?

    func show(_ controls: RecordingControls) {
        guard panel == nil else { return }
        let hosting = NSHostingView(rootView: RecordingPanelView(controls: controls))
        let size = hosting.fittingSize
        let panel = ControlPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setFrameOrigin(Self.initialOrigin(for: size))
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in self?.saveOrigin() }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        saveOrigin()
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        moveObserver = nil
        panel?.close()
        panel = nil
    }

    /// Called by the view when a drag starts on it; the window server then moves the panel
    /// until the mouse button is released. (A SwiftUI hosting view swallows the clicks that
    /// `isMovableByWindowBackground` relies on, so the drag is started by hand.)
    func beginDrag() {
        guard let panel, let event = NSApp.currentEvent,
              event.type == .leftMouseDragged || event.type == .leftMouseDown else { return }
        panel.performDrag(with: event)
    }

    private func saveOrigin() {
        guard let panel else { return }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
    }

    /// Where it was left last time, if that place is still on a connected screen; otherwise
    /// top centre of the main screen (the questions appear top right).
    private static func initialOrigin(for size: NSSize) -> NSPoint {
        if let saved = UserDefaults.standard.string(forKey: originKey) {
            let frame = NSRect(origin: NSPointFromString(saved), size: size)
            if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) }) {
                let area = screen.visibleFrame
                return NSPoint(
                    x: min(max(frame.minX, area.minX), max(area.minX, area.maxX - size.width)),
                    y: min(max(frame.minY, area.minY), max(area.minY, area.maxY - size.height)))
            }
        }
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return .zero }
        return NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 12)
    }
}

private final class ControlPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Drawn by SwiftUI itself (not an AppKit control), with a highlight under the pointer.
private struct PanelButtonStyle: ButtonStyle {
    struct Content: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(Color.primary.opacity(configuration.isPressed ? 0.2 : hovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { hovered = $0 }
        }
    }

    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration) }
}

/// The ridged handle at the left edge that says "drag me". The whole panel drags; the grip
/// only shows where to take hold of it, with an open hand under the pointer.
private struct DragGrip: View {
    @State private var hovered = false

    var body: some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                GridRow {
                    ForEach(0..<2, id: \.self) { _ in
                        Circle().frame(width: 3, height: 3)
                    }
                }
            }
        }
        .foregroundStyle(.tertiary)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { inside in
            guard inside != hovered else { return }
            hovered = inside
            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hovered { NSCursor.pop(); hovered = false } }
        .help("Drag to move")
    }
}

struct RecordingPanelView: View {
    @ObservedObject var controls: RecordingControls
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 10) {
            DragGrip()

            Group {
                if controls.isPaused {
                    Image(systemName: "pause.fill").foregroundStyle(.orange)
                } else {
                    Circle().fill(.red).frame(width: 11, height: 11)
                        .opacity(pulse ? 0.35 : 1)
                        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                        .onAppear { pulse = true }
                        .onDisappear { pulse = false }
                }
            }
            .frame(width: 14)
            .help(controls.isPaused ? "Recording paused" : "Recording")

            Text(controls.time)
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(controls.isPaused ? 0.5 : 1))
                .frame(minWidth: 48, alignment: .leading)

            Divider().frame(height: 18)

            button(controls.isPaused ? "play.fill" : "pause.fill",
                   help: (controls.isPaused ? "Resume recording" : "Pause") + hint(.pause), action: controls.onPause)

            button(controls.hasMicrophone && !controls.isMicrophoneMuted ? "mic.fill" : "mic.slash.fill",
                   tint: controls.isMicrophoneMuted && controls.hasMicrophone ? .red : nil,
                   help: !controls.hasMicrophone ? "Microphone unavailable"
                       : controls.isMicrophoneMuted ? "My microphone is not being recorded — turn on" + hint(.microphone)
                       : "Don't record my microphone" + hint(.microphone),
                   action: controls.onMicrophone)
                .disabled(!controls.hasMicrophone)

            button("stop.fill", help: "Stop recording" + hint(.record), action: controls.onStop)
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 2).onChanged { _ in RecordingPanel.shared.beginDrag() })
        .fixedSize()
    }

    private func hint(_ action: ShortcutAction) -> String {
        action.shortcut.map { " (\($0.display))" } ?? ""
    }

    private func button(_ symbol: String, tint: Color? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint ?? .primary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PanelButtonStyle())
        .help(help)
    }
}
