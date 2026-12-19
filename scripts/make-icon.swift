// Draws the app icon (two sheets with a two-way arrow between them) and writes an .iconset folder.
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
    NSGradient(starting: NSColor(red: 1.00, green: 0.66, blue: 0.18, alpha: 1),
               ending: NSColor(red: 0.90, green: 0.27, blue: 0.22, alpha: 1))!.draw(in: body, angle: -90)

    // Two sheets, leaning away from each other.
    for (index, angle) in [7.0, -7.0].enumerated() {
        let centerX: CGFloat = index == 0 ? 345 : 679
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: centerX * s, yBy: 512 * s)
        turn.rotate(byDegrees: angle)
        turn.translateX(by: -centerX * s, yBy: -512 * s)
        turn.concat()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.28)
        shadow.shadowBlurRadius = 30 * s
        shadow.shadowOffset = NSSize(width: 0, height: -12 * s)
        shadow.set()
        NSColor(white: 1, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect(centerX - 150, 250, 300, 524), xRadius: 40 * s, yRadius: 40 * s).fill()
        NSShadow().set()
        (index == 0 ? NSColor(red: 0.13, green: 0.20, blue: 0.36, alpha: 1) : NSColor(white: 0.70, alpha: 1)).setFill()
        NSBezierPath(roundedRect: rect(centerX - 118, 682, 236, 54), xRadius: 18 * s, yRadius: 18 * s).fill()
        for row in 0..<4 {
            let width: CGFloat = [210, 150, 190, 120][row]
            NSColor(white: index == 0 && row == 1 ? 0.25 : 0.78, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect(centerX - 118, 590 - CGFloat(row) * 84, width, 36), xRadius: 18 * s, yRadius: 18 * s).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // The badge in the middle: files go both ways.
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = NSColor(white: 0, alpha: 0.35)
    glow.shadowBlurRadius = 26 * s
    glow.shadowOffset = NSSize(width: 0, height: -10 * s)
    glow.set()
    NSColor(red: 0.13, green: 0.20, blue: 0.36, alpha: 1).setFill()
    NSBezierPath(ovalIn: rect(352, 352, 320, 320)).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.setFill()
    for (y, direction) in [(570.0, 1.0), (454.0, -1.0)] {
        let tail = 512 - 92 * direction, neck = 512 + 28 * direction, tip = 512 + 100 * direction
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: tail * s, y: (y + 17) * s))
        arrow.line(to: NSPoint(x: neck * s, y: (y + 17) * s))
        arrow.line(to: NSPoint(x: neck * s, y: (y + 50) * s))
        arrow.line(to: NSPoint(x: tip * s, y: y * s))
        arrow.line(to: NSPoint(x: neck * s, y: (y - 50) * s))
        arrow.line(to: NSPoint(x: neck * s, y: (y - 17) * s))
        arrow.line(to: NSPoint(x: tail * s, y: (y - 17) * s))
        arrow.close()
        arrow.lineJoinStyle = .round
        arrow.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, pixels) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                       ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try draw(pixels).write(to: output.appendingPathComponent("icon_\(name).png"))
}
