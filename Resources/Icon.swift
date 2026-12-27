import AppKit
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func draw(_ n: Int, _ scale: Int) throws {
    let size = n * scale
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    func fill(_ shape: NSBezierPath, _ top: Int, _ bottom: Int) {
        NSGradient(starting: color(top), ending: color(bottom))!.draw(in: shape, angle: -90)
        NSColor.white.withAlphaComponent(0.45).setStroke()
        shape.lineWidth = 6
        shape.stroke()
    }
    func shadow(_ y: CGFloat, _ blur: CGFloat) {
        let s = NSShadow()
        s.shadowColor = color(0x00154D).withAlphaComponent(0.29)
        s.shadowBlurRadius = blur * CGFloat(size) / 1024
        s.shadowOffset = .init(width: 0, height: y * CGFloat(size) / 1024)
        s.set()
    }
    shadow(-11, 18)
    fill(NSBezierPath(roundedRect: .init(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185),
         0xFBFEFF, 0xC6E0FF)
    func card(_ x: CGFloat, _ angle: CGFloat, _ start: Int, _ end: Int) {
        NSGraphicsContext.saveGraphicsState()
        ctx.cgContext.translateBy(x: x, y: 542)
        ctx.cgContext.rotate(by: angle)
        shadow(-10, 14)
        fill(NSBezierPath(roundedRect: .init(x: -172, y: -224, width: 344, height: 448),
                          xRadius: 60, yRadius: 60), start, end)
        NSGraphicsContext.restoreGraphicsState()
    }
    card(405, 0.30, 0x9474FF, 0x3633C2)
    card(619, -0.30, 0x39E9D1, 0x0282CA)
    card(512, 0, 0x44CFFF, 0x005CF6)
    let arrow = NSBezierPath()
    arrow.move(to: .init(x: 512, y: 679))
    arrow.line(to: .init(x: 512, y: 489))
    arrow.move(to: .init(x: 425, y: 566))
    arrow.line(to: .init(x: 512, y: 477))
    arrow.line(to: .init(x: 599, y: 566))
    NSColor.white.setStroke()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 52
    arrow.stroke()
    let tray = NSBezierPath()
    tray.move(to: .init(x: 214, y: 399))
    tray.line(to: .init(x: 399, y: 399))
    tray.curve(to: .init(x: 625, y: 399), controlPoint1: .init(x: 423, y: 301), controlPoint2: .init(x: 601, y: 301))
    tray.line(to: .init(x: 810, y: 399))
    tray.line(to: .init(x: 810, y: 309))
    tray.curve(to: .init(x: 732, y: 231), controlPoint1: .init(x: 810, y: 263), controlPoint2: .init(x: 778, y: 231))
    tray.line(to: .init(x: 292, y: 231))
    tray.curve(to: .init(x: 214, y: 309), controlPoint1: .init(x: 246, y: 231), controlPoint2: .init(x: 214, y: 263))
    tray.close()
    fill(tray, 0x3198FF, 0x343DD1)
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 1 ? "" : "@2x"
    try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(n)x\(n)\(suffix).png"))
}
for n in [16, 32, 128, 256, 512] { for scale in [1, 2] { try draw(n, scale) } }
