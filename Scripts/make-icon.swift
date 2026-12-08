// Draws the app icon and writes Resources/AppIcon.icns, and AppIcon.png for the README.
// Run from the repository root: swift Scripts/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Two speakers that overlap, sharing one bright center. Drawn on a 1024-point canvas.
func draw(in context: CGContext, scale: CGFloat) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    context.saveGState()
    // Shadows ignore the context's scale.
    context.setShadow(
        offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale, color: color(0x000000, 0.3))
    context.addPath(tilePath)
    context.setFillColor(color(0x2A2F8F))
    context.fillPath()
    context.restoreGState()

    context.addPath(tilePath)
    context.clip()
    let background = CGGradient(
        colorsSpace: space, colors: [color(0x4C7DFF), color(0x3A2A9E)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        background, start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])

    let radius: CGFloat = 212
    let left = CGRect(x: 392 - radius, y: 512 - radius, width: radius * 2, height: radius * 2)
    let right = left.offsetBy(dx: 240, dy: 0)
    for circle in [left, right] {
        context.setFillColor(color(0xFFFFFF, 0.16))
        context.fillEllipse(in: circle)
    }

    // The shared center.
    context.saveGState()
    context.addEllipse(in: left)
    context.clip()
    context.addEllipse(in: right)
    context.clip()
    context.setFillColor(color(0xFFFFFF))
    context.fill(tile)
    context.restoreGState()

    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(34)
    for circle in [left, right] { context.strokeEllipse(in: circle.insetBy(dx: 17, dy: 17)) }

    // Sound bars in the shared center.
    context.setFillColor(color(0x4450D6))
    for (x, height) in [(-46, 92), (0, 188), (46, 92)] as [(CGFloat, CGFloat)] {
        let bar = CGRect(x: 512 + x - 14, y: 512 - height / 2, width: 28, height: height)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: 14, cornerHeight: 14, transform: nil))
        context.fillPath()
    }
}

func png(size: Int) -> Data {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    draw(in: context, scale: scale)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("UnifyAudio-\(getpid()).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }
for points in [16, 32, 128, 256, 512] {
    try png(size: points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(size: points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
try png(size: 256).write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))
let iconutil = try Process.run(
    URL(fileURLWithPath: "/usr/bin/iconutil"),
    arguments: ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"])
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
