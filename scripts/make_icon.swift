// Draws the app icon (1024×1024 PNG): the Overview disk ring in violet → green with the cleanup spark
// inside, on a graphite tile. Usage: swiftc make_icon.swift -o make_icon && ./make_icon out.png
import AppKit

let size: CGFloat = 1024
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
    NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * t, green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
            blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t, alpha: 1)
}
let violet = rgb(0x8B7CF6), green = rgb(0x34D399)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: an 824 pt rounded square centred in 1024, a soft shadow under it.
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let tile = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
NSColor.black.setFill()
tile.fill()
NSGraphicsContext.current?.restoreGraphicsState()

NSGraphicsContext.current?.saveGraphicsState()
tile.addClip()
NSGradient(colors: [rgb(0x2B2C35), rgb(0x16171B)])!.draw(in: rect, angle: -90)
NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])!
    .draw(in: NSRect(x: rect.minX, y: rect.maxY - 260, width: rect.width, height: 260), angle: -90)

let center = NSPoint(x: 512, y: 512)
let r: CGFloat = 258, w: CGFloat = 78
ctx.setLineWidth(w)
ctx.setStrokeColor(rgb(0x34353F).cgColor)
ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()
// The arc goes clockwise from the top and fades violet → green, like the disk ring on the Overview.
let start = CGFloat.pi / 2, sweep = CGFloat.pi * 2 * 0.72, steps = 180
for i in 0..<steps {
    let a0 = start - sweep * CGFloat(i) / CGFloat(steps)
    let a1 = start - sweep * CGFloat(i + 1) / CGFloat(steps) - 0.004
    ctx.setStrokeColor(mix(violet, green, CGFloat(i) / CGFloat(steps)).cgColor)
    ctx.addArc(center: center, radius: r, startAngle: a0, endAngle: a1, clockwise: true)
    ctx.strokePath()
}
for (a, c) in [(start, violet), (start - sweep, green)] {
    c.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x + cos(a) * r - w / 2, y: center.y + sin(a) * r - w / 2, width: w, height: w)).fill()
}

/// Four-pointed spark with curved sides.
func sparkle(_ c: NSPoint, _ r: CGFloat, _ color: NSColor) {
    let k: CGFloat = 0.22
    let p = NSBezierPath()
    p.move(to: NSPoint(x: c.x, y: c.y + r))
    for (dx, dy, nx, ny) in [(1.0, 1.0, 1.0, 0.0), (1.0, -1.0, 0.0, -1.0), (-1.0, -1.0, -1.0, 0.0), (-1.0, 1.0, 0.0, 1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        let cp = NSPoint(x: c.x + r * k * dx, y: c.y + r * k * dy)
        p.curve(to: NSPoint(x: c.x + r * nx, y: c.y + r * ny), controlPoint1: cp, controlPoint2: cp)
    }
    p.close()
    color.setFill()
    p.fill()
}
sparkle(center, 166, .white)
sparkle(NSPoint(x: center.x + 124, y: center.y + 124), 38, NSColor.white.withAlphaComponent(0.85))
NSGraphicsContext.current?.restoreGraphicsState()

// A thin inner edge so the tile does not melt into a dark Dock.
rgb(0xFFFFFF, 0.08).setStroke()
let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), xRadius: 184, yRadius: 184)
edge.lineWidth = 3
edge.stroke()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
