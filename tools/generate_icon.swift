import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output-png-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

func rgba(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: colorSpace, components: [r, g, b, alpha])!
}

let iconRect = CGRect(x: 24, y: 24, width: 976, height: 976)
let clipPath = CGPath(roundedRect: iconRect, cornerWidth: 220, cornerHeight: 220, transform: nil)
ctx.addPath(clipPath)
ctx.clip()

// Deep dark arcade steel backdrop
let bgColors = [rgba(0x020410), rgba(0x071324)] as CFArray
if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
}

// Golden BBC ladder on left side
let ladderX: CGFloat = 210
ctx.setStrokeColor(rgba(0xFFE033))
ctx.setLineWidth(18)
ctx.move(to: CGPoint(x: ladderX - 48, y: 120))
ctx.addLine(to: CGPoint(x: ladderX - 48, y: 920))
ctx.move(to: CGPoint(x: ladderX + 48, y: 120))
ctx.addLine(to: CGPoint(x: ladderX + 48, y: 920))
ctx.strokePath()

ctx.setStrokeColor(rgba(0xFF9624))
ctx.setLineWidth(14)
for ry in stride(from: CGFloat(190), through: CGFloat(860), by: 95) {
    ctx.move(to: CGPoint(x: ladderX - 48, y: ry))
    ctx.addLine(to: CGPoint(x: ladderX + 48, y: ry))
}
ctx.strokePath()

// Cyan steel girder across middle with open trap hole at x = 440...610
func drawGirderSegment(x0: CGFloat, x1: CGFloat, y: CGFloat) {
    ctx.setFillColor(rgba(0x4CE8FF))
    ctx.fill(CGRect(x: x0, y: y + 42, width: x1 - x0, height: 14))
    ctx.setFillColor(rgba(0x1680FF))
    ctx.fill(CGRect(x: x0, y: y, width: x1 - x0, height: 14))
    ctx.setStrokeColor(rgba(0x1680FF))
    ctx.setLineWidth(10)
    var x = x0
    while x + 60 <= x1 {
        ctx.move(to: CGPoint(x: x, y: y + 7))
        ctx.addLine(to: CGPoint(x: x + 60, y: y + 49))
        ctx.move(to: CGPoint(x: x + 60, y: y + 7))
        ctx.addLine(to: CGPoint(x: x, y: y + 49))
        x += 60
    }
    ctx.strokePath()
}

let girderY: CGFloat = 430
drawGirderSegment(x0: 40, x1: 430, y: girderY)
drawGirderSegment(x0: 620, x1: 984, y: girderY)

// Lower solid girder
drawGirderSegment(x0: 40, x1: 984, y: 165)

// Trapped Red Monster peeking from the hole at x=525, y=420
let mx: CGFloat = 525
let my: CGFloat = 415
ctx.setFillColor(rgba(0xFF2840))
ctx.fillEllipse(in: CGRect(x: mx - 82, y: my - 70, width: 164, height: 155))
ctx.setStrokeColor(rgba(0xFFE63B))
ctx.setLineWidth(16)
ctx.move(to: CGPoint(x: mx - 35, y: my + 75))
ctx.addLine(to: CGPoint(x: mx - 60, y: my + 125))
ctx.move(to: CGPoint(x: mx + 35, y: my + 75))
ctx.addLine(to: CGPoint(x: mx + 60, y: my + 125))
ctx.strokePath()
ctx.setFillColor(rgba(0xFFFFFF))
ctx.fill(CGRect(x: mx - 46, y: my + 12, width: 32, height: 36))
ctx.fill(CGRect(x: mx + 14, y: my + 12, width: 32, height: 36))
ctx.setFillColor(rgba(0x101020))
ctx.fill(CGRect(x: mx - 36, y: my + 20, width: 14, height: 18))
ctx.fill(CGRect(x: mx + 24, y: my + 20, width: 14, height: 18))
ctx.setFillColor(rgba(0xFFE63B))
ctx.fill(CGRect(x: mx - 42, y: my - 26, width: 84, height: 16))

// Green Boss Monster patrolling top girder
let gx: CGFloat = 760
let gy: CGFloat = 650
drawGirderSegment(x0: 40, x1: 984, y: 580)
ctx.setFillColor(rgba(0x22FF62))
ctx.fillEllipse(in: CGRect(x: gx - 64, y: gy, width: 128, height: 124))
ctx.setFillColor(rgba(0xFF3BF0))
ctx.beginPath()
ctx.move(to: CGPoint(x: gx - 50, y: gy + 95))
ctx.addLine(to: CGPoint(x: gx - 78, y: gy + 155))
ctx.addLine(to: CGPoint(x: gx - 20, y: gy + 110))
ctx.closePath()
ctx.fillPath()
ctx.beginPath()
ctx.move(to: CGPoint(x: gx + 50, y: gy + 95))
ctx.addLine(to: CGPoint(x: gx + 78, y: gy + 155))
ctx.addLine(to: CGPoint(x: gx + 20, y: gy + 110))
ctx.closePath()
ctx.fillPath()
ctx.setFillColor(rgba(0xFFFFFF))
ctx.fill(CGRect(x: gx - 36, y: gy + 58, width: 24, height: 28))
ctx.fill(CGRect(x: gx + 12, y: gy + 58, width: 24, height: 28))

// Space Explorer beside the hole swinging a glowing spade
let px: CGFloat = 740
let py: CGFloat = 492
ctx.setFillColor(rgba(0xFFFFFF))
ctx.fillEllipse(in: CGRect(x: px - 42, y: py + 62, width: 84, height: 84))
ctx.fill(CGRect(x: px - 32, y: py - 10, width: 64, height: 76))
ctx.setFillColor(rgba(0x38F6FF))
ctx.fill(CGRect(x: px - 36, y: py + 88, width: 46, height: 28))
ctx.setFillColor(rgba(0xFF384D))
ctx.fill(CGRect(x: px + 30, y: py + 8, width: 24, height: 50))
// Glowing Spade
ctx.setStrokeColor(rgba(0xFFE63B))
ctx.setLineWidth(14)
ctx.move(to: CGPoint(x: px - 22, y: py + 30))
ctx.addLine(to: CGPoint(x: px - 108, y: py - 24))
ctx.strokePath()
ctx.setFillColor(rgba(0x38F6FF))
ctx.fill(CGRect(x: px - 134, y: py - 42, width: 42, height: 30))

// Outer rim accent
ctx.resetClip()
ctx.addPath(clipPath)
ctx.setStrokeColor(rgba(0x4CE8FF, 0.52))
ctx.setLineWidth(8)
ctx.strokePath()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outURL)
print("Generated icon at \(outputPath)")
