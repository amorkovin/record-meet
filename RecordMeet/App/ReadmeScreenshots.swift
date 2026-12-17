import AppKit
import SwiftUI

/// Development aid: draws the pictures used in the README, in light and dark, without putting
/// a window on the screen. Run through `scripts/screenshots.sh`.
enum ReadmeScreenshots {
    private static let schemes: [(name: String, scheme: ColorScheme, appearance: NSAppearance.Name)] = [
        ("light", .light, .aqua), ("dark", .dark, .darkAqua),
    ]
    private static let tabs = ["general", "recording", "transcription"]

    static func write(to folder: URL, settings: SettingsModel, completion: @escaping () -> Void) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in schemes {
            render(Hero(), scheme: item.scheme, to: folder.appendingPathComponent("hero-\(item.name).png"))
            render(Panels(), scheme: item.scheme, to: folder.appendingPathComponent("panel-\(item.name).png"))
            render(Icons(), scheme: item.scheme, to: folder.appendingPathComponent("icons-\(item.name).png"))
            render(FeatureApps(), scheme: item.scheme, to: folder.appendingPathComponent("feature-apps-\(item.name).png"))
            render(FeatureQuiet(), scheme: item.scheme, to: folder.appendingPathComponent("feature-quiet-\(item.name).png"))
            render(FeaturePrompts(), scheme: item.scheme, to: folder.appendingPathComponent("feature-prompts-\(item.name).png"))
            render(FeatureTranscript(), scheme: item.scheme, to: folder.appendingPathComponent("feature-transcript-\(item.name).png"))
            render(FeatureMicrophone(), scheme: item.scheme, to: folder.appendingPathComponent("feature-microphone-\(item.name).png"))
            render(FeatureSource(), scheme: item.scheme, to: folder.appendingPathComponent("feature-source-\(item.name).png"))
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

    // MARK: - Key features

    /// The four pictures at the top of the README share one size, so they sit in a grid.
    private struct FeatureCard<Content: View>: View {
        @ViewBuilder var content: Content
        var body: some View {
            content
                .frame(width: 460, height: 280)
                .background(Backdrop())
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private struct Chip: View {
        let symbol: String
        let text: String
        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text(text).font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator))
        }
    }

    /// Any meeting app: the names of a few, and the recording window under them.
    private struct FeatureApps: View {
        var body: some View {
            FeatureCard {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Chip(symbol: "video.fill", text: "Microsoft Teams")
                        Chip(symbol: "video.fill", text: "Zoom")
                        Chip(symbol: "headphones", text: "Slack")
                    }
                    HStack(spacing: 10) {
                        Chip(symbol: "globe", text: "Google Meet")
                        Chip(symbol: "ellipsis", text: "any other app")
                    }
                    Image(systemName: "arrow.down").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                    RecordingPanelView(controls: controls(elapsed: 754))
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                }
            }
        }
    }

    /// A call as the others see it: the people only, no recording bot and no notice.
    private struct FeatureQuiet: View {
        @Environment(\.colorScheme) private var scheme
        private let people: [(String, Color)] = [("Anna", .blue), ("Ben", .green), ("Chloe", .orange), ("You", .purple)]

        var body: some View {
            FeatureCard {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 9, height: 9) }
                        Spacer()
                        Text("Weekly sync").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        Spacer()
                        Label("4", systemImage: "person.2.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    Divider()
                    HStack(spacing: 10) {
                        ForEach(people, id: \.0) { person in
                            VStack(spacing: 8) {
                                Image(systemName: "person.crop.circle.fill").font(.system(size: 34))
                                    .foregroundStyle(person.1.opacity(0.85))
                                Text(person.0).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            }
                            .frame(width: 82, height: 92)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(14)
                    Divider()
                    Label("No bot in the call, no recording notice", systemImage: "eye.slash.fill")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        .frame(height: 34)
                }
                .frame(width: 392)
                .background(scheme == .dark ? Color(white: 0.17) : Color.white.opacity(0.9),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
                .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
            }
        }
    }

    /// The two questions: when a meeting starts and when it ends.
    private struct FeaturePrompts: View {
        var body: some View {
            FeatureCard {
                VStack(spacing: 22) {
                    PromptView(title: "Meeting in Google Meet", message: "Record it?", confirm: "Record", cancel: "Not Now",
                               onConfirm: {}, onCancel: {})
                    PromptView(title: "The meeting has ended", message: "Stop recording?", confirm: "Stop", cancel: "Continue",
                               onConfirm: {}, onCancel: {})
                }
                .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
            }
        }
    }

    /// A transcript with its speakers, and where it can be made.
    private struct FeatureTranscript: View {
        @Environment(\.colorScheme) private var scheme
        private let lines: [(String, String, String)] = [
            ("00:04", "Participants", "Good morning. Can you hear me?"),
            ("00:09", "Me", "Yes, loud and clear."),
            ("00:12", "Participants", "Great. Let's begin."),
        ]

        var body: some View {
            FeatureCard {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(lines, id: \.0) { line in
                            (Text("[\(line.0)] ").foregroundColor(.secondary)
                                + Text(line.1 + ": ").fontWeight(.semibold).foregroundColor(line.1 == "Me" ? .blue : .primary)
                                + Text(line.2))
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                    .padding(14)
                    .frame(width: 404, alignment: .leading)
                    .background(scheme == .dark ? Color(white: 0.17) : Color.white.opacity(0.9),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.2), radius: 14, y: 6)

                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Chip(symbol: "laptopcomputer", text: "Whisper")
                            Chip(symbol: "laptopcomputer", text: "Apple speech recognition")
                        }
                        HStack(spacing: 8) {
                            Chip(symbol: "cloud.fill", text: "OpenAI")
                            Chip(symbol: "cloud.fill", text: "Google Gemini")
                        }
                    }
                }
            }
        }
    }

    /// The microphone button: your voice recorded, then left out.
    private struct FeatureMicrophone: View {
        var body: some View {
            FeatureCard {
                VStack(spacing: 14) {
                    RecordingPanelView(controls: controls(elapsed: 754))
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                    Image(systemName: "arrow.down").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                    RecordingPanelView(controls: controls(elapsed: 761, muted: true))
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                    Chip(symbol: "keyboard", text: "⌃⌥⌘M")
                        .padding(.top, 6)
                }
            }
        }
    }

    /// What gets into the recording by default: the meeting app, and nothing else the Mac plays.
    private struct FeatureSource: View {
        private let rows: [(String, String, Bool)] = [
            ("video.fill", "Meeting app", true),
            ("music.note", "Music", false),
            ("bell.fill", "Notifications", false),
            ("play.rectangle.fill", "Videos in other apps", false),
        ]

        var body: some View {
            FeatureCard {
                VStack(spacing: 10) {
                    ForEach(rows, id: \.1) { row in
                        HStack(spacing: 10) {
                            Image(systemName: row.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                                .frame(width: 20)
                            Text(row.1).font(.system(size: 13, weight: .medium))
                                .foregroundStyle(row.2 ? .primary : .secondary)
                            Spacer()
                            if row.2 {
                                Label("recorded", systemImage: "record.circle.fill")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.red)
                            } else {
                                Label("left out", systemImage: "speaker.slash.fill")
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(width: 320, height: 40)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
                        .opacity(row.2 ? 1 : 0.75)
                    }
                }
            }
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
