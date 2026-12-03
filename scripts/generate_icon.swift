import AppKit
import CoreGraphics
import Foundation

let outputIconsetPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: outputIconsetPath)
try fm.createDirectory(atPath: outputIconsetPath, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    guard let bitmap = NSBitmapImageRep(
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
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // macOS squircle padding (~10% inset)
    let inset = size * 0.095
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Subtle drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.02),
        blur: size * 0.045,
        color: NSColor(calibratedWhite: 0, alpha: 0.35).cgColor
    )
    NSColor.black.setFill()
    squircle.fill()
    cg.restoreGState()

    // Gradient background
    squircle.addClip()
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(calibratedRed: 0.12, green: 0.36, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.68, blue: 0.88, alpha: 1.0).cgColor
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Inner glass border
    NSColor(calibratedWhite: 1.0, alpha: 0.24).setStroke()
    squircle.lineWidth = max(1.0, size * 0.012)
    squircle.stroke()

    // Draw SF Symbol ("sparkles") centered in crisp white
    let config = NSImage.SymbolConfiguration(pointSize: size * 0.44, weight: .semibold)
    if let baseSym = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil),
       let sym = baseSym.withSymbolConfiguration(config) {
        let tinted = NSImage(size: sym.size, flipped: false) { drawRect in
            sym.draw(in: drawRect)
            NSColor.white.set()
            drawRect.fill(using: .sourceAtop)
            return true
        }
        let symW = tinted.size.width
        let symH = tinted.size.height
        let targetRect = CGRect(
            x: (size - symW) / 2.0,
            y: (size - symH) / 2.0,
            width: symW,
            height: symH
        )
        tinted.draw(in: targetRect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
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
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    if let png = renderIcon(pixelSize: px) {
        let path = (outputIconsetPath as NSString).appendingPathComponent(filename)
        try png.write(to: URL(fileURLWithPath: path))
    }
}
