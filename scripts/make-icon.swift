// Draws the app icon and writes RecordMeet/Assets.xcassets/AppIcon.appiconset.
// Run from the project root: swift scripts/make-icon.swift
import AppKit

/// The record circle of the menu bar icon (a ring around a dot), red on a dark rounded square.
func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let pixels = Int(size)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    let unit = size / 1024

    // Apple's macOS icon grid: an 824 pt rounded square on a 1024 pt canvas, with a soft shadow.
    let body = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let shape = CGPath(roundedRect: body, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 24 * unit, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    context.addPath(shape)
    context.setFillColor(NSColor.black.cgColor)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    let background = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [NSColor(red: 0.24, green: 0.25, blue: 0.29, alpha: 1).cgColor, NSColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1).cgColor] as CFArray,
        locations: [0, 1])!
    context.drawLinearGradient(background, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])
    context.restoreGState()

    let center = CGPoint(x: body.midX, y: body.midY)
    // The ring.
    context.setStrokeColor(NSColor(white: 0.96, alpha: 1).cgColor)
    context.setLineWidth(46 * unit)
    context.strokeEllipse(in: CGRect(x: center.x - 255 * unit, y: center.y - 255 * unit, width: 510 * unit, height: 510 * unit))
    // The dot, with a slight top-to-bottom gradient.
    let dot = CGRect(x: center.x - 150 * unit, y: center.y - 150 * unit, width: 300 * unit, height: 300 * unit)
    context.saveGState()
    context.addEllipse(in: dot)
    context.clip()
    let red = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [NSColor(red: 1.0, green: 0.36, blue: 0.33, alpha: 1).cgColor, NSColor(red: 0.90, green: 0.16, blue: 0.19, alpha: 1).cgColor] as CFArray,
        locations: [0, 1])!
    context.drawLinearGradient(red, start: CGPoint(x: dot.midX, y: dot.maxY), end: CGPoint(x: dot.midX, y: dot.minY), options: [])
    context.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

let folder = URL(fileURLWithPath: "RecordMeet/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let bitmap = drawIcon(size: CGFloat(points * scale))
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("Contents.json"))
try #"{"info":{"author":"xcode","version":1}}"#.write(
    to: URL(fileURLWithPath: "RecordMeet/Assets.xcassets/Contents.json"), atomically: true, encoding: .utf8)
print("Icon written to \(folder.path)")
