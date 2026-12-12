// Draws the app icon and writes Resources/Ramal.icns and Resources/Ramal.png.
// Usage: swift scripts/make-icon.swift   (from the repository root)
//
// A railway turnout: the branch line (orange) leaves the main line (blue).
import AppKit

let main = NSColor(red: 0.45, green: 0.66, blue: 1.0, alpha: 1).cgColor
let branch = NSColor(red: 1.0, green: 0.66, blue: 0.26, alpha: 1).cgColor
let sleeper = NSColor(red: 0.36, green: 0.40, blue: 0.56, alpha: 1).cgColor
let (left, right): (CGFloat, CGFloat) = (392, 672)
let gauge: CGFloat = 96

let mainLine: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: left, y: 80))
    p.addLine(to: CGPoint(x: left, y: 944))
    return p
}()

// Shares the main line at the bottom, then curves onto its own track.
let branchLine: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: left, y: 80))
    p.addLine(to: CGPoint(x: left, y: 300))
    p.addCurve(to: CGPoint(x: right, y: 640), control1: CGPoint(x: left, y: 480), control2: CGPoint(x: right, y: 470))
    p.addLine(to: CGPoint(x: right, y: 944))
    return p
}()

func sleepers(_ context: CGContext, _ path: CGPath) {
    context.saveGState()
    context.addPath(path)
    context.setLineWidth(gauge * 1.75)
    context.setLineDash(phase: 0, lengths: [16, 30])
    context.setStrokeColor(sleeper)
    context.strokePath()
    context.restoreGState()
}

// Two rails: a wide stroke with its middle cleared, in a layer of its own so
// clearing does not erase what is underneath.
func rails(_ context: CGContext, _ path: CGPath, _ color: CGColor, width: CGFloat) {
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.addPath(path)
    context.setLineWidth(gauge + width)
    context.setStrokeColor(color)
    context.strokePath()
    context.setBlendMode(.clear)
    context.addPath(path)
    context.setLineWidth(gauge - width)
    context.strokePath()
    context.endTransparencyLayer()
}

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

    // Below 64 px sleepers turn to noise and thin rails vanish: drop the
    // sleepers and thicken the rails so each stays at least ~1.5 px wide.
    let small = size < 64
    let width = max(26, 1.5 / unit)
    if !small {
        sleepers(context, branchLine)
        sleepers(context, mainLine)
    }
    // The main line goes on top, so the shared stretch reads as the main line.
    rails(context, branchLine, branch, width: min(width, gauge - 20))
    rails(context, mainLine, main, width: min(width, gauge - 20))
    context.restoreGState()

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
// For the README.
try draw(256).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Resources/Ramal.png"))
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", "Resources/Ramal.icns"]
try tool.run()
tool.waitUntilExit()
print(tool.terminationStatus == 0 ? "Resources/Ramal.icns" : "iconutil failed")
