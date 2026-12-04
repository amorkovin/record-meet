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
    private var panel: NSPanel?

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
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        // Top centre by default (the questions appear top right); afterwards wherever it was dragged.
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 12))
        }
        panel.setFrameAutosaveName("RecordingPanel")
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.close()
        panel = nil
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

struct RecordingPanelView: View {
    @ObservedObject var controls: RecordingControls
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 10) {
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
            .help(controls.isPaused ? "Запись на паузе" : "Идёт запись")

            Text(controls.time)
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(controls.isPaused ? 0.5 : 1))
                .frame(minWidth: 48, alignment: .leading)

            Divider().frame(height: 18)

            button(controls.isPaused ? "play.fill" : "pause.fill",
                   help: (controls.isPaused ? "Продолжить запись" : "Пауза") + hint(.pause), action: controls.onPause)

            button(controls.hasMicrophone && !controls.isMicrophoneMuted ? "mic.fill" : "mic.slash.fill",
                   tint: controls.isMicrophoneMuted && controls.hasMicrophone ? .red : nil,
                   help: !controls.hasMicrophone ? "Микрофон недоступен"
                       : controls.isMicrophoneMuted ? "Мой микрофон не записывается — включить" + hint(.microphone)
                       : "Не записывать мой микрофон" + hint(.microphone),
                   action: controls.onMicrophone)
                .disabled(!controls.hasMicrophone)

            button("stop.fill", help: "Остановить запись" + hint(.record), action: controls.onStop)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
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
