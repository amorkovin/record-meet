import AppKit

/// The menu bar icon: always the same record circle, so it stays recognisable, with the state
/// shown on top of it — red while recording, a small badge while something runs in the background.
enum StatusIcon {
    enum Badge {
        case transcribing
        case transcriptionPaused
        case saving

        var symbol: String {
            switch self {
            case .transcribing: return "text.bubble.fill"
            case .transcriptionPaused: return "pause.fill"
            case .saving: return "arrow.down.circle.fill"
            }
        }
    }

    static func image(symbol: String, tint: NSColor?, badge: Badge?) -> NSImage? {
        func load(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage? {
            var configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            // Filled symbols have two layers: the mark inside stays white, the disc takes the colour.
            if let tint {
                let colors = name.hasSuffix("circle.fill") && name != Badge.saving.symbol ? [.white, tint] : [tint]
                configuration = configuration.applying(NSImage.SymbolConfiguration(paletteColors: colors))
            }
            return NSImage(systemSymbolName: name, accessibilityDescription: "Record Meet")?.withSymbolConfiguration(configuration)
        }
        guard let base = load(symbol, size: 15, weight: .regular) else { return nil }
        guard let badge, let mark = load(badge.symbol, size: 7.5, weight: .bold) else {
            base.isTemplate = tint == nil
            return base
        }

        // The badge sits at the bottom right, partly outside the circle, with a clear outline
        // around it so the two shapes do not run together.
        let size = NSSize(width: base.size.width + 5, height: max(base.size.height, 18))
        let image = NSImage(size: size, flipped: false) { _ in
            base.draw(at: NSPoint(x: 0, y: (size.height - base.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
            let frame = NSRect(x: size.width - mark.size.width, y: 0, width: mark.size.width, height: mark.size.height)
            // Erase the badge's own shape, slightly shifted in every direction, then draw it.
            for step in 0..<12 {
                let angle = CGFloat(step) / 12 * 2 * .pi
                mark.draw(in: frame.offsetBy(dx: cos(angle) * 1.3, dy: sin(angle) * 1.3), from: .zero, operation: .destinationOut, fraction: 1)
            }
            mark.draw(in: frame)
            return true
        }
        // Template images follow the menu bar's light or dark appearance; a tinted one keeps its colour.
        image.isTemplate = tint == nil
        return image
    }
}
