// Draws the background of the dmg window: a soft gradient, an arrow from the app icon to the
// Applications link and a hint line. Writes background.png (540x380) and background@2x.png into
// the directory given as the only argument; dmgbuild combines them into a HiDPI TIFF.
// The geometry must match scripts/dmg/settings.py (window size, icon centres).
// Usage: swift scripts/dmg/background.swift <output-dir>
import AppKit

let size = CGSize(width: 540, height: 380)
let appCenter = CGPoint(x: 140, y: 170)   // Finder coordinates: origin top-left
let appsCenter = CGPoint(x: 400, y: 170)

func render(scale: CGFloat, to url: URL) throws {
    let width = Int(size.width * scale), height = Int(size.height * scale)
    guard let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw CocoaError(.fileWriteUnknown) }
    ctx.scaleBy(x: scale, y: scale)
    // Flip to top-left origin so the coordinates match Finder's icon positions.
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)

    // Background: the light blue-to-pink wash of the README pictures, corner to corner.
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 0.86, green: 0.91, blue: 0.99, alpha: 1),
            CGColor(srgbRed: 0.98, green: 0.90, blue: 0.93, alpha: 1),
        ] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])

    // Arrow between the icons: a rounded shaft and an open chevron head.
    let y = appCenter.y
    let start = appCenter.x + 78, end = appsCenter.x - 78
    ctx.setStrokeColor(CGColor(srgbRed: 0.45, green: 0.47, blue: 0.56, alpha: 0.8))
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: start, y: y))
    ctx.addLine(to: CGPoint(x: end, y: y))
    ctx.move(to: CGPoint(x: end - 16, y: y - 16))
    ctx.addLine(to: CGPoint(x: end, y: y))
    ctx.addLine(to: CGPoint(x: end - 16, y: y + 16))
    ctx.strokePath()

    // Hint line near the bottom, centred. Draw text unflipped.
    let text = "Drag Record Meet to Applications to install"
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 0.36, green: 0.38, blue: 0.46, alpha: 1),
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    ctx.saveGState()
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = CGPoint(x: (size.width - bounds.width) / 2 - bounds.minX, y: 62)
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    guard let image = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = size // 72 dpi at 1x, 144 dpi at 2x
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url)
}

let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write(Data("usage: background.swift <output-dir>\n".utf8))
    exit(2)
}
let dir = URL(fileURLWithPath: args[1], isDirectory: true)
try render(scale: 1, to: dir.appendingPathComponent("background.png"))
try render(scale: 2, to: dir.appendingPathComponent("background@2x.png"))
