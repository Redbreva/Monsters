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

func radialGlow(center: CGPoint, radius: CGFloat, hex: UInt32, peakAlpha: CGFloat) {
    let cols = [rgba(hex, peakAlpha), rgba(hex, peakAlpha * 0.35), rgba(hex, 0)] as CFArray
    if let g = CGGradient(colorsSpace: colorSpace, colors: cols, locations: [0, 0.42, 1]) {
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 1, endCenter: center, endRadius: radius, options: [])
    }
}

func radialSphere(rect: CGRect, hi: UInt32, mid: UInt32, dark: UInt32) {
    ctx.saveGState()
    ctx.addEllipse(in: rect)
    ctx.clip()
    let cols = [rgba(hi), rgba(mid), rgba(dark)] as CFArray
    let center = CGPoint(x: rect.minX + rect.width * 0.35, y: rect.maxY - rect.height * 0.30)
    if let g = CGGradient(colorsSpace: colorSpace, colors: cols, locations: [0, 0.55, 1]) {
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 2, endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: max(rect.width, rect.height) * 0.72, options: [.drawsAfterEndLocation])
    }
    ctx.restoreGState()
}

func vGrad(rect: CGRect, topHex: UInt32, botHex: UInt32) {
    ctx.saveGState()
    ctx.clip(to: rect)
    let cols = [rgba(topHex), rgba(botHex)] as CFArray
    if let g = CGGradient(colorsSpace: colorSpace, colors: cols, locations: [0, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
    }
    ctx.restoreGState()
}

let iconRect = CGRect(x: 24, y: 24, width: 976, height: 976)
let clipPath = CGPath(roundedRect: iconRect, cornerWidth: 224, cornerHeight: 224, transform: nil)
ctx.addPath(clipPath)
ctx.clip()

// Deep orbital station backdrop + glowing planet silhouette
vGrad(rect: iconRect, topHex: 0x040A1A, botHex: 0x0A1A36)
radialGlow(center: CGPoint(x: 310, y: 760), radius: 560, hex: 0x1680FF, peakAlpha: 0.30)
radialSphere(rect: CGRect(x: 520, y: 500, width: 420, height: 420), hi: 0x1D5C8A, mid: 0x0B2748, dark: 0x030B1A)
radialGlow(center: CGPoint(x: 780, y: 310), radius: 460, hex: 0x38F6FF, peakAlpha: 0.22)
radialGlow(center: CGPoint(x: 520, y: 420), radius: 360, hex: 0xFF5418, peakAlpha: 0.32)

// Volumetric skylight beam
ctx.saveGState()
ctx.beginPath()
ctx.move(to: CGPoint(x: 340, y: 1024))
ctx.addLine(to: CGPoint(x: 580, y: 1024))
ctx.addLine(to: CGPoint(x: 820, y: 24))
ctx.addLine(to: CGPoint(x: 490, y: 24))
ctx.closePath()
ctx.clip()
let shaftCols = [rgba(0x4CE8FF, 0.16), rgba(0x4CE8FF, 0.02)] as CFArray
if let g = CGGradient(colorsSpace: colorSpace, colors: shaftCols, locations: [0, 1]) {
    ctx.drawLinearGradient(g, start: CGPoint(x: 460, y: 1024), end: CGPoint(x: 650, y: 24), options: [])
}
ctx.restoreGState()

// Metallic Golden Ladder on left
let ladderX: CGFloat = 198
let rYs = stride(from: CGFloat(150), through: CGFloat(890), by: 92)
for ry in rYs {
    let rung = CGRect(x: ladderX - 54, y: ry - 8, width: 108, height: 16)
    vGrad(rect: rung, topHex: 0xFFF3B0, botHex: 0x8F5412)
}
for railX in [ladderX - 54, ladderX + 34] {
    let rail = CGRect(x: railX, y: 80, width: 20, height: 870)
    ctx.saveGState()
    ctx.clip(to: rail)
    let cols = [rgba(0x8F5A12), rgba(0xFFF6C2), rgba(0x52320A)] as CFArray
    if let g = CGGradient(colorsSpace: colorSpace, colors: cols, locations: [0, 0.45, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: rail.minX, y: 512), end: CGPoint(x: rail.maxX, y: 512), options: [])
    }
    ctx.restoreGState()
}

