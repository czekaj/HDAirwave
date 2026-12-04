import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = destination.appendingPathComponent("HDAirwave.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let base = NSBezierPath(roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 194, yRadius: 194)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
shadow.shadowBlurRadius = 38; shadow.shadowOffset = NSSize(width: 0, height: -16); shadow.set()
NSColor(calibratedRed: 0.09, green: 0.14, blue: 0.12, alpha: 1).setFill(); base.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: NSColor(calibratedRed: 0.21, green: 0.31, blue: 0.26, alpha: 1), ending: NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.09, alpha: 1))!.draw(in: base, angle: -60)
NSColor.white.withAlphaComponent(0.15).setStroke(); base.lineWidth = 2; base.stroke()
let mint = NSColor(calibratedRed: 0.71, green: 0.96, blue: 0.79, alpha: 1)
mint.setStroke(); mint.setFill()
let dot = NSBezierPath(ovalIn: NSRect(x: 479, y: 535, width: 66, height: 66)); dot.fill()
let stem = NSBezierPath(); stem.move(to: NSPoint(x: 512, y: 527)); stem.line(to: NSPoint(x: 512, y: 339))
stem.lineWidth = 28; stem.lineCapStyle = .round; stem.stroke()
let foot = NSBezierPath(); foot.move(to: NSPoint(x: 450, y: 331)); foot.line(to: NSPoint(x: 574, y: 331)); foot.lineWidth = 28; foot.lineCapStyle = .round; foot.stroke()
for radius in [CGFloat(108), CGFloat(190), CGFloat(272)] {
    for (start, end) in [(CGFloat(-44), CGFloat(44)), (CGFloat(136), CGFloat(224))] {
        let arc = NSBezierPath(); arc.appendArc(withCenter: NSPoint(x: 512, y: 568), radius: radius, startAngle: start, endAngle: end)
        arc.lineWidth = 25; arc.lineCapStyle = .round; arc.stroke()
    }
}
image.unlockFocus()
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels)); NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
