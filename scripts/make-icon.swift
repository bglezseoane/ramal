// Draws the app icon and writes Resources/Ramal.icns.
// Usage: swift scripts/make-icon.swift   (from the repository root)
import AppKit

func draw(_ size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    let unit = size / 1024
    context.scaleBy(x: unit, y: unit)

    // The rounded square every macOS icon sits in.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    context.addPath(shape)
    context.setFillColor(NSColor.black.cgColor)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    let colors = [NSColor(red: 0.16, green: 0.20, blue: 0.36, alpha: 1).cgColor, NSColor(red: 0.07, green: 0.08, blue: 0.16, alpha: 1).cgColor]
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    let trunk = NSColor(red: 0.45, green: 0.66, blue: 1.0, alpha: 1).cgColor
    let branch = NSColor(red: 1.0, green: 0.66, blue: 0.26, alpha: 1).cgColor
    let (left, right): (CGFloat, CGFloat) = (392, 632)
    context.setLineWidth(46)
    context.setLineCap(.round)

    // The branch leaves the trunk low and rises on its own lane.
    context.setStrokeColor(branch)
    context.move(to: CGPoint(x: left, y: 372))
    context.addCurve(to: CGPoint(x: right, y: 560), control1: CGPoint(x: left, y: 470), control2: CGPoint(x: right, y: 450))
    context.addLine(to: CGPoint(x: right, y: 672))
    context.strokePath()

    context.setStrokeColor(trunk)
    context.move(to: CGPoint(x: left, y: 286))
    context.addLine(to: CGPoint(x: left, y: 738))
    context.strokePath()

    for (point, color) in [(CGPoint(x: left, y: 286), trunk), (CGPoint(x: left, y: 738), trunk), (CGPoint(x: right, y: 672), branch)] {
        context.setFillColor(color)
        context.fillEllipse(in: CGRect(x: point.x - 58, y: point.y - 58, width: 116, height: 116))
        context.setFillColor(colors[1])
        context.fillEllipse(in: CGRect(x: point.x - 26, y: point.y - 26, width: 52, height: 52))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Ramal.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let png = draw(CGFloat(points * scale)).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent(name))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", "Resources/Ramal.icns"]
try tool.run()
tool.waitUntilExit()
print(tool.terminationStatus == 0 ? "Resources/Ramal.icns" : "iconutil failed")
