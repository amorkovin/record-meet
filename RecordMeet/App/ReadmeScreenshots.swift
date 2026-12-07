import AppKit
import SwiftUI

/// Development aid: draws the pictures used in the README, in light and dark, without putting
/// a window on the screen. Run through `scripts/screenshots.sh`.
enum ReadmeScreenshots {
    private static let schemes: [(name: String, scheme: ColorScheme, appearance: NSAppearance.Name)] = [
        ("light", .light, .aqua), ("dark", .dark, .darkAqua),
    ]
    private static let tabs = ["general", "recording", "transcription", "cloud"]

    static func write(to folder: URL, settings: SettingsModel, completion: @escaping () -> Void) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in schemes {
            render(Hero(), scheme: item.scheme, to: folder.appendingPathComponent("hero-\(item.name).png"))
            render(Panels(), scheme: item.scheme, to: folder.appendingPathComponent("panel-\(item.name).png"))
            render(Icons(), scheme: item.scheme, to: folder.appendingPathComponent("icons-\(item.name).png"))
        }

        // The settings window is a real one, only never ordered in. Each tab gets a moment to
        // lay itself out before its picture is taken.
        SettingsPreview.skipKeychain()
        SettingsWindowController.shared.prepare(settings)
        var steps: [(scheme: Int, tab: Int)] = []
        for scheme in schemes.indices { for tab in tabs.indices { steps.append((scheme, tab)) } }
        func run(_ index: Int) {
            guard index < steps.count, let window = SettingsWindowController.shared.window else { return completion() }
            let step = steps[index]
            window.appearance = NSAppearance(named: schemes[step.scheme].appearance)
            SettingsWindowController.shared.select(tab: step.tab)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                SettingsWindowController.shared.select(tab: step.tab)
                let url = folder.appendingPathComponent("settings-\(tabs[step.tab])-\(schemes[step.scheme].name).png")
                capture(window, to: url)
                run(index + 1)
            }
        }
        run(0)
    }

    // MARK: - Pictures

    private struct Backdrop: View {
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.13, green: 0.15, blue: 0.24), Color(red: 0.28, green: 0.16, blue: 0.30)]
                    : [Color(red: 0.80, green: 0.87, blue: 0.98), Color(red: 0.97, green: 0.86, blue: 0.90)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// The two things seen during a meeting: the question when it starts and the recording window.
    private struct Hero: View {
        var body: some View {
            HStack(spacing: 44) {
                PromptView(title: "Meeting in Microsoft Teams", message: "Record it?", confirm: "Record", cancel: "Not Now",
                           onConfirm: {}, onCancel: {})
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                Image(systemName: "arrow.right").font(.system(size: 22, weight: .semibold)).foregroundStyle(.secondary)
                RecordingPanelView(controls: controls(elapsed: 754))
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 64)
            .background(Backdrop())
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    /// The recording window: recording, then paused with the microphone off.
    private struct Panels: View {
        var body: some View {
            HStack(spacing: 28) {
                RecordingPanelView(controls: controls(elapsed: 754))
                RecordingPanelView(controls: controls(elapsed: 1503, paused: true, muted: true))
            }
            .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
            .padding(32)
            .background(Backdrop())
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// The menu bar icon in each of its states.
    private struct Icons: View {
        @Environment(\.colorScheme) private var scheme
        private let states: [(String, String, NSColor?, StatusIcon.Badge?)] = [
            ("Idle", "record.circle", nil, nil),
            ("Recording", "record.circle.fill", .systemRed, nil),
            ("Paused", "pause.circle.fill", .systemOrange, nil),
            ("Saving", "record.circle", nil, .saving),
            ("Transcribing", "record.circle", nil, .transcribing),
        ]

        var body: some View {
            HStack(spacing: 30) {
                ForEach(states, id: \.0) { state in
                    VStack(spacing: 8) {
                        if let image = StatusIcon.image(symbol: state.1, tint: state.2, badge: state.3) {
                            Image(nsImage: image).renderingMode(state.2 == nil ? .template : .original)
                                .resizable().scaledToFit().frame(height: 24)
                                .foregroundStyle(.primary)
                        }
                        Text(state.0).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .frame(width: 72)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private static func controls(elapsed: Int, paused: Bool = false, muted: Bool = false) -> RecordingControls {
        let controls = RecordingControls()
        controls.elapsed = elapsed
        controls.isPaused = paused
        controls.isMicrophoneMuted = muted
        return controls
    }

    // MARK: - Drawing

    private static func render<Content: View>(_ view: Content, scheme: ColorScheme, to url: URL) {
        let image = MainActor.assumeIsolated { () -> NSImage? in
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
            renderer.scale = 2
            return renderer.nsImage
        }
        guard let tiff = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return }
        save(bitmap, to: url)
    }

    /// The window with its title bar, corners rounded and a shadow under it, as on screen.
    private static func capture(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)

        let size = view.bounds.size
        let margin: CGFloat = 36
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * scale), pixelsHigh: Int(canvas.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        output.size = canvas
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        let frame = NSRect(x: margin, y: margin + 6, width: size.width, height: size.height)
        let shape = NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 22
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        shape.addClip()
        bitmap.draw(in: frame)
        NSGraphicsContext.restoreGraphicsState()
        save(output, to: url)
    }

    private static func save(_ bitmap: NSBitmapImageRep, to url: URL) {
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        Log.write("Screenshot written: \(url.path)")
    }
}
