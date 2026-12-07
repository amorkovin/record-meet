import AppKit
import SwiftUI

/// Development aid: draws the menu bar icons and the recording window into PNG files, to look at
/// them without a screen capture.
enum Preview {
    static func write(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let icons: [(String, String, NSColor?, StatusIcon.Badge?)] = [
            ("idle", "record.circle", nil, nil),
            ("transcribing", "record.circle", nil, .transcribing),
            ("transcription-paused", "record.circle", nil, .transcriptionPaused),
            ("saving", "record.circle", nil, .saving),
            ("recording", "record.circle.fill", .systemRed, nil),
            ("recording-transcribing", "record.circle.fill", .systemRed, .transcribing),
            ("paused", "pause.circle.fill", .systemOrange, nil),
        ]
        let scale: CGFloat = 8
        let cell = NSSize(width: 34, height: 24)
        let strip = NSImage(size: NSSize(width: cell.width * CGFloat(icons.count) * scale, height: cell.height * scale), flipped: false) { rect in
            NSColor(white: 0.93, alpha: 1).setFill()
            rect.fill()
            for (index, icon) in icons.enumerated() {
                guard let image = StatusIcon.image(symbol: icon.1, tint: icon.2, badge: icon.3) else { continue }
                let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                let origin = NSPoint(x: (CGFloat(index) + 0.5) * cell.width * scale - size.width / 2, y: (rect.height - size.height) / 2)
                image.draw(in: NSRect(origin: origin, size: size))
            }
            return true
        }
        save(strip, to: folder.appendingPathComponent("icons.png"))

        for (name, paused, muted) in [("panel-recording", false, false), ("panel-paused-muted", true, true)] {
            let controls = RecordingControls()
            controls.elapsed = 754
            controls.isPaused = paused
            controls.isMicrophoneMuted = muted
            let image = MainActor.assumeIsolated { () -> NSImage? in
                let renderer = ImageRenderer(content: RecordingPanelView(controls: controls).padding(24).background(Color(white: 0.85)))
                renderer.scale = 3
                return renderer.nsImage
            }
            if let image { save(image, to: folder.appendingPathComponent(name + ".png")) }
        }
    }

    /// A picture of one of the app's own windows, title bar included.
    static func capture(_ window: NSWindow, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let view = window.contentView?.superview ?? window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        Log.write("Preview written: \(url.path)")
    }

    private static func save(_ image: NSImage, to url: URL) {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        Log.write("Preview written: \(url.path)")
    }
}
