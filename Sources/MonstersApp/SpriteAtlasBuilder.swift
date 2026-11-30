import AppKit
import CoreGraphics
import Foundation
import Metal
import simd

public enum SpriteID: Int, CaseIterable, Sendable {
    // Row 0: Architecture & Girders
    case girderSolid = 0
    case girderLeftCap = 1
    case girderRightCap = 2
    case girderCutLeft = 3
    case girderCutRight = 4
    case girderCrack1 = 5
    case girderCrack2 = 6
    case girderCrack3 = 7

    // Row 1: Structures, HUD & VFX
    case ladderSegment = 8
    case wallPillar = 9
    case playerHelmetIcon = 10
    case softGlow = 11
    case sparkStreak = 12
    case shockwaveRing = 13
    case smokePuff = 14
    case electricArc = 15

    // Row 2: Space Explorer Poses 1
    case playerIdle = 16
    case playerRun0 = 17
    case playerRun1 = 18
    case playerRun2 = 19
    case playerRun3 = 20
    case playerClimb0 = 21
    case playerClimb1 = 22
    case stunStar = 23

    // Row 3: Space Explorer Actions
    case playerDig0 = 24
    case playerDig1 = 25
    case playerFill0 = 26
    case playerFill1 = 27

    // Row 4: Red Stalker (1-floor drop)
    case redWalk0 = 32
    case redWalk1 = 33
    case redTrapped = 34
    case redFalling = 35

    // Row 5: Green Bio-Brute (2-floor drop)
    case greenWalk0 = 40
    case greenWalk1 = 41
    case greenTrapped = 42
    case greenFalling = 43

    // Row 6: Blue Apex Overlord (3-floor drop)
    case blueWalk0 = 48
    case blueWalk1 = 49
    case blueTrapped = 50
    case blueFalling = 51

    public var col: Int { rawValue % 8 }
    public var row: Int { rawValue / 8 }
}

public final class SpriteAtlasBuilder {
    public static let atlasSize = 2048
    public static let cellSize = 256
    public static let gridCols = 8

    public let albedoTexture: MTLTexture
    public let normalTexture: MTLTexture
    public let emissiveTexture: MTLTexture

    public init?(device: MTLDevice) {
        let size = Self.atlasSize
        let rgbaBytes = size * size * 4
        let grayBytes = size * size
        let rgbSpace = CGColorSpaceCreateDeviceRGB()
        let graySpace = CGColorSpaceCreateDeviceGray()

        var albedoData = [UInt8](repeating: 0, count: rgbaBytes)
        var heightData = [UInt8](repeating: 0, count: grayBytes)
        var emissiveData = [UInt8](repeating: 0, count: rgbaBytes)
        var normalData = [UInt8](repeating: 0, count: rgbaBytes)

        let success: Bool = albedoData.withUnsafeMutableBytes { albRaw in
            heightData.withUnsafeMutableBytes { hRaw in
                emissiveData.withUnsafeMutableBytes { emRaw in
                    guard let albCtx = CGContext(
                        data: albRaw.baseAddress,
                        width: size,
                        height: size,
                        bitsPerComponent: 8,
                        bytesPerRow: size * 4,
                        space: rgbSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ),
                    let hCtx = CGContext(
                        data: hRaw.baseAddress,
                        width: size,
                        height: size,
                        bitsPerComponent: 8,
                        bytesPerRow: size,
                        space: graySpace,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue
                    ),
                    let emCtx = CGContext(
                        data: emRaw.baseAddress,
                        width: size,
                        height: size,
                        bitsPerComponent: 8,
                        bytesPerRow: size * 4,
                        space: rgbSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) else {
                        return false
                    }

                    // Flip once so (0,0) is visual top-left (+Y down), matching Metal v=0 & ArenaSpec
                    for c in [albCtx, hCtx, emCtx] {
                        c.translateBy(x: 0, y: CGFloat(size))
                        c.scaleBy(x: 1, y: -1)
                        c.setAllowsAntialiasing(true)
                        c.setShouldAntialias(true)
                    }

                    // Default shininess baseline in emissive alpha channel = 0.30 matte metal
                    emCtx.setFillColor(CGColor(colorSpace: rgbSpace, components: [0, 0, 0, 0.30])!)
                    emCtx.fill(CGRect(x: 0, y: 0, width: size, height: size))

                    Self.paintAllCells(alb: albCtx, height: hCtx, em: emCtx, rgb: rgbSpace, gray: graySpace)
                    return true
                }
            }
        }

        guard success else { return nil }

        // Convert Height map -> Tangent-Space Normal Map using intra-cell clamped Sobel
        Self.generateSobelNormals(from: heightData, into: &normalData, size: size, cellSize: Self.cellSize)

        guard let albTex = Self.makeTexture(device: device, data: albedoData, size: size),
              let normTex = Self.makeTexture(device: device, data: normalData, size: size),
              let emTex = Self.makeTexture(device: device, data: emissiveData, size: size) else {
            return nil
        }

        self.albedoTexture = albTex
        self.normalTexture = normTex
        self.emissiveTexture = emTex
    }

    public func uvRect(for id: SpriteID, insetPixels: Float = 1.5) -> SIMD4<Float> {
        let cell = Float(Self.cellSize)
        let total = Float(Self.atlasSize)
        let x0 = Float(id.col) * cell + insetPixels
        let y0 = Float(id.row) * cell + insetPixels
        let x1 = Float(id.col + 1) * cell - insetPixels
        let y1 = Float(id.row + 1) * cell - insetPixels
        return SIMD4<Float>(x0 / total, y0 / total, x1 / total, y1 / total)
    }

