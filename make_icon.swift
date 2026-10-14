import AppKit
import Foundation

// Generates a simple app icon: a rounded gradient tile with "A한あ" stacked,
// rendered at 1024×1024 and written as PNG to the path given as argv[1].

let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let rect = NSRect(x: 0, y: 0, width: size, height: size)

// Rounded background with a diagonal gradient (indigo → teal).
let radius = size * 0.22
let path = NSBezierPath(roundedRect: rect.insetBy(dx: size * 0.06, dy: size * 0.06),
                        xRadius: radius, yRadius: radius)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.30, green: 0.28, blue: 0.85, alpha: 1.0),
    NSColor(calibratedRed: 0.13, green: 0.62, blue: 0.66, alpha: 1.0),
])!
gradient.draw(in: path, angle: -45)

// Three glyphs, one per language, laid out left/center/right-ish.
func draw(_ s: String, font: NSFont, color: NSColor, at center: NSPoint) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    let str = NSAttributedString(string: s, attributes: attrs)
    let bounds = str.size()
    let origin = NSPoint(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2)
    str.draw(at: origin)
}

let glyphFont = NSFont.systemFont(ofSize: size * 0.30, weight: .bold)
let white = NSColor.white
// Three glyphs on a gentle diagonal, spaced so they don't overlap:
// A (en) upper-left, 한 (ko) center, あ (ja) lower-right.
draw("A", font: glyphFont, color: white.withAlphaComponent(0.95), at: NSPoint(x: size * 0.31, y: size * 0.70))
draw("한", font: glyphFont, color: white,                          at: NSPoint(x: size * 0.50, y: size * 0.50))
draw("あ", font: glyphFont, color: white.withAlphaComponent(0.95), at: NSPoint(x: size * 0.69, y: size * 0.30))

image.unlockFocus()

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write("usage: make_icon <out.png>\n".data(using: .utf8)!)
    exit(1)
}
let outPath = CommandLine.arguments[1]
guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write("failed to render png\n".data(using: .utf8)!)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