// 3D Shaded Steel I-Beam Girder Drawer
func drawShadedGirder(x0: CGFloat, x1: CGFloat, y: CGFloat, moltenLeft: Bool = false, moltenRight: Bool = false) {
    let h: CGFloat = 68
    let web = CGRect(x: x0, y: y + 14, width: x1 - x0, height: h - 28)
    vGrad(rect: web, topHex: 0x1D3252, botHex: 0x0F1C32)

    ctx.setLineCap(.round)
    ctx.setLineWidth(11)
    ctx.setStrokeColor(rgba(0x1E6CE0))
    var tx = x0 + 6
    while tx + 64 <= x1 {
        ctx.move(to: CGPoint(x: tx, y: y + 14))
        ctx.addLine(to: CGPoint(x: tx + 64, y: y + h - 14))
        ctx.move(to: CGPoint(x: tx + 64, y: y + 14))
        ctx.addLine(to: CGPoint(x: tx, y: y + h - 14))
        tx += 64
    }
    ctx.strokePath()

    ctx.setFillColor(rgba(0x56EFFF, 0.90))
    ctx.fill(CGRect(x: x0, y: y + h * 0.5 - 3, width: x1 - x0, height: 6))

    vGrad(rect: CGRect(x: x0, y: y + h - 16, width: x1 - x0, height: 16), topHex: 0xC6F6FF, botHex: 0x1A78E8)
    vGrad(rect: CGRect(x: x0, y: y, width: x1 - x0, height: 14), topHex: 0x3596FF, botHex: 0x103064)

    for rx in stride(from: x0 + 28, through: x1 - 24, by: 68) {
        radialSphere(rect: CGRect(x: rx - 6, y: y + h - 13, width: 12, height: 12), hi: 0xFFFFFF, mid: 0x8FC4FF, dark: 0x1B3966)
    }

    if moltenRight {
        ctx.setFillColor(rgba(0xFF7B1C))
        ctx.fill(CGRect(x: x1 - 14, y: y, width: 14, height: h))
        ctx.setFillColor(rgba(0xFFF6C2))
        ctx.fill(CGRect(x: x1 - 5, y: y + 2, width: 5, height: h - 4))
    }
    if moltenLeft {
        ctx.setFillColor(rgba(0xFF7B1C))
        ctx.fill(CGRect(x: x0, y: y, width: 14, height: h))
        ctx.setFillColor(rgba(0xFFF6C2))
        ctx.fill(CGRect(x: x0, y: y + 2, width: 5, height: h - 4))
    }
}

drawShadedGirder(x0: 36, x1: 988, y: 125)
drawShadedGirder(x0: 36, x1: 425, y: 420, moltenRight: true)
drawShadedGirder(x0: 635, x1: 988, y: 420, moltenLeft: true)
drawShadedGirder(x0: 36, x1: 988, y: 690)

// Shaded Trapped Red Monster peeking from molten hole
let mx: CGFloat = 530
let my: CGFloat = 445
ctx.setLineCap(.round)
ctx.setLineWidth(14)
ctx.setStrokeColor(rgba(0xC8102C))
ctx.move(to: CGPoint(x: mx - 42, y: my + 60))
ctx.addLine(to: CGPoint(x: mx - 68, y: my + 128))
ctx.move(to: CGPoint(x: mx + 42, y: my + 60))
ctx.addLine(to: CGPoint(x: mx + 68, y: my + 128))
ctx.strokePath()
// Panicked raised claws
ctx.setLineWidth(18)
ctx.move(to: CGPoint(x: mx - 76, y: my + 10))
ctx.addLine(to: CGPoint(x: mx - 118, y: my + 78))
ctx.move(to: CGPoint(x: mx + 76, y: my + 10))
ctx.addLine(to: CGPoint(x: mx + 118, y: my + 78))
ctx.strokePath()
radialSphere(rect: CGRect(x: mx - 82, y: my + 114, width: 28, height: 28), hi: 0xFFFFFF, mid: 0xFFE64B, dark: 0x996400)
radialSphere(rect: CGRect(x: mx + 54, y: my + 114, width: 28, height: 28), hi: 0xFFFFFF, mid: 0xFFE64B, dark: 0x996400)

let mRect = CGRect(x: mx - 88, y: my - 74, width: 176, height: 164)
radialSphere(rect: mRect, hi: 0xFF6E7A, mid: 0xD41430, dark: 0x45020E)
ctx.setStrokeColor(rgba(0x14040C, 0.9))
ctx.setLineWidth(6)
ctx.strokeEllipse(in: mRect)

// Armored belly plate & orbital sockets
radialSphere(rect: CGRect(x: mx - 48, y: my + 12, width: 34, height: 38), hi: 0xFFFFFF, mid: 0xFFF066, dark: 0xE68A00)
radialSphere(rect: CGRect(x: mx + 14, y: my + 12, width: 34, height: 38), hi: 0xFFFFFF, mid: 0xFFF066, dark: 0xE68A00)
ctx.setFillColor(rgba(0x100816))
ctx.fillEllipse(in: CGRect(x: mx - 35, y: my + 18, width: 10, height: 24))
ctx.fillEllipse(in: CGRect(x: mx + 25, y: my + 18, width: 10, height: 24))
ctx.setFillColor(rgba(0x160512))
ctx.fill(CGRect(x: mx - 44, y: my - 34, width: 88, height: 24))
ctx.setFillColor(rgba(0xFFFDF0))
for fx in stride(from: mx - 36, through: mx + 24, by: 20) {
    ctx.beginPath()
    ctx.move(to: CGPoint(x: fx, y: my - 10))
    ctx.addLine(to: CGPoint(x: fx + 7, y: my - 24))
    ctx.addLine(to: CGPoint(x: fx + 14, y: my - 10))
    ctx.closePath()
    ctx.fillPath()
}

