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

func drawSquatMonster(centerX cx: CGFloat, baseY by: CGFloat, w: CGFloat, h: CGFloat, hiHex: UInt32, midHex: UInt32, darkHex: UInt32, hornHex: UInt32, isTrapped: Bool) {
    // Sweeping outward curved horns (Y-up quartz coordinates)
    for side in [-1.0, 1.0] {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: cx + CGFloat(side) * w * 0.16, y: by + h * 0.80))
        ctx.addQuadCurve(to: CGPoint(x: cx + CGFloat(side) * w * 0.44, y: by + h * 1.18), control: CGPoint(x: cx + CGFloat(side) * w * 0.24, y: by + h * 1.12))
        ctx.addQuadCurve(to: CGPoint(x: cx + CGFloat(side) * w * 0.08, y: by + h * 0.88), control: CGPoint(x: cx + CGFloat(side) * w * 0.28, y: by + h * 0.96))
        ctx.closePath()
        ctx.setFillColor(rgba(hornHex))
        ctx.fillPath()
    }

    // Short tucked feet
    if !isTrapped {
        ctx.setFillColor(rgba(midHex))
        ctx.fillEllipse(in: CGRect(x: cx - w * 0.36, y: by - 6, width: w * 0.20, height: 26))
        ctx.fillEllipse(in: CGRect(x: cx + w * 0.16, y: by - 6, width: w * 0.20, height: 26))
    }

    // Wide squat arched carapace with scalloped lower skirt
    let x0 = cx - w * 0.5
    let x1 = cx + w * 0.5
    let topY = by + h * 0.96
    let skirtY = by + h * 0.16
    let shell = CGMutablePath()
    shell.move(to: CGPoint(x: x0, y: skirtY))
    shell.addQuadCurve(to: CGPoint(x: cx, y: topY), control: CGPoint(x: x0, y: topY * 0.98))
    shell.addQuadCurve(to: CGPoint(x: x1, y: skirtY), control: CGPoint(x: x1, y: topY * 0.98))
    let step = w / 3.0
    for i in stride(from: 2, through: 0, by: -1) {
        let rx0 = x0 + CGFloat(i) * step
        let rx1 = rx0 + step
        shell.addQuadCurve(to: CGPoint(x: rx0, y: skirtY), control: CGPoint(x: (rx0 + rx1) * 0.5, y: by - 4))
    }
    shell.closeSubpath()

    ctx.saveGState()
    ctx.addPath(shell)
    ctx.clip()
    let cols = [rgba(hiHex), rgba(midHex), rgba(darkHex)] as CFArray
    if let g = CGGradient(colorsSpace: colorSpace, colors: cols, locations: [0, 0.55, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: cx, y: topY), end: CGPoint(x: cx, y: by), options: [])
    }
    ctx.restoreGState()
    ctx.addPath(shell)
    ctx.setStrokeColor(rgba(0x100814, 0.9))
    ctx.setLineWidth(6)
    ctx.strokePath()

    // Large eyes with pupils
    let eyeY = by + h * 0.48
    for sx in [-w * 0.15, w * 0.15] {
        let eRect = CGRect(x: cx + sx - 18, y: eyeY, width: 36, height: 30)
        radialSphere(rect: eRect, hi: 0xFFFFFF, mid: 0xFFF399, dark: 0xE6A000)
        ctx.setFillColor(rgba(0x100816))
        ctx.fillEllipse(in: CGRect(x: cx + sx - 6, y: eyeY + 6, width: 12, height: 18))
    }

    // Fanged maw
    let jawRect = CGRect(x: cx - w * 0.22, y: by + h * 0.22, width: w * 0.44, height: 22)
    ctx.setFillColor(rgba(0x140610))
    ctx.fill(jawRect)
    ctx.setFillColor(rgba(0xFFFDF0))
    for fx in stride(from: jawRect.minX + 6, through: jawRect.maxX - 14, by: 18) {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: fx, y: jawRect.maxY))
        ctx.addLine(to: CGPoint(x: fx + 6, y: jawRect.minY + 6))
        ctx.addLine(to: CGPoint(x: fx + 12, y: jawRect.maxY))
        ctx.closePath()
        ctx.fillPath()
    }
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
for ry in stride(from: CGFloat(150), through: CGFloat(890), by: 92) {
    vGrad(rect: CGRect(x: ladderX - 54, y: ry - 8, width: 108, height: 16), topHex: 0xFFF3B0, botHex: 0x8F5412)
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
    let h: CGFloat = 64
    vGrad(rect: CGRect(x: x0, y: y + 14, width: x1 - x0, height: h - 28), topHex: 0x1D3252, botHex: 0x0F1C32)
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
drawShadedGirder(x0: 36, x1: 410, y: 420, moltenRight: true)
drawShadedGirder(x0: 630, x1: 988, y: 420, moltenLeft: true)
drawShadedGirder(x0: 36, x1: 988, y: 720)

// Wide Squat Trapped Red Monster wedged into molten opening
drawSquatMonster(centerX: 520, baseY: 365, w: 205, h: 145, hiHex: 0xFF5C6C, midHex: 0xCC142C, darkHex: 0x4E0410, hornHex: 0xFFD026, isTrapped: true)

// Wide Squat Green Boss patrolling top deck
drawSquatMonster(centerX: 745, baseY: 790, w: 185, h: 130, hiHex: 0x5EFF94, midHex: 0x14A84B, darkHex: 0x053D19, hornHex: 0xFF3BF0, isTrapped: false)

// Realistic Human Miner on right side of middle girder (red jacket, cyan trousers, boots, dark hair, holding steel-cyan shovel)
let hx: CGFloat = 786
let hy: CGFloat = 484 // standing on girder top (y=420 + h=64)
// Cyan trousers legs + boots
ctx.setLineCap(.round)
ctx.setLineWidth(28)
ctx.setStrokeColor(rgba(0x13638A))
ctx.move(to: CGPoint(x: hx - 12, y: hy + 96))
ctx.addLine(to: CGPoint(x: hx - 28, y: hy + 18))
ctx.strokePath()
ctx.setStrokeColor(rgba(0x26B5E8))
ctx.move(to: CGPoint(x: hx + 16, y: hy + 96))
ctx.addLine(to: CGPoint(x: hx + 34, y: hy + 18))
ctx.strokePath()
vGrad(rect: CGRect(x: hx - 52, y: hy, width: 42, height: 22), topHex: 0x6E5240, botHex: 0x2B1E17)
vGrad(rect: CGRect(x: hx + 14, y: hy, width: 44, height: 22), topHex: 0x6E5240, botHex: 0x2B1E17)
// Red tactical jacket
vGrad(rect: CGRect(x: hx - 32, y: hy + 90, width: 68, height: 96), topHex: 0xFF4F5E, botHex: 0x991220)
vGrad(rect: CGRect(x: hx - 34, y: hy + 90, width: 72, height: 18), topHex: 0x3D4657, botHex: 0x161B24)
// Human face & swept dark hair (facing left toward monster)
radialSphere(rect: CGRect(x: hx - 28, y: hy + 190, width: 58, height: 64), hi: 0xFFE3CB, mid: 0xE0A27A, dark: 0x965B3B)
ctx.setFillColor(rgba(0x241B1F))
ctx.fillEllipse(in: CGRect(x: hx - 28, y: hy + 226, width: 64, height: 34))
ctx.setFillColor(rgba(0xFFFFFF))
ctx.fillEllipse(in: CGRect(x: hx - 20, y: hy + 212, width: 14, height: 10))
ctx.setFillColor(rgba(0x162438))
ctx.fillEllipse(in: CGRect(x: hx - 18, y: hy + 214, width: 7, height: 7))

// Arms & Steel-Cyan Excavation Shovel plunging into cut
let gripEnd = CGPoint(x: hx - 34, y: hy + 184)
let bladePos = CGPoint(x: hx - 144, y: hy + 4)
radialGlow(center: bladePos, radius: 135, hex: 0x38F6FF, peakAlpha: 0.65)
ctx.setStrokeColor(rgba(0xFF4F5E))
ctx.setLineWidth(20)
ctx.move(to: CGPoint(x: hx - 22, y: hy + 162))
ctx.addLine(to: gripEnd)
ctx.strokePath()
ctx.setStrokeColor(rgba(0xA4B8D4))
ctx.setLineWidth(14)
ctx.move(to: gripEnd)
ctx.addLine(to: bladePos)
ctx.strokePath()
radialSphere(rect: CGRect(x: bladePos.x - 28, y: bladePos.y - 22, width: 56, height: 44), hi: 0xE8FCFF, mid: 0x45D6FF, dark: 0x0E5280)

// Plasma Sparks
ctx.setLineWidth(6)
for (sx, sy, dx, dy) in [(640.0, 488.0, -34.0, 32.0), (634.0, 476.0, -44.0, -14.0), (656.0, 496.0, -24.0, 52.0)] {
    ctx.setStrokeColor(rgba(0xFFE66B, 0.96))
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
