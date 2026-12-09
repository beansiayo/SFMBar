import Cocoa
import CoreGraphics
import Foundation

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()

    guard let ctx = NSGraphicsContext.current?.cgContext else {
        img.unlockFocus()
        return img
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let margin = s * 0.098
    let bodyRect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let radius = bodyRect.width * 0.225
    let squircle = CGPath(roundedRect: bodyRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.016),
        blur: s * 0.032,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.36).cgColor
    )
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.14, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip inside squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.20, green: 0.22, blue: 0.27, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.16, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: s / 2, y: bodyRect.maxY),
            end: CGPoint(x: s / 2, y: bodyRect.minY),
            options: []
        )
    }

    let glowColors = [
        NSColor(calibratedRed: 0.48, green: 0.68, blue: 1.0, alpha: 0.16).cgColor,
        NSColor(calibratedRed: 0.48, green: 0.68, blue: 1.0, alpha: 0.0).cgColor
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.54),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.54),
            endRadius: bodyRect.width * 0.52,
            options: []
        )
    }

    let symbolPointSize = bodyRect.width * 0.50
    let symConfig = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .light)
        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white]))
    if let sym = NSImage(systemSymbolName: "network", accessibilityDescription: nil)?
        .withSymbolConfiguration(symConfig) {
        let symSize = sym.size
        let drawRect = CGRect(
            x: (s - symSize.width) / 2.0,
            y: (s - symSize.height) / 2.0,
            width: symSize.width,
            height: symSize.height
        )
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.008),
            blur: s * 0.025,
            color: NSColor(calibratedRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.45).cgColor
        )
        sym.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 0.96)
        ctx.restoreGState()
    }

    let rimInset = max(0.75, s * 0.002)
    let rimRect = bodyRect.insetBy(dx: rimInset, dy: rimInset)
    let rimPath = CGPath(roundedRect: rimRect, cornerWidth: radius - rimInset, cornerHeight: radius - rimInset, transform: nil)
    ctx.addPath(rimPath)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.003))
    ctx.strokePath()

    ctx.restoreGState()
    img.unlockFocus()
    return img
}

func savePNG(_ image: NSImage, to path: String, pixelSize: Int) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    try png.write(to: URL(fileURLWithPath: path))
}

let scriptDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let rootDir = scriptDir.deletingLastPathComponent()
let resourcesDir = rootDir.appendingPathComponent("Resources")
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset").path

try? FileManager.default.removeItem(atPath: iconsetDir)
try FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    let img = renderIcon(size: px)
    try savePNG(img, to: "\(iconsetDir)/\(name)", pixelSize: px)
}
print("Generated iconset at \(iconsetDir)")
