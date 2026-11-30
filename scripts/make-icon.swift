// Draws Island's app icon and writes Resources/AppIcon.icns.
// Run from the project root: swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    // macOS icon grid: 824/1024 body, soft drop shadow.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.2237
    let squircle = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.025, color: NSColor.black.withAlphaComponent(0.4).cgColor)
    NSColor.black.setFill(); squircle.fill()
    ctx.restoreGState()

    // Graphite body: near-black, a breath lighter at the top.
    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()
    NSGradient(colors: [rgb(38, 38, 42), rgb(14, 14, 16), rgb(4, 4, 5)],
               atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: body, angle: -90)

    // The island.
    let iw = body.width * 0.62, ih = body.width * 0.19
    let island = CGRect(x: body.midX - iw / 2, y: body.midY - ih / 2 + body.height * 0.06, width: iw, height: ih)
    let pill = NSBezierPath(roundedRect: island, xRadius: ih / 2, yRadius: ih / 2)

    // Aurora under the island: three colored glows, drawn as shadows of the pill.
    for (dx, color) in [(-0.22, rgb(255, 64, 129, 0.85)), (0.0, rgb(136, 84, 255, 0.85)), (0.22, rgb(56, 189, 248, 0.85))] {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: iw * dx, height: -ih * 0.55), blur: s * 0.11, color: color.cgColor)
        NSColor.black.setFill()
        NSBezierPath(roundedRect: island.insetBy(dx: iw * 0.18, dy: ih * 0.1), xRadius: ih / 2, yRadius: ih / 2).fill()
        ctx.restoreGState()
    }

    // Glass pill: pure black with a rim of light that fades down its sides.
    NSColor.black.setFill(); pill.fill()
    NSGraphicsContext.saveGraphicsState()
    pill.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), .clear])!
        .draw(in: CGRect(x: island.minX, y: island.midY, width: iw, height: ih / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    let rim = NSBezierPath(roundedRect: island.insetBy(dx: s * 0.002, dy: s * 0.002), xRadius: ih / 2, yRadius: ih / 2)
    rim.lineWidth = s * 0.004
    NSGraphicsContext.saveGraphicsState()
    let strokeArea = CGRect(x: island.minX - s * 0.01, y: island.minY - s * 0.01, width: iw + s * 0.02, height: ih + s * 0.02)
    let rimMask = rim.copy() as! NSBezierPath
    _ = rimMask
    ctx.saveGState()
    ctx.addPath(rim.cgPath)
    ctx.setLineWidth(s * 0.004)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.38), NSColor.white.withAlphaComponent(0.04)])!
        .draw(in: strokeArea, angle: -90)
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    // Equalizer: five slim white bars, left of center.
    let heights: [CGFloat] = [0.42, 0.86, 0.6, 1.0, 0.5]
    let bw = ih * 0.075, gap = ih * 0.075, maxH = ih * 0.48
    var x = island.minX + ih * 0.42
    for h in heights {
        let bh = max(bw, maxH * h)
        let bar = NSBezierPath(roundedRect: CGRect(x: x, y: island.midY - bh / 2, width: bw, height: bh), xRadius: bw / 2, yRadius: bw / 2)
        NSGraphicsContext.saveGraphicsState()
        bar.addClip()
        NSGradient(colors: [NSColor.white, NSColor.white.withAlphaComponent(0.7)])!
            .draw(in: CGRect(x: x, y: island.midY - maxH / 2, width: bw, height: maxH), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        x += bw + gap
    }

    // Camera lens on the right, like the real island.
    let lens = ih * 0.34
    let lensRect = CGRect(x: island.maxX - ih * 0.5 - lens / 2, y: island.midY - lens / 2, width: lens, height: lens)
    NSGradient(colors: [rgb(28, 30, 48), rgb(6, 6, 10)])!.draw(in: NSBezierPath(ovalIn: lensRect), angle: -60)
    let glint = lens * 0.26
    rgb(120, 140, 255, 0.55).setFill()
    NSBezierPath(ovalIn: CGRect(x: lensRect.midX - glint * 0.2, y: lensRect.midY + glint * 0.1, width: glint, height: glint)).fill()

    // Hairline highlight around the top edge of the body.
    NSGraphicsContext.restoreGraphicsState()
    ctx.saveGState()
    ctx.addPath(NSBezierPath(roundedRect: body.insetBy(dx: s * 0.0015, dy: s * 0.0015), xRadius: radius, yRadius: radius).cgPath)
    ctx.setLineWidth(s * 0.003)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), .clear])!
        .draw(in: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try! fm.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try! render(512).write(to: URL(fileURLWithPath: "Resources/icon-preview.png"))
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
