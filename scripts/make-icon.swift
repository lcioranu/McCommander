// Draws the app icon (two file panels) and writes an .iconset folder.
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s, y: y * s, width: w * s, height: h * s) }

    let body = NSBezierPath(roundedRect: rect(100, 100, 824, 824), xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: NSColor(red: 0.16, green: 0.36, blue: 0.72, alpha: 1),
               ending: NSColor(red: 0.07, green: 0.17, blue: 0.42, alpha: 1))!.draw(in: body, angle: -90)

    for (index, x) in [190.0, 530.0].enumerated() {
        let pane = NSBezierPath(roundedRect: rect(x, 230, 304, 564), xRadius: 34 * s, yRadius: 34 * s)
        NSColor(white: 1, alpha: 0.96).setFill()
        pane.fill()
        (index == 0 ? NSColor(red: 0.98, green: 0.72, blue: 0.16, alpha: 1) : NSColor(white: 0.72, alpha: 1)).setFill()
        NSBezierPath(roundedRect: rect(x + 28, 716, 248, 46), xRadius: 14 * s, yRadius: 14 * s).fill()
        for row in 0..<6 {
            let y = 636 - CGFloat(row) * 68
            let isCursor = index == 0 && row == 2
            if isCursor {
                NSColor(red: 0.16, green: 0.36, blue: 0.72, alpha: 0.25).setFill()
                NSBezierPath(roundedRect: rect(x + 18, y - 14, 268, 58), xRadius: 10 * s, yRadius: 10 * s).fill()
            }
            let marked = index == 0 && (row == 0 || row == 4)
            (marked ? NSColor(red: 0.85, green: 0.18, blue: 0.16, alpha: 1) : NSColor(white: 0.45, alpha: 1)).setFill()
            let width: CGFloat = [200, 150, 220, 120, 180, 140][row]
            NSBezierPath(roundedRect: rect(x + 34, y, width, 30), xRadius: 15 * s, yRadius: 15 * s).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, pixels) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                       ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try draw(pixels).write(to: output.appendingPathComponent("icon_\(name).png"))
}
