import AppKit

// Mac icon at a 1024-point design size, rendered at each iconset resolution.
func draw() {
    func color(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    func path(_ pts: [(CGFloat, CGFloat)], color c: Int, width: CGFloat) {
        let line = NSBezierPath()
        line.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        for p in pts.dropFirst() { line.line(to: CGPoint(x: p.0, y: p.1)) }
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        line.lineWidth = width
        color(c).setStroke()
        line.stroke()
    }
    let bg = NSBezierPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
    shadow.shadowBlurRadius = 26
    shadow.shadowOffset = CGSize(width: 0, height: -14)
    shadow.set()
    color(0x10051c).setFill()
    bg.fill()
    NSGraphicsContext.restoreGraphicsState()
    bg.addClip()
    NSGradient(colors: [color(0x0c0820), color(0x28105a), color(0x08091e)])!.draw(in: bg, angle: 65)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(ovalIn: CGRect(x: 393, y: 290, width: 477, height: 477)).addClip()
    let stripes = NSBezierPath()
    stripes.appendRect(CGRect(x: 385, y: 605, width: 504, height: 170))
    for i in 0..<7 { stripes.appendRect(CGRect(x: 385, y: 549 - 46 * i, width: 504, height: 42 - i * 5)) }
    NSGradient(starting: color(0x632cfa), ending: color(0xff428e))!.draw(in: stripes, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
    color(0x0d0925).setFill()
    for (i, h) in [155, 210, 144, 209, 240, 170, 210, 345, 254, 390, 288, 476, 300, 250].enumerated() {
        NSBezierPath(rect: CGRect(x: 68 + i * 65, y: 85, width: 68, height: h)).fill()
    }
    let glow = NSShadow()
    glow.shadowColor = color(0x00f3e4).withAlphaComponent(0.54)
    glow.shadowBlurRadius = 40
    glow.set()
    path([(261, 690), (451, 512), (261, 334)], color: 0x54fff3, width: 82)
    path([(509, 334), (731, 334)], color: 0xffffff, width: 76)
    color(0x6adfff).withAlphaComponent(0.42).setStroke()
    bg.lineWidth = 14
    bg.stroke()
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = dimension * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(dimension)x\(dimension)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(file))
    }
}
