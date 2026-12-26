import AppKit
import CoreGraphics
import Foundation

// Renders a crisp 1024x1024 macOS app icon for Optimus Autobots (Pfizer Blue + Cyan Visor)
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

let rect = CGRect(x: 0, y: 0, width: size, height: size)

// Flip to top-down coordinates
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

// Background rounded squircle with deep Pfizer blue gradient
let insetRect = rect.insetBy(dx: 72, dy: 72)
let bgPath = CGPath(roundedRect: insetRect, cornerWidth: 210, cornerHeight: 210, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.04, green: 0.07, blue: 0.85, alpha: 1.0),
    CGColor(red: 0.01, green: 0.01, blue: 0.42, alpha: 1.0),
] as CFArray
if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(grad, start: CGPoint(x: 100, y: 80), end: CGPoint(x: 920, y: 940), options: [])
}
ctx.restoreGState()

// Soft cyan aura behind robot head
let auraColors = [
    CGColor(red: 0.37, green: 0.83, blue: 0.97, alpha: 0.35),
    CGColor(red: 0.37, green: 0.83, blue: 0.97, alpha: 0.0),
] as CFArray
if let aura = CGGradient(colorsSpace: colorSpace, colors: auraColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(aura, startCenter: CGPoint(x: 512, y: 512), startRadius: 40, endCenter: CGPoint(x: 512, y: 512), endRadius: 380, options: [])
}

// Antenna stem + glowing tip
ctx.setStrokeColor(CGColor(red: 0.82, green: 0.86, blue: 0.99, alpha: 1.0))
ctx.setLineWidth(24)
ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: 512, y: 295))
ctx.addLine(to: CGPoint(x: 512, y: 225))
ctx.strokePath()

ctx.setFillColor(CGColor(red: 0.62, green: 0.91, blue: 1.0, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: 478, y: 175, width: 68, height: 68))

// Side ear pods
ctx.setFillColor(CGColor(red: 0.56, green: 0.64, blue: 1.0, alpha: 1.0))
ctx.addPath(CGPath(roundedRect: CGRect(x: 196, y: 455, width: 68, height: 158), cornerWidth: 34, cornerHeight: 34, transform: nil))
ctx.addPath(CGPath(roundedRect: CGRect(x: 760, y: 455, width: 68, height: 158), cornerWidth: 34, cornerHeight: 34, transform: nil))
ctx.fillPath()

// Robot head white shell
let shellPath = CGPath(roundedRect: CGRect(x: 244, y: 295, width: 536, height: 446), cornerWidth: 180, cornerHeight: 180, transform: nil)
ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1.0))
ctx.addPath(shellPath)
ctx.fillPath()

// Deep indigo glass visor
let visorPath = CGPath(roundedRect: CGRect(x: 298, y: 382, width: 428, height: 274), cornerWidth: 132, cornerHeight: 132, transform: nil)
ctx.setFillColor(CGColor(red: 0.11, green: 0.13, blue: 0.34, alpha: 1.0))
ctx.addPath(visorPath)
ctx.fillPath()

// Glowing cyan eyes
ctx.setFillColor(CGColor(red: 0.62, green: 0.91, blue: 1.0, alpha: 1.0))
ctx.addPath(CGPath(roundedRect: CGRect(x: 398, y: 468, width: 56, height: 92), cornerWidth: 28, cornerHeight: 28, transform: nil))
ctx.addPath(CGPath(roundedRect: CGRect(x: 570, y: 468, width: 56, height: 92), cornerWidth: 28, cornerHeight: 28, transform: nil))
ctx.fillPath()

// Smile arc
ctx.setStrokeColor(CGColor(red: 0.62, green: 0.91, blue: 1.0, alpha: 0.9))
ctx.setLineWidth(18)
ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: 472, y: 594))
ctx.addQuadCurve(to: CGPoint(x: 552, y: 594), control: CGPoint(x: 512, y: 626))
ctx.strokePath()

// Save PNG
guard let cgImage = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
try pngData.write(to: URL(fileURLWithPath: outPath))
print("Rendered icon to \(outPath)")