// Green Boss patrolling top girder
let gx: CGFloat = 765
let gy: CGFloat = 755
ctx.setFillColor(rgba(0xFF3BF0))
for side in [-1.0, 1.0] {
    ctx.beginPath()
    ctx.move(to: CGPoint(x: gx + CGFloat(side) * 38, y: gy + 84))
    ctx.addLine(to: CGPoint(x: gx + CGFloat(side) * 78, y: gy + 154))
    ctx.addLine(to: CGPoint(x: gx + CGFloat(side) * 18, y: gy + 102))
    ctx.closePath()
    ctx.fillPath()
}
let gRect = CGRect(x: gx - 68, y: gy - 4, width: 136, height: 126)
radialSphere(rect: gRect, hi: 0x6BFF9E, mid: 0x16B856, dark: 0x043D1B)
ctx.setStrokeColor(rgba(0x08140E, 0.85))
ctx.setLineWidth(5)
ctx.strokeEllipse(in: gRect)
radialSphere(rect: CGRect(x: gx - 38, y: gy + 50, width: 26, height: 28), hi: 0xFFFFFF, mid: 0xEAFF4B, dark: 0x9BB800)
radialSphere(rect: CGRect(x: gx + 12, y: gy + 50, width: 26, height: 28), hi: 0xFFFFFF, mid: 0xEAFF4B, dark: 0x9BB800)
ctx.setFillColor(rgba(0x0B0814))
ctx.fillEllipse(in: CGRect(x: gx - 29, y: gy + 55, width: 8, height: 16))
ctx.fillEllipse(in: CGRect(x: gx + 21, y: gy + 55, width: 8, height: 16))

// Space Explorer on right deck swinging Plasma Cutter with Sparks
let px: CGFloat = 772
let py: CGFloat = 492
vGrad(rect: CGRect(x: px + 26, y: py + 12, width: 32, height: 68), topHex: 0xFF4C5E, botHex: 0x8F1124)
vGrad(rect: CGRect(x: px - 38, y: py - 2, width: 76, height: 92), topHex: 0xF2F7FF, botHex: 0x6E82A4)
// Shoulder pauldron + chest cyan telemetry
vGrad(rect: CGRect(x: px - 42, y: py + 62, width: 84, height: 22), topHex: 0x566887, botHex: 0x242F44)
ctx.setFillColor(rgba(0x38F6FF))
ctx.fill(CGRect(x: px - 22, y: py + 32, width: 24, height: 16))

radialSphere(rect: CGRect(x: px - 54, y: py + 74, width: 108, height: 102), hi: 0xFFFFFF, mid: 0xD8E3F2, dark: 0x4A5975)
let visorRect = CGRect(x: px - 48, y: py + 98, width: 64, height: 48)
let visorPath = CGPath(roundedRect: visorRect, cornerWidth: 22, cornerHeight: 22, transform: nil)
ctx.saveGState()
ctx.addPath(visorPath)
ctx.clip()
radialSphere(rect: visorRect, hi: 0x85FFFF, mid: 0x0A8BE6, dark: 0x041B3E)
ctx.setFillColor(rgba(0xFFFFFF, 0.88))
ctx.fillEllipse(in: CGRect(x: visorRect.minX + 8, y: visorRect.maxY - 16, width: 30, height: 10))
ctx.restoreGState()

// Plasma Cutter Arc & Sparks
let bladePos = CGPoint(x: px - 122, y: py - 10)
radialGlow(center: bladePos, radius: 145, hex: 0x38F6FF, peakAlpha: 0.72)
ctx.setStrokeColor(rgba(0xE8F2FF))
ctx.setLineWidth(14)
ctx.move(to: CGPoint(x: px - 22, y: py + 38))
ctx.addLine(to: bladePos)
ctx.strokePath()
radialSphere(rect: CGRect(x: bladePos.x - 26, y: bladePos.y - 18, width: 52, height: 36), hi: 0xFFFFFF, mid: 0x38F6FF, dark: 0x0088FF)

// Bright sparks flying off plasma cut
ctx.setLineCap(.round)
ctx.setLineWidth(6)
for (sx, sy, dx, dy) in [
    (640.0, 480.0, -34.0, 26.0),
    (636.0, 472.0, -42.0, -18.0),
    (626.0, 486.0, -28.0, 46.0),
    (652.0, 496.0, -18.0, 38.0)
] {
    ctx.setStrokeColor(rgba(0xFFE66B, 0.95))
    ctx.move(to: CGPoint(x: sx, y: sy))
    ctx.addLine(to: CGPoint(x: sx + dx, y: sy + dy))
    ctx.strokePath()
}

// Outer Beveled Metallic Glass Frame
ctx.resetClip()
ctx.addPath(clipPath)
ctx.setStrokeColor(rgba(0x74F2FF, 0.65))
ctx.setLineWidth(10)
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
print("Generated 2027 icon at \(outputPath)")