    private static func makeTexture(device: MTLDevice, data: [UInt8], size: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: size,
            height: size,
            mipmapped: true
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, size, size),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: size * 4
                )
            }
        }
        if let queue = device.makeCommandQueue(),
           let cb = queue.makeCommandBuffer(),
           let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        return tex
    }

    private static func generateSobelNormals(
        from height: [UInt8],
        into normals: inout [UInt8],
        size: Int,
        cellSize: Int
    ) {
        let strength: Float = 3.1
        height.withUnsafeBufferPointer { hPtr in
            normals.withUnsafeMutableBufferPointer { nPtr in
                let h = hPtr.baseAddress!
                let n = nPtr.baseAddress!

                func sample(_ x: Int, _ y: Int, _ cMinX: Int, _ cMaxX: Int, _ cMinY: Int, _ cMaxY: Int) -> Float {
                    let cx = min(cMaxX, max(cMinX, x))
                    let cy = min(cMaxY, max(cMinY, y))
                    return Float(h[cy * size + cx]) / 255.0
                }

                for y in 0..<size {
                    let cellY = (y / cellSize) * cellSize
                    let cMinY = cellY
                    let cMaxY = cellY + cellSize - 1
                    for x in 0..<size {
                        let cellX = (x / cellSize) * cellSize
                        let cMinX = cellX
                        let cMaxX = cellX + cellSize - 1

                        let tl = sample(x - 1, y - 1, cMinX, cMaxX, cMinY, cMaxY)
                        let t  = sample(x,     y - 1, cMinX, cMaxX, cMinY, cMaxY)
                        let tr = sample(x + 1, y - 1, cMinX, cMaxX, cMinY, cMaxY)
                        let l  = sample(x - 1, y,     cMinX, cMaxX, cMinY, cMaxY)
                        let r  = sample(x + 1, y,     cMinX, cMaxX, cMinY, cMaxY)
                        let bl = sample(x - 1, y + 1, cMinX, cMaxX, cMinY, cMaxY)
                        let b  = sample(x,     y + 1, cMinX, cMaxX, cMinY, cMaxY)
                        let br = sample(x + 1, y + 1, cMinX, cMaxX, cMinY, cMaxY)

                        let dx = (tr + 2.0 * r + br) - (tl + 2.0 * l + bl)
                        let dy = (bl + 2.0 * b + br) - (tl + 2.0 * t + tr)
                        var vec = simd_normalize(SIMD3<Float>(-dx * strength, -dy * strength, 1.0))
                        if !vec.x.isFinite || !vec.y.isFinite || !vec.z.isFinite {
                            vec = SIMD3<Float>(0, 0, 1)
                        }

                        let idx = (y * size + x) * 4
                        n[idx + 0] = UInt8(min(255, max(0, Int((vec.x * 0.5 + 0.5) * 255.0))))
                        n[idx + 1] = UInt8(min(255, max(0, Int((vec.y * 0.5 + 0.5) * 255.0))))
                        n[idx + 2] = UInt8(min(255, max(0, Int((vec.z * 0.5 + 0.5) * 255.0))))
                        n[idx + 3] = 255
                    }
                }
            }
        }
    }

    // MARK: - Cell Dispatch

    private struct BrushCtx {
        let alb: CGContext
        let h: CGContext
        let em: CGContext
        let rgb: CGColorSpace
        let gray: CGColorSpace

        func rgba(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return CGColor(colorSpace: rgb, components: [r, g, b, alpha])!
        }

        func grayCol(_ v: CGFloat, _ alpha: CGFloat = 1.0) -> CGColor {
            CGColor(colorSpace: gray, components: [v, alpha])!
        }

        func linearGrad(_ ctx: CGContext, rect: CGRect, topHex: UInt32, bottomHex: UInt32, alpha: CGFloat = 1.0) {
            ctx.saveGState()
            ctx.clip(to: rect)
            let cols = [rgba(topHex, alpha), rgba(bottomHex, alpha)] as CFArray
            if let g = CGGradient(colorsSpace: rgb, colors: cols, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
            }
            ctx.restoreGState()
        }

        func hLinearGrad(_ ctx: CGContext, rect: CGRect, leftHex: UInt32, midHex: UInt32, rightHex: UInt32) {
            ctx.saveGState()
            ctx.clip(to: rect)
            let cols = [rgba(leftHex), rgba(midHex), rgba(rightHex)] as CFArray
            if let g = CGGradient(colorsSpace: rgb, colors: cols, locations: [0, 0.45, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
            }
            ctx.restoreGState()
        }

        func radialSphere(_ ctx: CGContext, rect: CGRect, hi: CGColor, mid: CGColor, dark: CGColor) {
            ctx.saveGState()
            ctx.addEllipse(in: rect)
            ctx.clip()
            let cols = [hi, mid, dark] as CFArray
            let center = CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.32)
            let radius = max(rect.width, rect.height) * 0.72
            if let g = CGGradient(colorsSpace: rgb, colors: cols, locations: [0.0, 0.52, 1.0]) {
                ctx.drawRadialGradient(g, startCenter: center, startRadius: 1, endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: radius, options: [.drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }

        func heightDome(_ rect: CGRect, peak: CGFloat = 0.85, base: CGFloat = 0.25) {
            h.saveGState()
            h.addEllipse(in: rect)
            h.clip()
            let cols = [grayCol(peak), grayCol((peak + base) * 0.5), grayCol(base)] as CFArray
            let c = CGPoint(x: rect.minX + rect.width * 0.38, y: rect.minY + rect.height * 0.34)
            if let g = CGGradient(colorsSpace: gray, colors: cols, locations: [0, 0.55, 1]) {
                h.drawRadialGradient(g, startCenter: c, startRadius: 1, endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: max(rect.width, rect.height) * 0.68, options: [.drawsAfterEndLocation])
            }
            h.restoreGState()
        }

        func setEmissive(_ hex: UInt32, intensity: CGFloat = 1.0, shininess: CGFloat = 0.75) {
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0 * intensity
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0 * intensity
            let b = CGFloat(hex & 0xFF) / 255.0 * intensity
            em.setFillColor(CGColor(colorSpace: rgb, components: [min(1, r), min(1, g), min(1, b), shininess])!)
            em.setStrokeColor(CGColor(colorSpace: rgb, components: [min(1, r), min(1, g), min(1, b), shininess])!)
        }

        func setShininess(_ shininess: CGFloat) {
            em.setFillColor(CGColor(colorSpace: rgb, components: [0, 0, 0, shininess])!)
        }
    }

    private static func paintCell(
        _ id: SpriteID,
        alb: CGContext,
        height: CGContext,
        em: CGContext,
        rgb: CGColorSpace,
        gray: CGColorSpace,
        draw: (BrushCtx) -> Void
    ) {
        let ox = CGFloat(id.col * cellSize)
        let oy = CGFloat(id.row * cellSize)
        let clipRect = CGRect(x: ox, y: oy, width: CGFloat(cellSize), height: CGFloat(cellSize))
        for c in [alb, height, em] {
            c.saveGState()
            c.clip(to: clipRect)
            c.translateBy(x: ox, y: oy)
        }
        draw(BrushCtx(alb: alb, h: height, em: em, rgb: rgb, gray: gray))
        for c in [alb, height, em] {
            c.restoreGState()
        }
    }

    private static func paintAllCells(
        alb: CGContext,
        height: CGContext,
        em: CGContext,
        rgb: CGColorSpace,
        gray: CGColorSpace
    ) {
        // Row 0: Girders
        paintCell(.girderSolid, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawGirderBase(b, x0: 0, x1: 256, crackStage: 0)
        }
        paintCell(.girderLeftCap, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawGirderEndCap(b, isRight: false)
        }
        paintCell(.girderRightCap, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawGirderEndCap(b, isRight: true)
        }
        paintCell(.girderCutLeft, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawCutGirderStub(b, isRightStub: false)
        }
        paintCell(.girderCutRight, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawCutGirderStub(b, isRightStub: true)
        }
        paintCell(.girderCrack1, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawGirderBase(b, x0: 0, x1: 256, crackStage: 1)
        }
        paintCell(.girderCrack2, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawGirderBase(b, x0: 0, x1: 256, crackStage: 2)
        }
        paintCell(.girderCrack3, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { b in
            drawGirderBase(b, x0: 0, x1: 256, crackStage: 3)
        }

        // Row 1: Ladder, Pillar, Helmet Icon, VFX
        paintCell(.ladderSegment, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawLadderSegment($0) }
        paintCell(.wallPillar, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawWallPillar($0) }
        paintCell(.playerHelmetIcon, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawHelmetPortrait($0) }
        paintCell(.softGlow, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawSoftGlow($0) }
        paintCell(.sparkStreak, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawSparkStreak($0) }
        paintCell(.shockwaveRing, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawShockwaveRing($0) }
        paintCell(.smokePuff, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawSmokePuff($0) }
        paintCell(.electricArc, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawElectricArc($0) }

        // Row 2 & 3: Space Explorer Poses
        paintCell(.playerIdle, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .idle)
        }
        paintCell(.playerRun0, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .run(0))
        }
        paintCell(.playerRun1, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .run(1))
        }
        paintCell(.playerRun2, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .run(2))
        }
        paintCell(.playerRun3, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .run(3))
        }
        paintCell(.playerClimb0, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .climb(0))
        }
        paintCell(.playerClimb1, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .climb(1))
        }
        paintCell(.stunStar, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawStunStar($0) }

        paintCell(.playerDig0, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .dig(0))
        }
        paintCell(.playerDig1, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .dig(1))
        }
        paintCell(.playerFill0, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .fill(0))
        }
        paintCell(.playerFill1, alb: alb, height: height, em: em, rgb: rgb, gray: gray) {
            drawExplorer($0, pose: .fill(1))
        }

        // Rows 4..6: Red, Green, Blue Monsters
        let monsterRows: [(MonsterStyle, SpriteID, SpriteID, SpriteID, SpriteID)] = [
            (.red, .redWalk0, .redWalk1, .redTrapped, .redFalling),
            (.green, .greenWalk0, .greenWalk1, .greenTrapped, .greenFalling),
            (.blue, .blueWalk0, .blueWalk1, .blueTrapped, .blueFalling)
        ]
        for (style, w0, w1, trap, fall) in monsterRows {
            paintCell(w0, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawMonster($0, style: style, pose: .walk0) }
            paintCell(w1, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawMonster($0, style: style, pose: .walk1) }
            paintCell(trap, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawMonster($0, style: style, pose: .trapped) }
            paintCell(fall, alb: alb, height: height, em: em, rgb: rgb, gray: gray) { drawMonster($0, style: style, pose: .falling) }
        }
    }

    // MARK: - Architecture Painting

    private static func drawGirderBase(_ b: BrushCtx, x0: CGFloat, x1: CGFloat, crackStage: Int) {
        let topY: CGFloat = 24
        let botY: CGFloat = 232
        let w = x1 - x0
        let totalH = botY - topY

        // Recessed interior steel web
        let webRect = CGRect(x: x0, y: topY + 26, width: w, height: totalH - 52)
        b.linearGrad(b.alb, rect: webRect, topHex: 0x3C485E, bottomHex: 0x263042)
        b.h.setFillColor(b.grayCol(0.28))
        b.h.fill(webRect)

        // Vertical brushed metallic web ribs
        for rx in stride(from: x0 + 16, through: x1 - 16, by: 32) {
            b.alb.setFillColor(b.rgba(0x52627C, 0.45))
            b.alb.fill(CGRect(x: rx, y: webRect.minY, width: 6, height: webRect.height))
            b.h.setFillColor(b.grayCol(0.36))
            b.h.fill(CGRect(x: rx, y: webRect.minY, width: 6, height: webRect.height))
        }

        // Diagonal Steel X-Truss Braces
        let trussSegments: [(CGFloat, CGFloat)] = [(x0 + 8, x0 + 124), (x0 + 132, x1 - 8)]
        for (sa, sb) in trussSegments {
            for diag in 0..<2 {
                let p0 = diag == 0 ? CGPoint(x: sa, y: topY + 38) : CGPoint(x: sa, y: botY - 38)
                let p1 = diag == 0 ? CGPoint(x: sb, y: botY - 38) : CGPoint(x: sb, y: topY + 38)

                // AO drop shadow
                b.alb.setLineCap(.round)
                b.alb.setLineWidth(24)
                b.alb.setStrokeColor(b.rgba(0x101622, 0.72))
                b.alb.move(to: CGPoint(x: p0.x, y: p0.y + 6))
                b.alb.addLine(to: CGPoint(x: p1.x, y: p1.y + 6))
                b.alb.strokePath()

                // Main beam strut
                b.alb.setLineWidth(18)
                b.alb.setStrokeColor(b.rgba(0x8CA2C4, 1.0))
                b.alb.move(to: p0)
                b.alb.addLine(to: p1)
                b.alb.strokePath()

                // Specular core highlight
                b.alb.setLineWidth(6)
                b.alb.setStrokeColor(b.rgba(0xD8E8FF, 0.85))
                b.alb.move(to: CGPoint(x: p0.x, y: p0.y - 3))
                b.alb.addLine(to: CGPoint(x: p1.x, y: p1.y - 3))
                b.alb.strokePath()

                b.h.setLineCap(.round)
                b.h.setLineWidth(18)
                b.h.setStrokeColor(b.grayCol(0.62))
                b.h.move(to: p0)
                b.h.addLine(to: p1)
                b.h.strokePath()
            }
        }

        // Center glowing energy conduit strip
        let conduitRect = CGRect(x: x0, y: 121, width: w, height: 14)
        b.alb.setFillColor(b.rgba(0x192434, 1.0))
        b.alb.fill(CGRect(x: x0, y: 117, width: w, height: 22))
        b.alb.setFillColor(b.rgba(0xE8F6FF, 0.92))
        b.alb.fill(conduitRect)
        b.setEmissive(0xFFFFFF, intensity: 0.72, shininess: 0.90)
        b.em.fill(CGRect(x: x0, y: 123, width: w, height: 10))

        // Top & Bottom Beveled I-Beam Flanges
        let topFlange = CGRect(x: x0, y: topY, width: w, height: 38)
        let botFlange = CGRect(x: x0, y: botY - 34, width: w, height: 34)
        b.linearGrad(b.alb, rect: topFlange, topHex: 0xF2F7FF, bottomHex: 0x6D82A6)
        b.linearGrad(b.alb, rect: botFlange, topHex: 0x9BB0D1, bottomHex: 0x3D4C66)

        // Bright beveled top walking deck edge
        b.alb.setFillColor(b.rgba(0xFFFFFF, 0.92))
        b.alb.fill(CGRect(x: x0, y: topY, width: w, height: 6))
        b.alb.setFillColor(b.rgba(0x1A2433, 0.78))
        b.alb.fill(CGRect(x: x0, y: topFlange.maxY - 4, width: w, height: 4))

        b.h.setFillColor(b.grayCol(0.90))
        b.h.fill(topFlange)
        b.h.setFillColor(b.grayCol(0.76))
        b.h.fill(botFlange)
        b.setEmissive(0xFFFFFF, intensity: 0.25, shininess: 0.88)
        b.em.fill(CGRect(x: x0, y: topY + 1, width: w, height: 4))

        // Rivets along top and bottom flanges
        b.setShininess(0.92)
        for rx in stride(from: x0 + 20, through: x1 - 20, by: 44) {
            for ry in [topY + 18, botY - 17] {
                let rRect = CGRect(x: rx - 7, y: ry - 7, width: 14, height: 14)
                b.radialSphere(b.alb, rect: rRect, hi: b.rgba(0xFFFFFF), mid: b.rgba(0x8EA3C4), dark: b.rgba(0x2F3B4F))
                b.heightDome(rRect, peak: 0.98, base: 0.75)
            }
        }

        // Progressive Plasma-Cut Fracture Overlay
        if crackStage > 0 {
            let cutHalfW: CGFloat = crackStage == 1 ? 28 : (crackStage == 2 ? 56 : 92)
            let cx: CGFloat = 128
            let gapRect = CGRect(x: cx - cutHalfW, y: topY - 2, width: cutHalfW * 2, height: totalH + 4)

            // Carve center fracture void
            b.alb.clear(CGRect(x: cx - cutHalfW * 0.62, y: topY, width: cutHalfW * 1.24, height: totalH))
            b.h.setFillColor(b.grayCol(0.05))
            b.h.fill(CGRect(x: cx - cutHalfW * 0.62, y: topY, width: cutHalfW * 1.24, height: totalH))
            b.em.clear(CGRect(x: cx - cutHalfW * 0.62, y: topY, width: cutHalfW * 1.24, height: totalH))

            // Molten glowing fracture lip
            for side in [-1.0, 1.0] {
                let lipX = cx + CGFloat(side) * cutHalfW * 0.62 - (side < 0 ? 18 : 0)
                let lip = CGRect(x: lipX, y: topY + 2, width: 18, height: totalH - 4)
                b.alb.setFillColor(b.rgba(0xFF9C2E, 0.96))
                b.alb.fill(lip)
                b.alb.setFillColor(b.rgba(0xFFF6C2, 0.98))
                b.alb.fill(CGRect(x: side < 0 ? lip.maxX - 6 : lip.minX, y: topY + 4, width: 6, height: totalH - 8))

                b.setEmissive(0xFF7A18, intensity: 1.0, shininess: 0.9)
                b.em.fill(lip)
                b.setEmissive(0xFFE699, intensity: 1.0, shininess: 0.9)
                b.em.fill(CGRect(x: side < 0 ? lip.maxX - 5 : lip.minX, y: topY + 4, width: 5, height: totalH - 8))
            }

            // Jagged heat fractures extending outward
            b.alb.setLineWidth(5)
            b.alb.setStrokeColor(b.rgba(0xFFB338, 0.9))
            b.setEmissive(0xFF8822, intensity: 0.95, shininess: 0.6)
            b.em.setLineWidth(5)
            for s in [-1.0, 1.0] {
                let bx = gapRect.midX + CGFloat(s) * cutHalfW * 0.62
                b.alb.move(to: CGPoint(x: bx, y: 95))
                b.alb.addLine(to: CGPoint(x: bx + CGFloat(s) * 26, y: 120))
                b.alb.addLine(to: CGPoint(x: bx + CGFloat(s) * 42, y: 162))
                b.alb.strokePath()

                b.em.move(to: CGPoint(x: bx, y: 95))
                b.em.addLine(to: CGPoint(x: bx + CGFloat(s) * 26, y: 120))
                b.em.addLine(to: CGPoint(x: bx + CGFloat(s) * 42, y: 162))
                b.em.strokePath()
            }
        }
    }

    private static func drawCutGirderStub(_ b: BrushCtx, isRightStub: Bool) {
        let topY: CGFloat = 24
        let botY: CGFloat = 232
        let stubX0: CGFloat = isRightStub ? 132 : 0
        let stubX1: CGFloat = isRightStub ? 256 : 124
        let w = stubX1 - stubX0

        let topFlange = CGRect(x: stubX0, y: topY, width: w, height: 38)
        let webRect = CGRect(x: stubX0, y: topY + 38, width: w, height: (botY - topY) - 72)
        let botFlange = CGRect(x: stubX0, y: botY - 34, width: w, height: 34)

        b.linearGrad(b.alb, rect: webRect, topHex: 0x3C485E, bottomHex: 0x263042)
        b.linearGrad(b.alb, rect: topFlange, topHex: 0xF2F7FF, bottomHex: 0x6D82A6)
        b.linearGrad(b.alb, rect: botFlange, topHex: 0x9BB0D1, bottomHex: 0x3D4C66)

        b.h.setFillColor(b.grayCol(0.32))
        b.h.fill(webRect)
        b.h.setFillColor(b.grayCol(0.90))
        b.h.fill(topFlange)
        b.h.setFillColor(b.grayCol(0.76))
        b.h.fill(botFlange)

        // Glowing plasma-sheared edge facing the open hole
        let shearX = isRightStub ? stubX0 : stubX1 - 22
        let shearRect = CGRect(x: shearX, y: topY + 2, width: 22, height: (botY - topY) - 4)
        b.alb.setFillColor(b.rgba(0xFF6F1A, 0.96))
        b.alb.fill(shearRect)
        let hotX = isRightStub ? stubX0 : stubX1 - 8
        b.alb.setFillColor(b.rgba(0xFFF6C8, 1.0))
        b.alb.fill(CGRect(x: hotX, y: topY + 4, width: 8, height: (botY - topY) - 8))

        b.setEmissive(0xFF6E1A, intensity: 1.0, shininess: 0.92)
        b.em.fill(shearRect)
        b.setEmissive(0xFFE99A, intensity: 1.0, shininess: 0.95)
        b.em.fill(CGRect(x: hotX, y: topY + 4, width: 8, height: (botY - topY) - 8))
    }

    private static func drawGirderEndCap(_ b: BrushCtx, isRight: Bool) {
        let capRect = CGRect(x: isRight ? 0 : 120, y: 12, width: 136, height: 232)
        b.linearGrad(b.alb, rect: capRect, topHex: 0x8CA2C2, bottomHex: 0x2F3B4F)
        b.h.setFillColor(b.grayCol(0.85))
        b.h.fill(capRect)

        // Industrial hazard stripes
        b.alb.saveGState()
        b.alb.clip(to: CGRect(x: capRect.minX + 12, y: 36, width: capRect.width - 24, height: 184))
        b.alb.setFillColor(b.rgba(0xFFBE2E, 0.95))
        for offset in stride(from: -220, through: 260, by: 44) {
            b.alb.beginPath()
            b.alb.move(to: CGPoint(x: capRect.minX + CGFloat(offset), y: 220))
            b.alb.addLine(to: CGPoint(x: capRect.minX + CGFloat(offset) + 22, y: 220))
            b.alb.addLine(to: CGPoint(x: capRect.minX + CGFloat(offset) + 122, y: 36))
            b.alb.addLine(to: CGPoint(x: capRect.minX + CGFloat(offset) + 100, y: 36))
            b.alb.closePath()
            b.alb.fillPath()
        }
        b.alb.restoreGState()

        // Corner bolts
        for (bx, by) in [(capRect.minX + 26, 26.0), (capRect.maxX - 26, 26.0), (capRect.minX + 26, 230.0), (capRect.maxX - 26, 230.0)] {
            let r = CGRect(x: bx - 9, y: by - 9, width: 18, height: 18)
            b.radialSphere(b.alb, rect: r, hi: b.rgba(0xFFFFFF), mid: b.rgba(0x8FA3C2), dark: b.rgba(0x283244))
            b.heightDome(r, peak: 0.96, base: 0.80)
        }
    }

    private static func drawLadderSegment(_ b: BrushCtx) {
        let leftRailX: CGFloat = 46
        let rightRailX: CGFloat = 186
        let railW: CGFloat = 24

        // Rungs first (behind rails)
        let rungYs: [CGFloat] = [26, 76, 128, 180, 230]
        for ry in rungYs {
            let rungRect = CGRect(x: leftRailX + 10, y: ry - 10, width: (rightRailX - leftRailX) + 4, height: 20)
            b.linearGrad(b.alb, rect: rungRect, topHex: 0xFFF3B0, bottomHex: 0x8F5614)
            b.alb.setFillColor(b.rgba(0xFFFFFF, 0.72))
            b.alb.fill(CGRect(x: rungRect.minX, y: ry - 6, width: rungRect.width, height: 4))

            // Cylindrical horizontal rung height gradient
            b.h.saveGState()
            b.h.clip(to: rungRect)
            let cols = [b.grayCol(0.25), b.grayCol(0.92), b.grayCol(0.20)] as CFArray
            if let g = CGGradient(colorsSpace: b.gray, colors: cols, locations: [0, 0.38, 1]) {
                b.h.drawLinearGradient(g, start: CGPoint(x: 128, y: rungRect.minY), end: CGPoint(x: 128, y: rungRect.maxY), options: [])
            }
            b.h.restoreGState()

            // Emissive center knurl accent
            b.setEmissive(0xFFFFFF, intensity: 0.40, shininess: 0.92)
            b.em.fill(CGRect(x: leftRailX + 36, y: ry - 3, width: rightRailX - leftRailX - 48, height: 6))
        }

        // Tubular Vertical Rails
        for rx in [leftRailX, rightRailX] {
            let railRect = CGRect(x: rx, y: 0, width: railW, height: 256)
            b.hLinearGrad(b.alb, rect: railRect, leftHex: 0x9C6B14, midHex: 0xFFF7D1, rightHex: 0x5E3E0B)

            // Cylindrical vertical normal curvature
            b.h.saveGState()
            b.h.clip(to: railRect)
            let cols = [b.grayCol(0.25), b.grayCol(0.98), b.grayCol(0.22)] as CFArray
            if let g = CGGradient(colorsSpace: b.gray, colors: cols, locations: [0, 0.42, 1]) {
                b.h.drawLinearGradient(g, start: CGPoint(x: railRect.minX, y: 128), end: CGPoint(x: railRect.maxX, y: 128), options: [])
            }
            b.h.restoreGState()

            // Mounting collars at rung junctions
            b.setShininess(0.92)
            for ry in rungYs {
                let collar = CGRect(x: rx - 4, y: ry - 12, width: railW + 8, height: 24)
                b.alb.setFillColor(b.rgba(0x4E5C73, 0.95))
                b.alb.fill(collar)
                b.alb.setFillColor(b.rgba(0xCEDCF2, 0.80))
                b.alb.fill(CGRect(x: collar.minX + 3, y: ry - 9, width: collar.width - 6, height: 5))
                b.h.setFillColor(b.grayCol(0.92))
                b.h.fill(collar)
            }
        }
    }

    private static func drawWallPillar(_ b: BrushCtx) {
        let body = CGRect(x: 16, y: 0, width: 224, height: 256)
        b.hLinearGrad(b.alb, rect: body, leftHex: 0x1E2638, midHex: 0x516485, rightHex: 0x1B2230)
        b.h.setFillColor(b.grayCol(0.65))
        b.h.fill(body)

        // Recessed armor seam plates
        for sy in [0.0, 128.0] {
            let plate = CGRect(x: 28, y: sy + 8, width: 200, height: 112)
            b.alb.setStrokeColor(b.rgba(0x0D121C, 0.9))
            b.alb.setLineWidth(5)
            b.alb.stroke(plate)
            b.alb.setStrokeColor(b.rgba(0x9BB2D6, 0.45))
            b.alb.setLineWidth(2)
            b.alb.stroke(plate.insetBy(dx: 3, dy: 3))

            // Vertical glowing telemetry slot
            let slot = CGRect(x: 118, y: sy + 32, width: 20, height: 64)
            b.alb.setFillColor(b.rgba(0x0F1826))
            b.alb.fill(slot)
            b.setEmissive(0xFFFFFF, intensity: 0.55, shininess: 0.85)
            b.em.fill(CGRect(x: 123, y: sy + 38, width: 10, height: 52))
            b.alb.setFillColor(b.rgba(0xC8F0FF, 0.9))
            b.alb.fill(CGRect(x: 123, y: sy + 38, width: 10, height: 52))
        }
    }

    private static func drawHelmetPortrait(_ b: BrushCtx) {
        // Reserve-lives HUD portrait: realistic human hero head + collar bust
        let collar = CGRect(x: 68, y: 184, width: 120, height: 48)
        b.linearGrad(b.alb, rect: collar, topHex: 0xF23847, bottomHex: 0x8F1120)
        b.h.setFillColor(b.grayCol(0.75))
        b.h.fill(collar)
        drawHumanHead(b, center: CGPoint(x: 128, y: 118), scale: 1.65, tiltRad: 0, lookDown: false)
    }

    // MARK: - VFX Sprites

    private static func drawSoftGlow(_ b: BrushCtx) {
        let rect = CGRect(x: 8, y: 8, width: 240, height: 240)
        let cols = [b.rgba(0xFFFFFF, 1.0), b.rgba(0xFFFFFF, 0.45), b.rgba(0xFFFFFF, 0.08), b.rgba(0xFFFFFF, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: cols, locations: [0.0, 0.25, 0.65, 1.0]) {
            b.alb.drawRadialGradient(g, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: 118, options: [])
        }
    }

    private static func drawSparkStreak(_ b: BrushCtx) {
        b.alb.saveGState()
        let haloCols = [b.rgba(0xFFFFFF, 0.8), b.rgba(0xFFFFFF, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: haloCols, locations: [0, 1]) {
            b.alb.drawRadialGradient(g, startCenter: CGPoint(x: 196, y: 128), startRadius: 2, endCenter: CGPoint(x: 165, y: 128), endRadius: 96, options: [])
        }
        // Bright tapered streak
        b.alb.beginPath()
        b.alb.move(to: CGPoint(x: 16, y: 128))
        b.alb.addQuadCurve(to: CGPoint(x: 238, y: 128), control: CGPoint(x: 180, y: 98))
        b.alb.addQuadCurve(to: CGPoint(x: 16, y: 128), control: CGPoint(x: 180, y: 158))
        b.alb.closePath()
        b.alb.setFillColor(b.rgba(0xFFFFFF, 1.0))
        b.alb.fillPath()
        b.alb.restoreGState()
    }

    private static func drawShockwaveRing(_ b: BrushCtx) {
        let cols = [
            b.rgba(0xFFFFFF, 0.0),
            b.rgba(0xFFFFFF, 0.14),
            b.rgba(0xFFFFFF, 0.96),
            b.rgba(0xFFFFFF, 0.55),
            b.rgba(0xFFFFFF, 0.0)
        ] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: cols, locations: [0.0, 0.62, 0.78, 0.90, 1.0]) {
            b.alb.drawRadialGradient(g, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: 128, y: 128), endRadius: 118, options: [])
        }
    }

    private static func drawSmokePuff(_ b: BrushCtx) {
        let lobes: [(CGFloat, CGFloat, CGFloat)] = [
            (128, 128, 86), (92, 134, 62), (164, 134, 60), (112, 98, 56), (148, 102, 54)
        ]
        for (lx, ly, lr) in lobes {
            let cols = [b.rgba(0xFFFFFF, 0.42), b.rgba(0xFFFFFF, 0.14), b.rgba(0xFFFFFF, 0.0)] as CFArray
            if let g = CGGradient(colorsSpace: b.rgb, colors: cols, locations: [0.0, 0.55, 1.0]) {
                b.alb.drawRadialGradient(g, startCenter: CGPoint(x: lx, y: ly), startRadius: 0, endCenter: CGPoint(x: lx, y: ly), endRadius: lr, options: [])
            }
        }
    }

    private static func drawElectricArc(_ b: BrushCtx) {
        let pts: [CGPoint] = [
            CGPoint(x: 14, y: 128),
            CGPoint(x: 54, y: 98),
            CGPoint(x: 86, y: 142),
            CGPoint(x: 124, y: 92),
            CGPoint(x: 164, y: 148),
            CGPoint(x: 202, y: 108),
            CGPoint(x: 242, y: 128)
        ]
        b.alb.setLineCap(.round)
        b.alb.setLineJoin(.round)
        // Outer glow stroke
        b.alb.setLineWidth(24)
        b.alb.setStrokeColor(b.rgba(0xFFFFFF, 0.35))
        b.alb.addLines(between: pts)
        b.alb.strokePath()
        // Core arc
        b.alb.setLineWidth(8)
        b.alb.setStrokeColor(b.rgba(0xFFFFFF, 0.98))
        b.alb.addLines(between: pts)
        b.alb.strokePath()
        // Small secondary fork
        b.alb.setLineWidth(4)
        b.alb.move(to: pts[2])
        b.alb.addLine(to: CGPoint(x: 112, y: 174))
        b.alb.addLine(to: CGPoint(x: 145, y: 166))
        b.alb.strokePath()
    }

    private static func drawStunStar(_ b: BrushCtx) {
        let c = CGPoint(x: 128, y: 128)
        let haloCols = [b.rgba(0xFFFFFF, 0.85), b.rgba(0xFFFFFF, 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: haloCols, locations: [0, 1]) {
            b.alb.drawRadialGradient(g, startCenter: c, startRadius: 4, endCenter: c, endRadius: 95, options: [])
        }
        b.alb.beginPath()
        for i in 0..<8 {
            let ang = CGFloat(i) * (.pi / 4.0)
            let rad: CGFloat = (i % 2 == 0) ? 94 : 26
            let pt = CGPoint(x: c.x + cos(ang) * rad, y: c.y + sin(ang) * rad)
            if i == 0 { b.alb.move(to: pt) } else { b.alb.addLine(to: pt) }
        }
        b.alb.closePath()
        b.alb.setFillColor(b.rgba(0xFFFFFF, 1.0))
        b.alb.fillPath()
        b.setEmissive(0xFFFFFF, intensity: 1.0, shininess: 0.95)
        b.em.fillEllipse(in: CGRect(x: 84, y: 84, width: 88, height: 88))
    }

    // MARK: - Human Hero Miner Painting (Multi-Jointed + Excavation Shovel)

    private enum ExplorerPose {
        case idle
        case run(Int)
        case climb(Int)
        case dig(Int)
        case fill(Int)
    }

    /// Draws an anatomically tapered limb bone segment between A and C with contoured shading + height ridge.
    private static func drawTaperedLimb(
        _ b: BrushCtx,
        from a: CGPoint,
        to c: CGPoint,
        startRadius r0: CGFloat,
        endRadius r1: CGFloat,
        baseHex: UInt32,
        hiHex: UInt32,
        darkHex: UInt32,
        heightBase: CGFloat,
        heightPeak: CGFloat
    ) {
        let dx = c.x - a.x
        let dy = c.y - a.y
        let len = max(1.0, hypot(dx, dy))
        let nx = -dy / len
        let ny = dx / len

        let p0 = CGPoint(x: a.x + nx * r0, y: a.y + ny * r0)
        let p1 = CGPoint(x: c.x + nx * r1, y: c.y + ny * r1)
        let p3 = CGPoint(x: a.x - nx * r0, y: a.y - ny * r0)

        let path = CGMutablePath()
        path.move(to: p0)
        path.addLine(to: p1)
        path.addArc(center: c, radius: r1, startAngle: atan2(ny, nx), endAngle: atan2(-ny, -nx), clockwise: true)
        path.addLine(to: p3)
        path.addArc(center: a, radius: r0, startAngle: atan2(-ny, -nx), endAngle: atan2(ny, nx), clockwise: true)
        path.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(path)
        b.alb.clip()
        let cols = [b.rgba(hiHex), b.rgba(baseHex), b.rgba(darkHex)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: cols, locations: [0.0, 0.52, 1.0]) {
            b.alb.drawLinearGradient(
                g,
                start: CGPoint(x: a.x - nx * r0, y: a.y - ny * r0),
                end: CGPoint(x: a.x + nx * r0, y: a.y + ny * r0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        b.alb.restoreGState()

        // Crisp dark garment outline
        b.alb.addPath(path)
        b.alb.setStrokeColor(b.rgba(0x141822, 0.85))
        b.alb.setLineWidth(2.6)
        b.alb.strokePath()

        // Contoured 3D cylinder height in height map
        b.h.saveGState()
        b.h.addPath(path)
        b.h.clip()
        let hCols = [b.grayCol(heightBase), b.grayCol(heightPeak), b.grayCol(heightBase * 0.85)] as CFArray
        if let hg = CGGradient(colorsSpace: b.gray, colors: hCols, locations: [0.0, 0.45, 1.0]) {
            b.h.drawLinearGradient(
                hg,
                start: CGPoint(x: a.x - nx * r0, y: a.y - ny * r0),
                end: CGPoint(x: a.x + nx * r0, y: a.y + ny * r0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        b.h.restoreGState()
    }

    private static func drawJointedLeg(
        _ b: BrushCtx,
        hip: CGPoint,
        knee: CGPoint,
        ankle: CGPoint,
        toeDir: CGFloat,
        isBack: Bool
    ) {
        let thighHi: UInt32   = isBack ? 0x2692BF : 0x5EE4FF
        let thighMid: UInt32  = isBack ? 0x13638A : 0x26B5E8
        let thighDark: UInt32 = isBack ? 0x09334B : 0x0E5C85
        let hPeak: CGFloat    = isBack ? 0.66 : 0.84

        // Upper leg (thigh) + Lower leg (calf)
        drawTaperedLimb(b, from: hip, to: knee, startRadius: 11.5, endRadius: 9.0, baseHex: thighMid, hiHex: thighHi, darkHex: thighDark, heightBase: 0.35, heightPeak: hPeak)
        drawTaperedLimb(b, from: knee, to: ankle, startRadius: 8.8, endRadius: 6.8, baseHex: thighMid, hiHex: thighHi, darkHex: thighDark, heightBase: 0.32, heightPeak: hPeak)

        // Articulated dark tactical knee guard
        let kpRect = CGRect(x: knee.x - 8, y: knee.y - 7, width: 16, height: 14)
        b.radialSphere(b.alb, rect: kpRect, hi: b.rgba(0x4E5C73), mid: b.rgba(0x283245), dark: b.rgba(0x141824))
        b.heightDome(kpRect, peak: hPeak + 0.08, base: 0.40)

        // Multi-part heavy treaded work boot (shaft, vamp, thick tread sole)
        let dir = toeDir >= 0 ? 1.0 : -1.0
        let bootPath = CGMutablePath()
        let ax = ankle.x
        let ay = ankle.y - 4
        bootPath.move(to: CGPoint(x: ax - 8 * dir, y: ay))
        bootPath.addLine(to: CGPoint(x: ax + 9 * dir, y: ay))
        bootPath.addQuadCurve(to: CGPoint(x: ax + 24 * dir, y: ay + 13), control: CGPoint(x: ax + 18 * dir, y: ay + 4))
        bootPath.addLine(to: CGPoint(x: ax + 24 * dir, y: ay + 19))
        bootPath.addLine(to: CGPoint(x: ax - 10 * dir, y: ay + 19))
        bootPath.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(bootPath)
        b.alb.clip()
        b.linearGrad(
            b.alb,
            rect: CGRect(x: min(ax - 12, ax + 26 * dir), y: ay, width: 38, height: 22),
            topHex: isBack ? 0x4A3A30 : 0x6E5240,
            bottomHex: isBack ? 0x1D1612 : 0x2B1E17
        )
        // Dark rugged boot sole
        b.alb.setFillColor(b.rgba(0x161922))
        b.alb.fill(CGRect(x: ax - 28, y: ay + 14, width: 58, height: 6))
        b.alb.restoreGState()
        b.alb.addPath(bootPath)
        b.alb.setStrokeColor(b.rgba(0x101218, 0.9))
        b.alb.setLineWidth(2.4)
        b.alb.strokePath()

        b.h.saveGState()
        b.h.addPath(bootPath)
        b.h.setFillColor(b.grayCol(hPeak))
        b.h.fillPath()
        b.h.restoreGState()
    }

    private static func drawJointedArm(
        _ b: BrushCtx,
        shoulder: CGPoint,
        elbow: CGPoint,
        hand: CGPoint,
        isBack: Bool
    ) {
        let sleeveHi: UInt32   = isBack ? 0xD92B3A : 0xFF6B78
        let sleeveMid: UInt32  = isBack ? 0xA81624 : 0xE62238
        let sleeveDark: UInt32 = isBack ? 0x5C0811 : 0x820D1B
        let skinHi: UInt32     = isBack ? 0xDEA782 : 0xFFE3C8
        let skinMid: UInt32    = isBack ? 0xB87E5B : 0xE2A67E
        let skinDark: UInt32   = isBack ? 0x7A4E34 : 0x996242
        let hPeak: CGFloat     = isBack ? 0.64 : 0.88

        // Upper arm (rolled red jacket sleeve)
        drawTaperedLimb(b, from: shoulder, to: elbow, startRadius: 8.6, endRadius: 7.2, baseHex: sleeveMid, hiHex: sleeveHi, darkHex: sleeveDark, heightBase: 0.35, heightPeak: hPeak)
        // Forearm (natural skin)
        drawTaperedLimb(b, from: elbow, to: hand, startRadius: 6.4, endRadius: 5.2, baseHex: skinMid, hiHex: skinHi, darkHex: skinDark, heightBase: 0.34, heightPeak: hPeak)

        // Work glove gripping handle/shaft
        let gloveRect = CGRect(x: hand.x - 6.5, y: hand.y - 6.5, width: 13, height: 13)
        b.radialSphere(b.alb, rect: gloveRect, hi: b.rgba(0x5B6A82), mid: b.rgba(0x2F394A), dark: b.rgba(0x161B24))
        b.heightDome(gloveRect, peak: hPeak + 0.05, base: 0.45)
    }

    private static func drawShovel(
        _ b: BrushCtx,
        gripStart: CGPoint,
        bladeTip: CGPoint,
        emissiveBladeHex: UInt32?
    ) {
        let dx = bladeTip.x - gripStart.x
        let dy = bladeTip.y - gripStart.y
        let len = max(1.0, hypot(dx, dy))
        let ux = dx / len
        let uy = dy / len
        let nx = -uy
        let ny = ux

        let collarPos = CGPoint(x: bladeTip.x - ux * 36.0, y: bladeTip.y - uy * 36.0)

        // Shaft shadow + composite dark-steel rod + metallic highlight
        b.alb.setLineCap(.round)
        b.alb.setLineWidth(10)
        b.alb.setStrokeColor(b.rgba(0x161D29))
        b.alb.move(to: gripStart)
        b.alb.addLine(to: collarPos)
        b.alb.strokePath()
        b.alb.setLineWidth(5)
        b.alb.setStrokeColor(b.rgba(0xA4B8D4, 0.85))
        b.alb.move(to: CGPoint(x: gripStart.x + nx * 1.5, y: gripStart.y + ny * 1.5))
        b.alb.addLine(to: CGPoint(x: collarPos.x + nx * 1.5, y: collarPos.y + ny * 1.5))
        b.alb.strokePath()

        b.h.setLineCap(.round)
        b.h.setLineWidth(9)
        b.h.setStrokeColor(b.grayCol(0.86))
        b.h.move(to: gripStart)
        b.h.addLine(to: collarPos)
        b.h.strokePath()

        // Top T/D-grip handle
        b.alb.setLineWidth(7)
        b.alb.setStrokeColor(b.rgba(0xFFE04B))
        b.alb.move(to: CGPoint(x: gripStart.x - nx * 9, y: gripStart.y - ny * 9))
        b.alb.addLine(to: CGPoint(x: gripStart.x + nx * 9, y: gripStart.y + ny * 9))
        b.alb.strokePath()

        // Broad Beveled Cyan-Steel Shovel Blade (pointed spade profile)
        let shoulderL = CGPoint(x: collarPos.x + nx * 15, y: collarPos.y + ny * 15)
        let shoulderR = CGPoint(x: collarPos.x - nx * 15, y: collarPos.y - ny * 15)
        let midL = CGPoint(x: collarPos.x + ux * 18 + nx * 13, y: collarPos.y + uy * 18 + ny * 13)
        let midR = CGPoint(x: collarPos.x + ux * 18 - nx * 13, y: collarPos.y + uy * 18 - ny * 13)

        let bladePath = CGMutablePath()
        bladePath.move(to: collarPos)
        bladePath.addLine(to: shoulderL)
        bladePath.addLine(to: midL)
        bladePath.addQuadCurve(to: bladeTip, control: CGPoint(x: bladeTip.x - ux * 5 + nx * 6, y: bladeTip.y - uy * 5 + ny * 6))
        bladePath.addQuadCurve(to: midR, control: CGPoint(x: bladeTip.x - ux * 5 - nx * 6, y: bladeTip.y - uy * 5 - ny * 6))
        bladePath.addLine(to: shoulderR)
        bladePath.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(bladePath)
        b.alb.clip()
        let bCols = [b.rgba(0xE8FCFF), b.rgba(0x45D6FF), b.rgba(0x0E5280)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: bCols, locations: [0.0, 0.45, 1.0]) {
            b.alb.drawLinearGradient(g, start: shoulderL, end: shoulderR, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Center bevel ridge
        b.alb.setLineWidth(3)
        b.alb.setStrokeColor(b.rgba(0xFFFFFF, 0.78))
        b.alb.move(to: collarPos)
        b.alb.addLine(to: bladeTip)
        b.alb.strokePath()
        b.alb.restoreGState()

        b.alb.addPath(bladePath)
        b.alb.setStrokeColor(b.rgba(0x132638))
        b.alb.setLineWidth(2.6)
        b.alb.strokePath()

        b.h.saveGState()
        b.h.addPath(bladePath)
        b.h.setFillColor(b.grayCol(0.94))
        b.h.fillPath()
        b.h.restoreGState()

        // High metallic shininess on spade blade + optional plasma-cut glow edge during active dig/fill
        b.em.saveGState()
        b.em.addPath(bladePath)
        if let glowHex = emissiveBladeHex {
            b.setEmissive(glowHex, intensity: 0.92, shininess: 0.98)
            b.em.fillPath()
        } else {
            b.setEmissive(0x6BEFFF, intensity: 0.14, shininess: 0.96)
            b.em.fillPath()
        }
        b.em.restoreGState()
    }

    private static func drawHumanHead(
        _ b: BrushCtx,
        center: CGPoint,
        scale s: CGFloat,
        tiltRad: CGFloat,
        lookDown: Bool
    ) {
        b.alb.saveGState()
        b.h.saveGState()
        b.alb.translateBy(x: center.x, y: center.y)
        b.alb.rotate(by: tiltRad)
        b.h.translateBy(x: center.x, y: center.y)
        b.h.rotate(by: tiltRad)

        // Neck
        let neckRect = CGRect(x: -7 * s, y: 14 * s, width: 14 * s, height: 14 * s)
        b.linearGrad(b.alb, rect: neckRect, topHex: 0xC4845E, bottomHex: 0xE2A67E)

        // Sculpted Human Head / Jawline Silhouette (facing right)
        let headRect = CGRect(x: -17 * s, y: -18 * s, width: 34 * s, height: 38 * s)
        let jawPath = CGMutablePath()
        jawPath.move(to: CGPoint(x: -14 * s, y: -12 * s))
        jawPath.addQuadCurve(to: CGPoint(x: 15 * s, y: -12 * s), control: CGPoint(x: 0, y: -22 * s))
        jawPath.addLine(to: CGPoint(x: 17 * s, y: -2 * s))
        jawPath.addLine(to: CGPoint(x: 20 * s, y: 3 * s))   // Nose bridge & tip
        jawPath.addLine(to: CGPoint(x: 16 * s, y: 6 * s))
        jawPath.addQuadCurve(to: CGPoint(x: 12 * s, y: 17 * s), control: CGPoint(x: 17 * s, y: 14 * s)) // Chin
        jawPath.addQuadCurve(to: CGPoint(x: -12 * s, y: 12 * s), control: CGPoint(x: -2 * s, y: 18 * s))
        jawPath.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(jawPath)
        b.alb.clip()
        let skinCols = [b.rgba(0xFFE3CB), b.rgba(0xE0A27A), b.rgba(0x965B3B)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: skinCols, locations: [0.0, 0.52, 1.0]) {
            b.alb.drawRadialGradient(
                g,
                startCenter: CGPoint(x: 6 * s, y: -5 * s),
                startRadius: 2 * s,
                endCenter: CGPoint(x: 0, y: 0),
                endRadius: 26 * s,
                options: [.drawsAfterEndLocation]
            )
        }
        b.alb.restoreGState()
        b.alb.addPath(jawPath)
        b.alb.setStrokeColor(b.rgba(0x3B2316, 0.72))
        b.alb.setLineWidth(1.8 * s)
        b.alb.strokePath()

        b.heightDome(headRect, peak: 0.90, base: 0.42)

        // Ear & Sideburn detail
        let earRect = CGRect(x: -10 * s, y: -2 * s, width: 7 * s, height: 10 * s)
        b.radialSphere(b.alb, rect: earRect, hi: b.rgba(0xF5C29B), mid: b.rgba(0xC98862), dark: b.rgba(0x7D4A2E))

        // Crisp expressive eye + eyebrow
        let eyeY: CGFloat = lookDown ? -1.5 * s : -4.0 * s
        b.alb.setFillColor(b.rgba(0xFFFFFF))
        b.alb.fillEllipse(in: CGRect(x: 6 * s, y: eyeY, width: 7.5 * s, height: 5.5 * s))
        b.alb.setFillColor(b.rgba(0x162438))
        b.alb.fillEllipse(in: CGRect(x: 9.2 * s, y: eyeY + 0.8 * s, width: 3.6 * s, height: 4.0 * s))
        b.alb.setStrokeColor(b.rgba(0x2B1D1B))
        b.alb.setLineWidth(2.2 * s)
        b.alb.move(to: CGPoint(x: 5 * s, y: eyeY - 2.5 * s))
        b.alb.addLine(to: CGPoint(x: 14 * s, y: eyeY - 2.0 * s))
        b.alb.strokePath()

        // Mouth / Jaw determination line
        b.alb.setStrokeColor(b.rgba(0x7A402A, 0.85))
        b.alb.setLineWidth(1.6 * s)
        b.alb.move(to: CGPoint(x: 9 * s, y: 11 * s))
        b.alb.addLine(to: CGPoint(x: 15 * s, y: 11 * s))
        b.alb.strokePath()

        // Layered Swept Dark Hair (classic dark cropped coiffure with clean highlights)
        let hairPath = CGMutablePath()
        hairPath.move(to: CGPoint(x: -18 * s, y: 6 * s))
        hairPath.addQuadCurve(to: CGPoint(x: -17 * s, y: -15 * s), control: CGPoint(x: -22 * s, y: -6 * s))
        hairPath.addQuadCurve(to: CGPoint(x: 4 * s, y: -23 * s), control: CGPoint(x: -8 * s, y: -24 * s))
        hairPath.addQuadCurve(to: CGPoint(x: 18 * s, y: -14 * s), control: CGPoint(x: 15 * s, y: -22 * s))
        hairPath.addQuadCurve(to: CGPoint(x: 4 * s, y: -10 * s), control: CGPoint(x: 11 * s, y: -11 * s))
        hairPath.addQuadCurve(to: CGPoint(x: -9 * s, y: -1 * s), control: CGPoint(x: -3 * s, y: -8 * s))
        hairPath.addLine(to: CGPoint(x: -12 * s, y: 8 * s))
        hairPath.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(hairPath)
        b.alb.clip()
        b.linearGrad(b.alb, rect: CGRect(x: -22 * s, y: -24 * s, width: 42 * s, height: 34 * s), topHex: 0x4A3A40, bottomHex: 0x161114)
        b.alb.setStrokeColor(b.rgba(0x75646B, 0.65))
        b.alb.setLineWidth(2.4 * s)
        b.alb.move(to: CGPoint(x: -10 * s, y: -17 * s))
        b.alb.addQuadCurve(to: CGPoint(x: 11 * s, y: -16 * s), control: CGPoint(x: 0, y: -21 * s))
        b.alb.strokePath()
        b.alb.restoreGState()

        b.h.saveGState()
        b.h.addPath(hairPath)
        b.h.setFillColor(b.grayCol(0.92))
        b.h.fillPath()
        b.h.restoreGState()

        b.h.restoreGState()
        b.alb.restoreGState()
    }

    private static func drawExplorer(_ b: BrushCtx, pose: ExplorerPose) {
        // Proportioned across y = 14 (top of hair) .. y = 246 (boot soles), centered x = 124
        var torsoCenter = CGPoint(x: 120, y: 118)
        var torsoTilt: CGFloat = 0.04
        var headCenter = CGPoint(x: 126, y: 50)
        var lookDown = false
        var isClimb = false

        var bHip = CGPoint(x: 112, y: 152)
        var bKnee = CGPoint(x: 102, y: 192)
        var bAnkle = CGPoint(x: 96, y: 226)
        var fHip = CGPoint(x: 128, y: 152)
        var fKnee = CGPoint(x: 138, y: 192)
        var fAnkle = CGPoint(x: 138, y: 226)

        var bShoulder = CGPoint(x: 112, y: 94)
        var bElbow = CGPoint(x: 126, y: 122)
        var bHand = CGPoint(x: 152, y: 112)
        var fShoulder = CGPoint(x: 128, y: 94)
        var fElbow = CGPoint(x: 136, y: 128)
        var fHand = CGPoint(x: 158, y: 130)

        var shovelGrip = CGPoint(x: 154, y: 84)
        var shovelTip = CGPoint(x: 162, y: 184)
        var glowHex: UInt32? = nil

        switch pose {
        case .idle:
            // Classic Space Panic alert stance holding upright cyan-steel shovel ready at his side
            shovelGrip = CGPoint(x: 158, y: 54)
            shovelTip = CGPoint(x: 158, y: 170)
            bHand = CGPoint(x: 158, y: 74)
            fHand = CGPoint(x: 158, y: 118)

        case let .run(frame):
            torsoTilt = 0.14
            torsoCenter = CGPoint(x: 122, y: 120)
            headCenter = CGPoint(x: 131, y: 52)
            // True 4-phase running cycle with bent knees & ankle extension
            switch frame % 4 {
            case 0:
                bHip = CGPoint(x: 112, y: 152); bKnee = CGPoint(x: 92, y: 190);  bAnkle = CGPoint(x: 68, y: 224)
                fHip = CGPoint(x: 128, y: 152); fKnee = CGPoint(x: 156, y: 184); fAnkle = CGPoint(x: 174, y: 220)
                shovelGrip = CGPoint(x: 164, y: 52); shovelTip = CGPoint(x: 170, y: 166)
                bHand = CGPoint(x: 164, y: 72); fHand = CGPoint(x: 168, y: 118)
            case 1:
                bHip = CGPoint(x: 114, y: 152); bKnee = CGPoint(x: 108, y: 192); bAnkle = CGPoint(x: 96, y: 226)
                fHip = CGPoint(x: 128, y: 152); fKnee = CGPoint(x: 146, y: 184); fAnkle = CGPoint(x: 134, y: 214)
                shovelGrip = CGPoint(x: 160, y: 56); shovelTip = CGPoint(x: 164, y: 170)
                bHand = CGPoint(x: 160, y: 76); fHand = CGPoint(x: 162, y: 122)
            case 2:
                bHip = CGPoint(x: 114, y: 152); bKnee = CGPoint(x: 154, y: 184); bAnkle = CGPoint(x: 172, y: 222)
                fHip = CGPoint(x: 126, y: 152); fKnee = CGPoint(x: 94, y: 190);  fAnkle = CGPoint(x: 70, y: 224)
                shovelGrip = CGPoint(x: 156, y: 52); shovelTip = CGPoint(x: 162, y: 166)
                bHand = CGPoint(x: 156, y: 72); fHand = CGPoint(x: 160, y: 118)
            default:
                bHip = CGPoint(x: 114, y: 152); bKnee = CGPoint(x: 144, y: 184); bAnkle = CGPoint(x: 134, y: 214)
                fHip = CGPoint(x: 126, y: 152); fKnee = CGPoint(x: 108, y: 192); fAnkle = CGPoint(x: 98, y: 226)
                shovelGrip = CGPoint(x: 160, y: 56); shovelTip = CGPoint(x: 164, y: 170)
                bHand = CGPoint(x: 160, y: 76); fHand = CGPoint(x: 162, y: 122)
            }
            bElbow = CGPoint(x: (bShoulder.x + bHand.x) * 0.5 - 6, y: (bShoulder.y + bHand.y) * 0.5 + 10)
            fElbow = CGPoint(x: (fShoulder.x + fHand.x) * 0.5 - 8, y: (fShoulder.y + fHand.y) * 0.5 + 12)

        case let .climb(frame):
            isClimb = true
            let alt = frame == 0
            torsoCenter = CGPoint(x: 128, y: 118)
            torsoTilt = 0.0
            bHip = CGPoint(x: 110, y: 152); fHip = CGPoint(x: 146, y: 152)
            bKnee = CGPoint(x: 96, y: alt ? 174 : 194); bAnkle = CGPoint(x: 102, y: alt ? 204 : 228)
            fKnee = CGPoint(x: 160, y: alt ? 194 : 174); fAnkle = CGPoint(x: 154, y: alt ? 228 : 204)
            bShoulder = CGPoint(x: 102, y: 90); fShoulder = CGPoint(x: 154, y: 90)
            bElbow = CGPoint(x: 78, y: alt ? 68 : 94); bHand = CGPoint(x: 84, y: alt ? 44 : 84)
            fElbow = CGPoint(x: 178, y: alt ? 94 : 68); fHand = CGPoint(x: 172, y: alt ? 84 : 44)
            shovelGrip = CGPoint(x: 90, y: 52); shovelTip = CGPoint(x: 166, y: 172)

        case let .dig(frame):
            lookDown = true
            torsoTilt = frame == 0 ? 0.20 : 0.32
            torsoCenter = CGPoint(x: frame == 0 ? 114 : 120, y: frame == 0 ? 122 : 128)
            headCenter = CGPoint(x: torsoCenter.x + 16, y: torsoCenter.y - 64)
            bHip = CGPoint(x: torsoCenter.x - 10, y: 156); bKnee = CGPoint(x: 92, y: 192);  bAnkle = CGPoint(x: 80, y: 226)
            fHip = CGPoint(x: torsoCenter.x + 12, y: 156); fKnee = CGPoint(x: 150, y: 190); fAnkle = CGPoint(x: 146, y: 226)
            bShoulder = CGPoint(x: torsoCenter.x + 2, y: torsoCenter.y - 24)
            fShoulder = CGPoint(x: torsoCenter.x + 14, y: torsoCenter.y - 22)
            if frame == 0 {
                shovelGrip = CGPoint(x: 132, y: 74); shovelTip = CGPoint(x: 186, y: 198)
                bHand = CGPoint(x: 136, y: 84); fHand = CGPoint(x: 154, y: 122)
            } else {
                shovelGrip = CGPoint(x: 144, y: 92); shovelTip = CGPoint(x: 198, y: 238)
                bHand = CGPoint(x: 146, y: 98); fHand = CGPoint(x: 166, y: 144)
            }
            bElbow = CGPoint(x: 112, y: 106)
            fElbow = CGPoint(x: 136, y: 128)
            glowHex = 0x38F6FF

        case let .fill(frame):
            lookDown = true
            torsoTilt = frame == 0 ? 0.16 : 0.28
            torsoCenter = CGPoint(x: 116, y: 122)
            headCenter = CGPoint(x: torsoCenter.x + 14, y: torsoCenter.y - 64)
            bHip = CGPoint(x: 104, y: 156); bKnee = CGPoint(x: 88, y: 192);  bAnkle = CGPoint(x: 78, y: 226)
            fHip = CGPoint(x: 128, y: 156); fKnee = CGPoint(x: 148, y: 190); fAnkle = CGPoint(x: 146, y: 226)
            bShoulder = CGPoint(x: torsoCenter.x, y: torsoCenter.y - 24)
            fShoulder = CGPoint(x: torsoCenter.x + 12, y: torsoCenter.y - 22)
            if frame == 0 {
                shovelGrip = CGPoint(x: 124, y: 94); shovelTip = CGPoint(x: 204, y: 188)
                bHand = CGPoint(x: 132, y: 102); fHand = CGPoint(x: 160, y: 136)
            } else {
                shovelGrip = CGPoint(x: 136, y: 106); shovelTip = CGPoint(x: 224, y: 226)
                bHand = CGPoint(x: 142, y: 114); fHand = CGPoint(x: 174, y: 154)
            }
            bElbow = CGPoint(x: 110, y: 112)
            fElbow = CGPoint(x: 134, y: 134)
            glowHex = 0xFFE64B
        }

        // Far leg + far arm (unless climbing rear view)
        drawJointedLeg(b, hip: bHip, knee: bKnee, ankle: bAnkle, toeDir: isClimb ? -1 : 1, isBack: true)
        if !isClimb {
            drawJointedArm(b, shoulder: bShoulder, elbow: bElbow, hand: bHand, isBack: true)
        } else {
            // Shovel strapped across back while climbing
            drawShovel(b, gripStart: shovelGrip, bladeTip: shovelTip, emissiveBladeHex: nil)
        }

        // Front leg
        drawJointedLeg(b, hip: fHip, knee: fKnee, ankle: fAnkle, toeDir: 1, isBack: false)

        // Tailored Crimson Work Jacket Torso + Dark Utility Belt
        b.alb.saveGState()
        b.h.saveGState()
        b.alb.translateBy(x: torsoCenter.x, y: torsoCenter.y)
        b.alb.rotate(by: torsoTilt)
        b.h.translateBy(x: torsoCenter.x, y: torsoCenter.y)
        b.h.rotate(by: torsoTilt)

        let jacketW: CGFloat = isClimb ? 54 : 44
        let jacketH: CGFloat = 68
        let jacketRect = CGRect(x: -jacketW * 0.5, y: -34, width: jacketW, height: jacketH)
        let jacketPath = CGPath(roundedRect: jacketRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        b.alb.saveGState()
        b.alb.addPath(jacketPath)
        b.alb.clip()
        b.linearGrad(b.alb, rect: jacketRect, topHex: 0xFF4F5E, bottomHex: 0x991220)
        // Fabric collar & chest pocket seam
        b.alb.setFillColor(b.rgba(0x700B16, 0.72))
        b.alb.fill(CGRect(x: -10, y: -34, width: 22, height: 11))
        if !isClimb {
            b.alb.setStrokeColor(b.rgba(0x520710, 0.75))
            b.alb.setLineWidth(2.6)
            b.alb.stroke(CGRect(x: 2, y: -14, width: 14, height: 16))
        }
        b.alb.restoreGState()
        b.alb.addPath(jacketPath)
        b.alb.setStrokeColor(b.rgba(0x2B040A, 0.85))
        b.alb.setLineWidth(2.8)
        b.alb.strokePath()

        // Leather utility belt + brass buckle
        let beltRect = CGRect(x: -jacketW * 0.5 - 1, y: 21, width: jacketW + 2, height: 11)
        b.linearGrad(b.alb, rect: beltRect, topHex: 0x3D4657, bottomHex: 0x161B24)
        if !isClimb {
            b.alb.setFillColor(b.rgba(0xFFE04B))
            b.alb.fill(CGRect(x: 4, y: 23, width: 11, height: 7))
        }

        b.h.setFillColor(b.grayCol(0.84))
        b.h.fill(jacketRect)
        b.h.restoreGState()
        b.alb.restoreGState()

        // Head
        if isClimb {
            // Back of head with dark hair + collar
            let backHead = CGRect(x: 106, y: 26, width: 44, height: 48)
            b.radialSphere(b.alb, rect: backHead, hi: b.rgba(0x4D3C42), mid: b.rgba(0x241B1F), dark: b.rgba(0x100B0E))
            b.heightDome(backHead, peak: 0.90, base: 0.40)
            drawJointedArm(b, shoulder: bShoulder, elbow: bElbow, hand: bHand, isBack: false)
            drawJointedArm(b, shoulder: fShoulder, elbow: fElbow, hand: fHand, isBack: false)
        } else {
            drawHumanHead(b, center: headCenter, scale: 1.0, tiltRad: torsoTilt * 0.55, lookDown: lookDown)
            // Shovel in foreground hands, then front arm over shaft
            drawShovel(b, gripStart: shovelGrip, bladeTip: shovelTip, emissiveBladeHex: glowHex)
            drawJointedArm(b, shoulder: fShoulder, elbow: fElbow, hand: fHand, isBack: false)
        }
    }

    // MARK: - Squat Horned Monster Painting (Classic Space Panic Silhouette Reimagined)

    private enum MonsterStyle {
        case red, green, blue
    }

    private enum MonsterPose {
        case walk0, walk1, trapped, falling
    }

    private static func drawCurvedHorn(_ b: BrushCtx, base: CGPoint, tip: CGPoint, ctrl: CGPoint, width: CGFloat, hexHi: UInt32, hexMid: UInt32, hexDark: UInt32, glow: Bool) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: base.x - width * 0.55, y: base.y))
        p.addQuadCurve(to: tip, control: CGPoint(x: ctrl.x - width * 0.3, y: ctrl.y))
        p.addQuadCurve(to: CGPoint(x: base.x + width * 0.55, y: base.y), control: CGPoint(x: ctrl.x + width * 0.45, y: ctrl.y + width * 0.35))
        p.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(p)
        b.alb.clip()
        b.linearGrad(b.alb, rect: CGRect(x: min(base.x, tip.x) - 24, y: min(base.y, tip.y) - 10, width: abs(tip.x - base.x) + 48, height: abs(tip.y - base.y) + 28), topHex: hexHi, bottomHex: hexDark)
        b.alb.restoreGState()
        b.alb.addPath(p)
        b.alb.setStrokeColor(b.rgba(0x140A12, 0.85))
        b.alb.setLineWidth(3)
        b.alb.strokePath()

        b.h.saveGState()
        b.h.addPath(p)
        b.h.setFillColor(b.grayCol(0.86))
        b.h.fillPath()
        b.h.restoreGState()

        if glow {
            b.setEmissive(hexMid, intensity: 0.52, shininess: 0.92)
            b.em.fillEllipse(in: CGRect(x: tip.x - 10, y: tip.y - 10, width: 20, height: 20))
        }
    }

    private static func drawMonster(_ b: BrushCtx, style: MonsterStyle, pose: MonsterPose) {
        let hiHex: UInt32
        let midHex: UInt32
        let darkHex: UInt32
        let hornHi: UInt32
        let hornMid: UInt32
        let hornDark: UInt32
        let eyeHex: UInt32

        switch style {
        case .red:
            hiHex = 0xFF5C6C; midHex = 0xCC142C; darkHex = 0x4E0410
            hornHi = 0xFFF380; hornMid = 0xFFD026; hornDark = 0x995B00
            eyeHex = 0xFFF6C2
        case .green:
            hiHex = 0x5EFF94; midHex = 0x14A84B; darkHex = 0x053D19
            hornHi = 0xFF96FA; hornMid = 0xFF3BF0; hornDark = 0x6E0A68
            eyeHex = 0xEAFF66
        case .blue:
            hiHex = 0x5CD2FF; midHex = 0x1A5BE6; darkHex = 0x0B1554
            hornHi = 0xFFF380; hornMid = 0xFFD026; hornDark = 0x8F5600
            eyeHex = 0xFFEE70
        }

        let isTrapped: Bool
        let isFalling: Bool
        let stepOffset: CGFloat
        switch pose {
        case .walk0: isTrapped = false; isFalling = false; stepOffset = -12
        case .walk1: isTrapped = false; isFalling = false; stepOffset = 12
        case .trapped: isTrapped = true; isFalling = false; stepOffset = 0
        case .falling: isTrapped = false; isFalling = true; stepOffset = 0
        }

        // Wide squat arched carapace (NOT a sphere!): ~1.48:1 aspect ratio
        let carapaceTop: CGFloat = isTrapped ? 78 : 74
        let carapaceBot: CGFloat = isTrapped ? 202 : 204
        let carapaceLeft: CGFloat = isTrapped ? 30 : 22
        let carapaceRight: CGFloat = isTrapped ? 226 : 234
        let carapaceW = carapaceRight - carapaceLeft

        // Sweeping Horns perched directly above the brows (matching classic arcade silhouette)
        switch style {
        case .red:
            // Classic outward-sweeping curved golden horns
            drawCurvedHorn(b, base: CGPoint(x: 92, y: carapaceTop + 16), tip: CGPoint(x: 34, y: carapaceTop - 30), ctrl: CGPoint(x: 78, y: carapaceTop - 22), width: 20, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
            drawCurvedHorn(b, base: CGPoint(x: 164, y: carapaceTop + 16), tip: CGPoint(x: 222, y: carapaceTop - 30), ctrl: CGPoint(x: 178, y: carapaceTop - 22), width: 20, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
        case .green:
            // Thick aggressive curved magenta bull horns + center dorsal spike
            drawCurvedHorn(b, base: CGPoint(x: 88, y: carapaceTop + 18), tip: CGPoint(x: 26, y: carapaceTop - 38), ctrl: CGPoint(x: 64, y: carapaceTop - 16), width: 26, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
            drawCurvedHorn(b, base: CGPoint(x: 168, y: carapaceTop + 18), tip: CGPoint(x: 230, y: carapaceTop - 38), ctrl: CGPoint(x: 192, y: carapaceTop - 16), width: 26, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
            drawCurvedHorn(b, base: CGPoint(x: 128, y: carapaceTop + 12), tip: CGPoint(x: 128, y: carapaceTop - 28), ctrl: CGPoint(x: 124, y: carapaceTop - 8), width: 16, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: false)
        case .blue:
            // Triple apex sweeping energy crest
            drawCurvedHorn(b, base: CGPoint(x: 84, y: carapaceTop + 18), tip: CGPoint(x: 36, y: carapaceTop - 34), ctrl: CGPoint(x: 68, y: carapaceTop - 18), width: 20, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
            drawCurvedHorn(b, base: CGPoint(x: 128, y: carapaceTop + 10), tip: CGPoint(x: 128, y: carapaceTop - 44), ctrl: CGPoint(x: 126, y: carapaceTop - 18), width: 22, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
            drawCurvedHorn(b, base: CGPoint(x: 172, y: carapaceTop + 18), tip: CGPoint(x: 220, y: carapaceTop - 34), ctrl: CGPoint(x: 188, y: carapaceTop - 18), width: 20, hexHi: hornHi, hexMid: hornMid, hexDark: hornDark, glow: true)
        }

        // Wide-set short tucked scuttling crab legs (NOT long sphere legs)
        if !isTrapped {
            let lx0: CGFloat = isFalling ? 44 : 58 + stepOffset * 0.5
            let rx0: CGFloat = isFalling ? 212 : 198 - stepOffset * 0.5
            let lFootY: CGFloat = isFalling ? 222 : (234 - max(0, stepOffset) * 0.6)
            let rFootY: CGFloat = isFalling ? 222 : (234 - max(0, -stepOffset) * 0.6)
            // 2 outer crab legs + 2 inner feet tucked under scalloped shell skirt
            drawTaperedLimb(b, from: CGPoint(x: 78, y: 184), to: CGPoint(x: lx0, y: lFootY), startRadius: 14, endRadius: 9, baseHex: midHex, hiHex: hiHex, darkHex: darkHex, heightBase: 0.35, heightPeak: 0.72)
            drawTaperedLimb(b, from: CGPoint(x: 178, y: 184), to: CGPoint(x: rx0, y: rFootY), startRadius: 14, endRadius: 9, baseHex: midHex, hiHex: hiHex, darkHex: darkHex, heightBase: 0.35, heightPeak: 0.72)
            drawTaperedLimb(b, from: CGPoint(x: 108, y: 190), to: CGPoint(x: 102 - stepOffset * 0.4, y: rFootY), startRadius: 11, endRadius: 8, baseHex: darkHex, hiHex: midHex, darkHex: darkHex, heightBase: 0.32, heightPeak: 0.64)
            drawTaperedLimb(b, from: CGPoint(x: 148, y: 190), to: CGPoint(x: 154 + stepOffset * 0.4, y: lFootY), startRadius: 11, endRadius: 8, baseHex: darkHex, hiHex: midHex, darkHex: darkHex, heightBase: 0.32, heightPeak: 0.64)
        } else {
            // Trapped: frantic stubby claws gripping left & right rim of the broken girder
            drawTaperedLimb(b, from: CGPoint(x: 42, y: 148), to: CGPoint(x: 14, y: 120), startRadius: 11, endRadius: 7, baseHex: midHex, hiHex: hiHex, darkHex: darkHex, heightBase: 0.35, heightPeak: 0.75)
            drawTaperedLimb(b, from: CGPoint(x: 214, y: 148), to: CGPoint(x: 242, y: 120), startRadius: 11, endRadius: 7, baseHex: midHex, hiHex: hiHex, darkHex: darkHex, heightBase: 0.35, heightPeak: 0.75)
        }

        // Build Wide Squat Scalloped Carapace Silhouette (Flat-bottom arched Space Panic bug shape)
        let shell = CGMutablePath()
        let scallopBottom = carapaceBot - 8
        shell.move(to: CGPoint(x: carapaceLeft, y: scallopBottom))
        // Left cheek -> broad flat-ish arched crown -> right cheek
        shell.addQuadCurve(
            to: CGPoint(x: 128, y: carapaceTop),
            control: CGPoint(x: carapaceLeft - 4, y: carapaceTop + 10)
        )
        shell.addQuadCurve(
            to: CGPoint(x: carapaceRight, y: scallopBottom),
            control: CGPoint(x: carapaceRight + 4, y: carapaceTop + 10)
        )
        // 3 distinctive scalloped armored arches along the lower skirt
        let wStep = carapaceW / 3.0
        for sIdx in stride(from: 2, through: 0, by: -1) {
            let rx1 = carapaceLeft + CGFloat(sIdx) * wStep
            let rx0 = rx1 + wStep
            shell.addQuadCurve(
                to: CGPoint(x: rx1, y: scallopBottom),
                control: CGPoint(x: (rx0 + rx1) * 0.5, y: scallopBottom + 22)
            )
        }
        shell.closeSubpath()

        b.alb.saveGState()
        b.alb.addPath(shell)
        b.alb.clip()
        // Sculpted angled armor gradient (top dome highlight -> deep underside shadow)
        let sCols = [b.rgba(hiHex), b.rgba(midHex), b.rgba(darkHex)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: sCols, locations: [0.0, 0.52, 1.0]) {
            b.alb.drawLinearGradient(
                g,
                start: CGPoint(x: 128, y: carapaceTop),
                end: CGPoint(x: 128, y: carapaceBot + 8),
                options: []
            )
        }
        // Layered chitin armor plate crease arcs across carapace
        b.alb.setStrokeColor(b.rgba(darkHex, 0.75))
        b.alb.setLineWidth(4.5)
        for plateY in [carapaceTop + 26, carapaceBot - 36] {
            b.alb.move(to: CGPoint(x: carapaceLeft + 14, y: plateY + 12))
            b.alb.addQuadCurve(to: CGPoint(x: carapaceRight - 14, y: plateY + 12), control: CGPoint(x: 128, y: plateY - 12))
            b.alb.strokePath()
        }
        b.alb.restoreGState()

        b.alb.addPath(shell)
        b.alb.setStrokeColor(b.rgba(0x100814, 0.92))
        b.alb.setLineWidth(4.2)
        b.alb.strokePath()

        // Contoured flat-dome armor height map inside shell
        b.h.saveGState()
        b.h.addPath(shell)
        b.h.clip()
        let hCols = [b.grayCol(0.88), b.grayCol(0.68), b.grayCol(0.28)] as CFArray
        if let hg = CGGradient(colorsSpace: b.gray, colors: hCols, locations: [0.0, 0.55, 1.0]) {
            b.h.drawLinearGradient(hg, start: CGPoint(x: 128, y: carapaceTop), end: CGPoint(x: 128, y: carapaceBot + 10), options: [])
        }
        b.h.restoreGState()

        // Glowing dorsal bio-vents on outer shoulders
        b.setEmissive(hornMid, intensity: 0.45, shininess: 0.88)
        b.em.fillEllipse(in: CGRect(x: carapaceLeft + 18, y: carapaceTop + 34, width: 16, height: 10))
        b.em.fillEllipse(in: CGRect(x: carapaceRight - 34, y: carapaceTop + 34, width: 16, height: 10))

        // Large Expressive Predatory Eyes (high up under horns just like classic arcade screenshot)
        let eyeW: CGFloat = isTrapped ? 36 : 38
        let eyeH: CGFloat = isTrapped ? 34 : 30
        let eyeY: CGFloat = carapaceTop + 28
        for (ex, tiltDir) in [(100.0, 1.0), (156.0, -1.0)] {
            let eRect = CGRect(x: ex - eyeW * 0.5, y: eyeY, width: eyeW, height: eyeH)
            // Deep recessed eye socket
            b.alb.setFillColor(b.rgba(0x0B0814))
            b.alb.fillEllipse(in: eRect.insetBy(dx: -4, dy: -4))
            b.radialSphere(b.alb, rect: eRect, hi: b.rgba(0xFFFFFF), mid: b.rgba(eyeHex), dark: b.rgba(hornMid))

            // Heavy scowling chitin brow ridge
            if !isTrapped {
                b.alb.setStrokeColor(b.rgba(darkHex))
                b.alb.setLineWidth(8)
                b.alb.move(to: CGPoint(x: ex - 18, y: eyeY - (tiltDir > 0 ? 1 : -3)))
                b.alb.addLine(to: CGPoint(x: ex + 18, y: eyeY - (tiltDir < 0 ? 1 : -3)))
                b.alb.strokePath()
            }

            // Crisp dark pupils looking purposefully forward/inward
            let pupilRect = CGRect(x: ex - 5 + CGFloat(tiltDir) * 3, y: eyeY + 6, width: 11, height: eyeH - 12)
            b.alb.setFillColor(b.rgba(0x0C0914))
            b.alb.fillEllipse(in: pupilRect)

            // Restrained emissive eye glow with black pupil cutout so pupils stay sharp!
            b.setEmissive(eyeHex, intensity: 0.42, shininess: 0.96)
            b.em.fillEllipse(in: eRect)
            b.em.setFillColor(b.rgba(0x000000, 1.0))
            b.em.fillEllipse(in: pupilRect)
        }

        // Wide Snarling Fanged Maw tucked under eyes
        let mouthW: CGFloat = 86
        let mouthRect = CGRect(x: 128 - mouthW * 0.5, y: carapaceTop + 72, width: mouthW, height: isTrapped ? 34 : 26)
        let mPath = CGPath(roundedRect: mouthRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        b.alb.saveGState()
        b.alb.addPath(mPath)
        b.alb.setFillColor(b.rgba(0x140610))
        b.alb.fillPath()
        b.alb.addPath(mPath)
        b.alb.clip()
        b.alb.setFillColor(b.rgba(0xFFFDF0))
        for fx in stride(from: mouthRect.minX + 6, through: mouthRect.maxX - 16, by: 16) {
            b.alb.beginPath()
            b.alb.move(to: CGPoint(x: fx, y: mouthRect.minY))
            b.alb.addLine(to: CGPoint(x: fx + 6, y: mouthRect.minY + 13))
            b.alb.addLine(to: CGPoint(x: fx + 12, y: mouthRect.minY))
            b.alb.closePath()
            b.alb.fillPath()
        }
        b.alb.restoreGState()
    }
}
