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

    // macOS icon grid: 824/1024 body with a soft drop shadow.
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let squircle = NSBezierPath(roundedRect: body, xRadius: body.width * 0.2237, yRadius: body.width * 0.2237)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill(); squircle.fill()
    ctx.restoreGState()

    // Deep night gradient with a faint warm glow under the island.
    squircle.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.15, blue: 0.22, alpha: 1),
                        NSColor(srgbRed: 0.03, green: 0.03, blue: 0.05, alpha: 1)])!
        .draw(in: body, angle: -90)
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.27, blue: 0.45, alpha: 0.38), .clear])!
        .draw(fromCenter: CGPoint(x: body.midX, y: body.midY + s * 0.02), radius: 0,
              toCenter: CGPoint(x: body.midX, y: body.midY + s * 0.02), radius: s * 0.42, options: [])

    // The island.
    let iw = body.width * 0.74, ih = body.width * 0.22
    let island = CGRect(x: body.midX - iw / 2, y: body.midY - ih / 2 + s * 0.03, width: iw, height: ih)
    let pill = NSBezierPath(roundedRect: island, xRadius: ih / 2, yRadius: ih / 2)
    NSColor.black.setFill(); pill.fill()
    NSColor.white.withAlphaComponent(0.10).setStroke(); pill.lineWidth = s * 0.004; pill.stroke()

    // Album art tile.
    let a = ih * 0.62
    let art = CGRect(x: island.minX + ih * 0.22, y: island.midY - a / 2, width: a, height: a)
    let artPath = NSBezierPath(roundedRect: art, xRadius: a * 0.24, yRadius: a * 0.24)
    NSGraphicsContext.saveGraphicsState(); artPath.addClip()
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.55, blue: 0.2, alpha: 1),
                        NSColor(srgbRed: 1, green: 0.2, blue: 0.47, alpha: 1),
                        NSColor(srgbRed: 0.55, green: 0.25, blue: 1, alpha: 1)])!.draw(in: art, angle: -45)
    NSGraphicsContext.restoreGraphicsState()

    // Equalizer bars.
    let heights: [CGFloat] = [0.38, 0.78, 0.55, 1.0, 0.46, 0.7]
    let bw = ih * 0.085, gap = ih * 0.07, maxH = ih * 0.52
    var x = island.maxX - ih * 0.28 - CGFloat(heights.count) * bw - CGFloat(heights.count - 1) * gap
    NSColor(srgbRed: 1, green: 0.32, blue: 0.5, alpha: 1).setFill()
    for h in heights {
        let bh = max(bw, maxH * h)
        NSBezierPath(roundedRect: CGRect(x: x, y: island.midY - bh / 2, width: bw, height: bh),
                     xRadius: bw / 2, yRadius: bw / 2).fill()
        x += bw + gap
    }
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
