import AppKit
import Foundation

// Generates a crisp macOS rounded-square squircle AppIcon.icns for LegionToolkit
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Resources/AppIcon.icns").path

let iconsetURL = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("LegionToolkit_\(UUID().uuidString).iconset")

try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    guard let ctx = NSGraphicsContext.current?.cgContext else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }

    // macOS icon padding & squircle
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Subtle outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.05, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    NSColor(calibratedWhite: 0.1, alpha: 1.0).setFill()
    path.fill()
    ctx.restoreGState()

    // Background gradient (deep charcoal -> Legion slate blue)
    ctx.saveGState()
    path.addClip()
    let bgColors = [
        NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.14, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.27, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.18, alpha: 1.0).cgColor
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: locations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle Legion blue/red radial glow
    let glowColors = [
        NSColor(calibratedRed: 0.18, green: 0.52, blue: 0.98, alpha: 0.38).cgColor,
        NSColor(calibratedRed: 0.18, green: 0.52, blue: 0.98, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: rect.midX - rect.width * 0.18, y: rect.midY + rect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX - rect.width * 0.18, y: rect.midY + rect.height * 0.22),
            endRadius: rect.width * 0.65,
            options: []
        )
    }

    let redGlow = [
        NSColor(calibratedRed: 0.94, green: 0.24, blue: 0.28, alpha: 0.26).cgColor,
        NSColor(calibratedRed: 0.94, green: 0.24, blue: 0.28, alpha: 0.0).cgColor
    ] as CFArray
    if let rg = CGGradient(colorsSpace: colorSpace, colors: redGlow, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            rg,
            startCenter: CGPoint(x: rect.midX + rect.width * 0.25, y: rect.midY - rect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX + rect.width * 0.25, y: rect.midY - rect.height * 0.22),
            endRadius: rect.width * 0.55,
            options: []
        )
    }

    // Glossy inner border ring
    let strokeRect = rect.insetBy(dx: s * 0.008, dy: s * 0.008)
    let strokePath = NSBezierPath(roundedRect: strokeRect, xRadius: cornerRadius - s * 0.006, yRadius: cornerRadius - s * 0.006)
    NSColor.white.withAlphaComponent(0.18).setStroke()
    strokePath.lineWidth = max(1.0, s * 0.012)
    strokePath.stroke()

    ctx.restoreGState()

    // Draw Legion-style stylized "Y" emblem inside a subtle hexagon/shield accent
    let cx = rect.midX
    let cy = rect.midY
    let r = rect.width * 0.31

    // Outer subtle ring
    let ring = NSBezierPath(ovalIn: CGRect(x: cx - r * 1.15, y: cy - r * 1.15, width: r * 2.3, height: r * 2.3))
    NSColor.white.withAlphaComponent(0.12).setStroke()
    ring.lineWidth = max(1.0, s * 0.022)
    ring.stroke()

    // Three-blade Legion-inspired tri-star / Y symbol
    let bladePath = NSBezierPath()
    let outerLen = r * 1.02
    let innerGap = r * 0.14
    let tipWidth = r * 0.17

    // Use SF Symbol "bolt.shield.fill" layered cleanly for crisp small-size legibility
    let symbolConfig = NSImage.SymbolConfiguration(pointSize: rect.width * 0.48, weight: .semibold)
        .applying(.init(paletteColors: [
            NSColor.white,
            NSColor(calibratedRed: 0.32, green: 0.68, blue: 1.0, alpha: 1.0)
        ]))
    if let sym = NSImage(systemSymbolName: "bolt.shield.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig) {
        let symSize = sym.size
        let aspect = symSize.width / max(symSize.height, 1)
        let targetH = rect.height * 0.56
        let targetW = targetH * aspect
        let symRect = CGRect(x: cx - targetW / 2, y: cy - targetH / 2, width: targetW, height: targetH)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.035, color: NSColor(calibratedRed: 0.2, green: 0.6, blue: 1.0, alpha: 0.55).cgColor)
        sym.draw(in: symRect)
        ctx.restoreGState()
    } else {
        _ = bladePath
        _ = outerLen
        _ = innerGap
        _ = tipWidth
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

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
    if let data = renderIcon(size: px) {
        try data.write(to: iconsetURL.appendingPathComponent(name))
    }
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetURL.path, "-o", outputPath]
try proc.run()
proc.waitUntilExit()

try? FileManager.default.removeItem(at: iconsetURL)

if proc.terminationStatus == 0 {
    print("Generated \(outputPath)")
} else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
