import AppKit
import SwiftUI

/// A small question in the top right corner of the screen, like a notification but with
/// buttons that are always visible, shown over full-screen apps, and needing no permission.
/// It never takes focus away from the meeting.
final class PromptPanel {
    static let shared = PromptPanel()

    private var panel: NSPanel?
    private var timeout: Timer?

    func show(
        title: String, message: String, confirm: String, cancel: String,
        timeout seconds: TimeInterval, onConfirm: @escaping () -> Void
    ) {
        dismiss()
        let view = PromptView(
            title: title, message: message, confirm: confirm, cancel: cancel,
            onConfirm: { [weak self] in
                self?.dismiss()
                onConfirm()
            },
            onCancel: { [weak self] in self?.dismiss() })
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize

        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.maxX - size.width - 16, y: area.maxY - size.height - 12))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        Log.write("Prompt shown: \(title) at \(panel.frame)")

        timeout = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.dismiss() }
    }

    func dismiss() {
        timeout?.invalidate()
        timeout = nil
        panel?.close()
        panel = nil
    }
}

/// A borderless panel refuses clicks on its buttons unless it may become key.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct PromptView: View {
    let title: String
    let message: String
    let confirm: String
    let cancel: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "record.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            VStack(spacing: 6) {
                Button(action: onConfirm) { Text(confirm).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button(action: onCancel) { Text(cancel).frame(maxWidth: .infinity) }
            }
            .frame(width: 110)
        }
        .padding(14)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator))
    }
}
