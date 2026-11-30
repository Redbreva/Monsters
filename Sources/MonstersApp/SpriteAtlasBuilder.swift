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
        drawExplorerHelmet(b, center: CGPoint(x: 128, y: 132), radius: 86, facingRight: true, tiltRad: 0)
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

    // MARK: - Space Explorer Painting

    private enum ExplorerPose {
        case idle
        case run(Int)
        case climb(Int)
        case dig(Int)
        case fill(Int)
    }

    private static func drawCapsuleSegment(
        _ b: BrushCtx,
        a: CGPoint,
        c: CGPoint,
        radius: CGFloat,
        fillHex: UInt32,
        hiHex: UInt32,
        heightVal: CGFloat
    ) {
        // Outer shadow rim
        b.alb.setLineCap(.round)
        b.alb.setLineWidth(radius * 2 + 4)
        b.alb.setStrokeColor(b.rgba(0x141B29, 0.85))
        b.alb.move(to: a)
        b.alb.addLine(to: c)
        b.alb.strokePath()

        // Main suit tone
        b.alb.setLineWidth(radius * 2)
        b.alb.setStrokeColor(b.rgba(fillHex, 1.0))
        b.alb.move(to: a)
        b.alb.addLine(to: c)
        b.alb.strokePath()

        // Specular ridge
        b.alb.setLineWidth(radius * 0.85)
        b.alb.setStrokeColor(b.rgba(hiHex, 0.85))
        b.alb.move(to: CGPoint(x: a.x, y: a.y - radius * 0.25))
        b.alb.addLine(to: CGPoint(x: c.x, y: c.y - radius * 0.25))
        b.alb.strokePath()

        b.h.setLineCap(.round)
        b.h.setLineWidth(radius * 2)
        b.h.setStrokeColor(b.grayCol(heightVal))
        b.h.move(to: a)
        b.h.addLine(to: c)
        b.h.strokePath()
    }

    private static func drawExplorerHelmet(
        _ b: BrushCtx,
        center: CGPoint,
        radius r: CGFloat,
        facingRight: Bool,
        tiltRad: CGFloat
    ) {
        let dir: CGFloat = facingRight ? 1.0 : -1.0
        let hRect = CGRect(x: center.x - r, y: center.y - r * 0.94, width: r * 2, height: r * 1.88)

        // Outer helmet shell (titanium white -> cool slate)
        b.radialSphere(
            b.alb,
            rect: hRect,
            hi: b.rgba(0xFFFFFF),
            mid: b.rgba(0xD8E3F2),
            dark: b.rgba(0x495875)
        )
        b.heightDome(hRect, peak: 0.98, base: 0.34)

        // Dark collar ring
        let collar = CGRect(x: center.x - r * 0.72, y: hRect.maxY - r * 0.28, width: r * 1.44, height: r * 0.34)
        b.linearGrad(b.alb, rect: collar, topHex: 0x3D4963, bottomHex: 0x1D2536)
        b.h.setFillColor(b.grayCol(0.75))
        b.h.fill(collar)

        // Curved Glass Visor
        b.alb.saveGState()
        b.alb.translateBy(x: center.x, y: center.y)
        b.alb.rotate(by: tiltRad)
        let visorW = r * 1.18
        let visorH = r * 0.86
        let visorRect = CGRect(x: dir * r * 0.14 - visorW * 0.42, y: -visorH * 0.48, width: visorW, height: visorH)
        let visorPath = CGPath(roundedRect: visorRect, cornerWidth: visorH * 0.45, cornerHeight: visorH * 0.45, transform: nil)

        // Visor bezel
        b.alb.addPath(visorPath)
        b.alb.setLineWidth(5)
        b.alb.setStrokeColor(b.rgba(0x28354D))
        b.alb.strokePath()

        // Deep glowing sapphire glass gradient
        b.alb.saveGState()
        b.alb.addPath(visorPath)
        b.alb.clip()
        let vCols = [b.rgba(0x66FFFF), b.rgba(0x0B7FD4), b.rgba(0x041B3E)] as CFArray
        if let g = CGGradient(colorsSpace: b.rgb, colors: vCols, locations: [0.0, 0.45, 1.0]) {
            b.alb.drawRadialGradient(
                g,
                startCenter: CGPoint(x: visorRect.minX + visorW * 0.30, y: visorRect.minY + visorH * 0.25),
                startRadius: 2,
                endCenter: CGPoint(x: visorRect.midX, y: visorRect.midY),
                endRadius: visorW * 0.82,
                options: [.drawsAfterEndLocation]
            )
        }
        // Crisp curved specular sky reflection on visor
        b.alb.setFillColor(b.rgba(0xFFFFFF, 0.88))
        b.alb.fillEllipse(in: CGRect(x: visorRect.minX + visorW * 0.12, y: visorRect.minY + visorH * 0.10, width: visorW * 0.48, height: visorH * 0.22))
        b.alb.restoreGState()
        b.alb.restoreGState()

        // Visor emissive glow & high glossiness (subtle glass luminescence + sharp HUD stripe)
        b.em.saveGState()
        b.em.translateBy(x: center.x, y: center.y)
        b.em.rotate(by: tiltRad)
        b.em.addPath(visorPath)
        b.setEmissive(0x16B8D4, intensity: 0.28, shininess: 0.98)
        b.em.fillPath()
        b.setEmissive(0x70FFFF, intensity: 0.88, shininess: 0.98)
        b.em.fillEllipse(in: CGRect(x: visorRect.minX + visorW * 0.14, y: visorRect.minY + visorH * 0.12, width: visorW * 0.42, height: visorH * 0.18))
        b.em.restoreGState()
    }

    private static func drawExplorer(_ b: BrushCtx, pose: ExplorerPose) {
        // Feet align around y = 236 inside 256x256 cell, centered at x = 128
        let torsoX: CGFloat
        let torsoY: CGFloat
        let tilt: CGFloat
        let lLeg: (CGPoint, CGPoint)
        let rLeg: (CGPoint, CGPoint)
        let fArm: CGPoint
        let spadeEnd: CGPoint?
        var isClimb = false
        var flameMode = 0 // 0 none, 1 dig cutter, 2 fill weld

        switch pose {
        case .idle:
            torsoX = 128; torsoY = 132; tilt = 0
            lLeg = (CGPoint(x: 116, y: 170), CGPoint(x: 112, y: 234))
            rLeg = (CGPoint(x: 140, y: 170), CGPoint(x: 144, y: 234))
            fArm = CGPoint(x: 162, y: 158)
            spadeEnd = nil
        case let .run(frame):
            torsoX = 131; torsoY = 134; tilt = 0.09
            let stride: [(CGPoint, CGPoint)] = [
                (CGPoint(x: 92, y: 230), CGPoint(x: 162, y: 222)),
                (CGPoint(x: 114, y: 234), CGPoint(x: 142, y: 214)),
                (CGPoint(x: 162, y: 230), CGPoint(x: 94, y: 224)),
                (CGPoint(x: 140, y: 234), CGPoint(x: 116, y: 214))
            ]
            let s = stride[frame % 4]
            lLeg = (CGPoint(x: 118, y: 170), s.0)
            rLeg = (CGPoint(x: 138, y: 170), s.1)
            fArm = frame % 2 == 0 ? CGPoint(x: 166, y: 148) : CGPoint(x: 154, y: 166)
            spadeEnd = nil
        case let .climb(frame):
            isClimb = true
            torsoX = 128; torsoY = 132; tilt = 0
            let alt = frame == 0
            lLeg = (CGPoint(x: 112, y: 170), CGPoint(x: 108, y: alt ? 208 : 236))
            rLeg = (CGPoint(x: 144, y: 170), CGPoint(x: 148, y: alt ? 236 : 208))
            fArm = CGPoint(x: alt ? 168 : 92, y: 92)
            spadeEnd = nil
        case let .dig(frame):
            flameMode = 1
            torsoX = frame == 0 ? 124 : 132
            torsoY = frame == 0 ? 132 : 140
            tilt = frame == 0 ? 0.10 : 0.22
            lLeg = (CGPoint(x: 110, y: 172), CGPoint(x: 98, y: 234))
            rLeg = (CGPoint(x: 138, y: 172), CGPoint(x: 150, y: 234))
            fArm = frame == 0 ? CGPoint(x: 168, y: 150) : CGPoint(x: 174, y: 168)
            spadeEnd = frame == 0 ? CGPoint(x: 210, y: 214) : CGPoint(x: 218, y: 234)
        case let .fill(frame):
            flameMode = 2
            torsoX = 124
            torsoY = frame == 0 ? 130 : 136
            tilt = frame == 0 ? 0.08 : 0.18
            lLeg = (CGPoint(x: 110, y: 172), CGPoint(x: 100, y: 234))
            rLeg = (CGPoint(x: 138, y: 172), CGPoint(x: 150, y: 234))
            fArm = frame == 0 ? CGPoint(x: 170, y: 148) : CGPoint(x: 176, y: 160)
            spadeEnd = CGPoint(x: 218, y: frame == 0 ? 206 : 224)
        }

        // Twin Oxygen Backpack
        let packX = isClimb ? (torsoX - 24) : (torsoX - 42)
        let packW: CGFloat = isClimb ? 48 : 24
        let packRect = CGRect(x: packX, y: torsoY - 20, width: packW, height: 52)
        b.linearGrad(b.alb, rect: packRect, topHex: 0xFF4C5E, bottomHex: 0x8F1124)
        b.h.setFillColor(b.grayCol(0.70))
        b.h.fill(packRect)
        b.setEmissive(0x38F6FF, intensity: 0.70, shininess: 0.85)
        b.em.fill(CGRect(x: packRect.minX + 6, y: packRect.minY + 10, width: packW - 12, height: 8))

        // Back leg + boot
        drawCapsuleSegment(b, a: lLeg.0, c: lLeg.1, radius: 11, fillHex: 0x9AA9C2, hiHex: 0xDDE7F7, heightVal: 0.60)
        let lBoot = CGRect(x: lLeg.1.x - 14, y: lLeg.1.y - 8, width: 32, height: 18)
        b.linearGrad(b.alb, rect: lBoot, topHex: 0x52617A, bottomHex: 0x1E2638)

        // Front leg + boot
        drawCapsuleSegment(b, a: rLeg.0, c: rLeg.1, radius: 12, fillHex: 0xD2DDF0, hiHex: 0xFFFFFF, heightVal: 0.72)
        let rBoot = CGRect(x: rLeg.1.x - 14, y: rLeg.1.y - 8, width: 34, height: 18)
        b.linearGrad(b.alb, rect: rBoot, topHex: 0x627391, bottomHex: 0x242D40)

        // Armored Torso Chestplate with charcoal mechanical joints & rim definition
        let torsoRect = CGRect(x: torsoX - 26, y: torsoY - 26, width: 52, height: 66)
        let torsoPath = CGPath(roundedRect: torsoRect, cornerWidth: 16, cornerHeight: 16, transform: nil)
        b.alb.saveGState()
        b.alb.addPath(torsoPath)
        b.alb.clip()
        b.linearGrad(b.alb, rect: torsoRect, topHex: 0xEEF4FF, bottomHex: 0x677996)
        // Dark armor seam lines
        b.alb.setStrokeColor(b.rgba(0x263348, 0.85))
        b.alb.setLineWidth(3.5)
        b.alb.stroke(CGRect(x: torsoX - 20, y: torsoY - 20, width: 40, height: 34))
        b.alb.restoreGState()
        b.alb.addPath(torsoPath)
        b.alb.setStrokeColor(b.rgba(0x182130, 0.85))
        b.alb.setLineWidth(3)
        b.alb.strokePath()
        b.h.setFillColor(b.grayCol(0.84))
        b.h.fill(torsoRect)

        // Shoulder Pauldron Accent
        let pauldron = CGRect(x: torsoX - 28, y: torsoY - 24, width: 56, height: 15)
        b.linearGrad(b.alb, rect: pauldron, topHex: 0x566887, bottomHex: 0x253045)
        b.h.setFillColor(b.grayCol(0.92))
        b.h.fill(pauldron)

        // Utility Belt
        let belt = CGRect(x: torsoX - 27, y: torsoY + 24, width: 54, height: 13)
        b.linearGrad(b.alb, rect: belt, topHex: 0x4E5C75, bottomHex: 0x222A3A)
        b.alb.setFillColor(b.rgba(0xFFE04B))
        b.alb.fill(CGRect(x: torsoX - 7, y: belt.minY + 2, width: 14, height: 9))

        // Glowing Chest Life-Support Telemetry Core
        if !isClimb {
            let core = CGRect(x: torsoX + 2, y: torsoY - 10, width: 18, height: 14)
            b.alb.setFillColor(b.rgba(0x28354D))
            b.alb.fill(core.insetBy(dx: -3, dy: -3))
            b.alb.setFillColor(b.rgba(0x4CF8FF))
            b.alb.fill(core)
            b.setEmissive(0x3DF4FF, intensity: 0.95, shininess: 0.95)
            b.em.fill(core)
        }

        // Front Arm (and climbing second arm)
        if isClimb {
            let lArmHand = fArm.x > 128 ? CGPoint(x: 92, y: 122) : CGPoint(x: 168, y: 122)
            drawCapsuleSegment(b, a: CGPoint(x: torsoX - 20, y: torsoY - 12), c: lArmHand, radius: 9.5, fillHex: 0xD2DDF0, hiHex: 0xFFFFFF, heightVal: 0.72)
            drawCapsuleSegment(b, a: CGPoint(x: torsoX + 20, y: torsoY - 12), c: fArm, radius: 9.5, fillHex: 0xFFFFFF, hiHex: 0xFFFFFF, heightVal: 0.76)
        } else {
            drawCapsuleSegment(b, a: CGPoint(x: torsoX + 12, y: torsoY - 10), c: fArm, radius: 10, fillHex: 0xE6EEF9, hiHex: 0xFFFFFF, heightVal: 0.80)
        }

        // Plasma Excavation Cutter / Weld Beam
        if let tip = spadeEnd {
            let shaftStart = CGPoint(x: fArm.x - 10, y: fArm.y - 8)
            drawCapsuleSegment(b, a: shaftStart, c: tip, radius: 5.5, fillHex: 0xD9E6FA, hiHex: 0xFFFFFF, heightVal: 0.82)

            let bladeCenter = tip
            let bladeHex: UInt32 = (flameMode == 1) ? 0x38F6FF : 0xFFE64A
            let coreHex: UInt32 = 0xFFFFFF
            let bladeRect = CGRect(x: bladeCenter.x - 20, y: bladeCenter.y - 16, width: 40, height: 32)
            b.alb.saveGState()
            let gCols = [b.rgba(coreHex, 1.0), b.rgba(bladeHex, 0.95), b.rgba(bladeHex, 0.0)] as CFArray
            if let g = CGGradient(colorsSpace: b.rgb, colors: gCols, locations: [0, 0.45, 1]) {
                b.alb.drawRadialGradient(g, startCenter: bladeCenter, startRadius: 2, endCenter: bladeCenter, endRadius: 28, options: [])
            }
            b.alb.fillEllipse(in: bladeRect.insetBy(dx: 8, dy: 8))
            b.alb.restoreGState()

            b.setEmissive(bladeHex, intensity: 1.0, shininess: 0.95)
            b.em.fillEllipse(in: CGRect(x: bladeCenter.x - 18, y: bladeCenter.y - 14, width: 36, height: 28))
        }

        // Helmet (drawn last so visor commands silhouette)
        drawExplorerHelmet(b, center: CGPoint(x: torsoX + 3, y: torsoY - 56), radius: 43, facingRight: !isClimb, tiltRad: tilt)
    }

    // MARK: - Monster Painting (3 Distinct 2027 Biomechanical Creatures)

    private enum MonsterStyle {
        case red, green, blue
    }

    private enum MonsterPose {
        case walk0, walk1, trapped, falling
    }

    private static func drawMonster(_ b: BrushCtx, style: MonsterStyle, pose: MonsterPose) {
        let hiHex: UInt32
        let midHex: UInt32
        let darkHex: UInt32
        let accentHex: UInt32
        let eyeHex: UInt32
        let bellyHex: UInt32

        switch style {
        case .red:
            hiHex = 0xFF6B78; midHex = 0xD91632; darkHex = 0x520412
            accentHex = 0xFFE64B; eyeHex = 0xFFF066; bellyHex = 0x8A0E22
        case .green:
            hiHex = 0x62FF9A; midHex = 0x16B856; darkHex = 0x05421D
            accentHex = 0xFF42F0; eyeHex = 0xEAFF4B; bellyHex = 0x0D6B33
        case .blue:
            hiHex = 0x68D8FF; midHex = 0x1D5EFF; darkHex = 0x10145C
            accentHex = 0xFFE64B; eyeHex = 0xFFE84F; bellyHex = 0x132E96
        }

        let isTrapped: Bool
        let isFalling: Bool
        let step: CGFloat
        switch pose {
        case .walk0: isTrapped = false; isFalling = false; step = -18
        case .walk1: isTrapped = false; isFalling = false; step = 18
        case .trapped: isTrapped = true; isFalling = false; step = 0
        case .falling: isTrapped = false; isFalling = true; step = 0
        }

        let bodyRect = isTrapped
            ? CGRect(x: 56, y: 84, width: 144, height: 116)
            : (style == .green
               ? CGRect(x: 48, y: 66, width: 160, height: 132)
               : CGRect(x: 52, y: 70, width: 152, height: 126))

        // Rank Headgear (drawn behind carapace crest)
        switch style {
        case .red:
            // Twin articulated bio-antennae with glowing nodes
            for side in [-1.0, 1.0] {
                let base = CGPoint(x: 128 + CGFloat(side) * 32, y: bodyRect.minY + 18)
                let tip = CGPoint(x: 128 + CGFloat(side) * 58, y: bodyRect.minY - 38)
                drawCapsuleSegment(b, a: base, c: tip, radius: 6, fillHex: midHex, hiHex: hiHex, heightVal: 0.72)
                let bulb = CGRect(x: tip.x - 12, y: tip.y - 12, width: 24, height: 24)
                b.radialSphere(b.alb, rect: bulb, hi: b.rgba(0xFFFFFF), mid: b.rgba(accentHex), dark: b.rgba(0xB37800))
                b.setEmissive(accentHex, intensity: 1.0, shininess: 0.95)
                b.em.fillEllipse(in: bulb)
            }
        case .green:
            // Curved twin heavy obsidian/magenta horns + dorsal spines
            for side in [-1.0, 1.0] {
                b.alb.beginPath()
                b.alb.move(to: CGPoint(x: 128 + CGFloat(side) * 44, y: bodyRect.minY + 26))
                b.alb.addQuadCurve(
                    to: CGPoint(x: 128 + CGFloat(side) * 78, y: bodyRect.minY - 46),
                    control: CGPoint(x: 128 + CGFloat(side) * 76, y: bodyRect.minY + 4)
                )
                b.alb.addQuadCurve(
                    to: CGPoint(x: 128 + CGFloat(side) * 20, y: bodyRect.minY + 14),
                    control: CGPoint(x: 128 + CGFloat(side) * 52, y: bodyRect.minY - 8)
                )
                b.alb.closePath()
                b.alb.setFillColor(b.rgba(accentHex))
                b.alb.fillPath()
                b.setEmissive(accentHex, intensity: 0.85, shininess: 0.9)
                b.em.fillEllipse(in: CGRect(x: 128 + CGFloat(side) * 66 - 12, y: bodyRect.minY - 44, width: 24, height: 26))
            }
        case .blue:
            // Triple Apex Plasma Crown
            let spikes: [(CGFloat, CGFloat, CGFloat)] = [(-44, 18, -36), (0, 6, -56), (44, 18, -36)]
            for (sx, baseOffY, tipOffY) in spikes {
                b.alb.beginPath()
                b.alb.move(to: CGPoint(x: 128 + sx - 16, y: bodyRect.minY + baseOffY))
                b.alb.addLine(to: CGPoint(x: 128 + sx * 1.18, y: bodyRect.minY + tipOffY))
                b.alb.addLine(to: CGPoint(x: 128 + sx + 16, y: bodyRect.minY + baseOffY))
                b.alb.closePath()
                b.alb.setFillColor(b.rgba(accentHex))
                b.alb.fillPath()
                b.setEmissive(accentHex, intensity: 1.0, shininess: 0.95)
                b.em.fillEllipse(in: CGRect(x: 128 + sx * 1.18 - 10, y: bodyRect.minY + tipOffY, width: 20, height: 22))
            }
        }

        // Legs (unless squeezed deep in hole)
        if !isTrapped {
            let lFootY: CGFloat = isFalling ? 206 : (226 - max(0, step) * 0.45)
            let rFootY: CGFloat = isFalling ? 206 : (226 - max(0, -step) * 0.45)
            let lFootX: CGFloat = isFalling ? 78 : (98 + step * 0.55)
            let rFootX: CGFloat = isFalling ? 178 : (158 - step * 0.55)
            drawCapsuleSegment(b, a: CGPoint(x: 102, y: 174), c: CGPoint(x: lFootX, y: lFootY), radius: 14, fillHex: darkHex, hiHex: midHex, heightVal: 0.62)
            drawCapsuleSegment(b, a: CGPoint(x: 154, y: 174), c: CGPoint(x: rFootX, y: rFootY), radius: 14, fillHex: midHex, hiHex: hiHex, heightVal: 0.68)
        }

        // Clawed Arms (frantic raised arms when trapped or falling)
        let armY: CGFloat = (isTrapped || isFalling) ? 62 : 146
        drawCapsuleSegment(b, a: CGPoint(x: 68, y: 132), c: CGPoint(x: 28, y: armY), radius: 11, fillHex: midHex, hiHex: hiHex, heightVal: 0.68)
        drawCapsuleSegment(b, a: CGPoint(x: 188, y: 132), c: CGPoint(x: 228, y: armY), radius: 11, fillHex: midHex, hiHex: hiHex, heightVal: 0.68)
        // Bright claws
        for clawCenter in [CGPoint(x: 26, y: armY), CGPoint(x: 230, y: armY)] {
            b.alb.setFillColor(b.rgba(accentHex))
            b.alb.fillEllipse(in: CGRect(x: clawCenter.x - 10, y: clawCenter.y - 10, width: 20, height: 20))
        }

        // Sculpted Biomechanical Carapace Body with Chitin Rim & Dorsal Plating
        b.radialSphere(b.alb, rect: bodyRect, hi: b.rgba(hiHex), mid: b.rgba(midHex), dark: b.rgba(darkHex))
        b.alb.setStrokeColor(b.rgba(0x0B0812, 0.88))
        b.alb.setLineWidth(4.5)
        b.alb.strokeEllipse(in: bodyRect)
        // Sculpted brow/temple armor ridges
        b.alb.setStrokeColor(b.rgba(darkHex, 0.72))
        b.alb.setLineWidth(4.0)
        b.alb.strokeEllipse(in: bodyRect.insetBy(dx: 16, dy: 14))
        b.heightDome(bodyRect, peak: 0.96, base: 0.28)

        // Armored Belly Plate
        let bellyRect = CGRect(x: bodyRect.midX - 42, y: bodyRect.midY + 8, width: 84, height: bodyRect.height * 0.40)
        b.alb.saveGState()
        b.alb.addEllipse(in: bellyRect)
        b.alb.clip()
        b.alb.setFillColor(b.rgba(bellyHex, 0.85))
        b.alb.fill(bellyRect)
        for ry in stride(from: bellyRect.minY + 12, through: bellyRect.maxY - 8, by: 14) {
            b.alb.setFillColor(b.rgba(0x0A0812, 0.45))
            b.alb.fill(CGRect(x: bellyRect.minX, y: ry, width: bellyRect.width, height: 4))
        }
        b.alb.restoreGState()

        // Glowing Bio-Vents / Shoulder Markings
        b.setEmissive(accentHex, intensity: 0.70, shininess: 0.88)
        b.em.fillEllipse(in: CGRect(x: bodyRect.minX + 18, y: bodyRect.minY + 42, width: 16, height: 10))
        b.em.fillEllipse(in: CGRect(x: bodyRect.maxX - 34, y: bodyRect.minY + 42, width: 16, height: 10))

        // Predatory Eyes (wide & panicked if trapped, fierce scowling otherwise)
        let eyeW: CGFloat = isTrapped ? 30 : 28
        let eyeH: CGFloat = isTrapped ? 34 : 26
        let eyeY: CGFloat = bodyRect.minY + 34
        for (ex, tiltDir) in [(bodyRect.midX - 24, 1.0), (bodyRect.midX + 24, -1.0)] {
            let eRect = CGRect(x: ex - eyeW * 0.5, y: eyeY, width: eyeW, height: eyeH)
            // Dark orbital socket
            b.alb.setFillColor(b.rgba(0x0B0814))
            b.alb.fillEllipse(in: eRect.insetBy(dx: -4, dy: -4))
            // Luminous iris
            b.radialSphere(b.alb, rect: eRect, hi: b.rgba(0xFFFFFF), mid: b.rgba(eyeHex), dark: b.rgba(accentHex))
            // Sharp slit pupil
            b.alb.setFillColor(b.rgba(0x0C0914))
            b.alb.fillEllipse(in: CGRect(x: ex - 4 + CGFloat(tiltDir) * 2, y: eyeY + 5, width: 8, height: eyeH - 10))

            // Fierce brow ridge when not panicked
            if !isTrapped {
                b.alb.setStrokeColor(b.rgba(darkHex))
                b.alb.setLineWidth(8)
                b.alb.move(to: CGPoint(x: ex - 16, y: eyeY - (tiltDir > 0 ? 4 : -4)))
                b.alb.addLine(to: CGPoint(x: ex + 16, y: eyeY - (tiltDir < 0 ? 4 : -4)))
                b.alb.strokePath()
            }

            b.setEmissive(eyeHex, intensity: 0.58, shininess: 0.96)
            b.em.fillEllipse(in: eRect)
            b.em.setFillColor(b.rgba(0x000000, 1.0))
            b.em.fillEllipse(in: CGRect(x: ex - 4 + CGFloat(tiltDir) * 2, y: eyeY + 5, width: 8, height: eyeH - 10))
        }

        // Snarling Jaw & Fangs
        let mouthRect = CGRect(x: bodyRect.midX - 36, y: bodyRect.midY + 2, width: 72, height: isTrapped ? 32 : 24)
        b.alb.saveGState()
        let mPath = CGPath(roundedRect: mouthRect, cornerWidth: 11, cornerHeight: 11, transform: nil)
        b.alb.addPath(mPath)
        b.alb.setFillColor(b.rgba(0x120612))
        b.alb.fillPath()
        b.alb.addPath(mPath)
        b.alb.clip()
        // White fangs along top & bottom jaw
        b.alb.setFillColor(b.rgba(0xFFFDF0))
        for fx in stride(from: mouthRect.minX + 6, through: mouthRect.maxX - 14, by: 15) {
            b.alb.beginPath()
            b.alb.move(to: CGPoint(x: fx, y: mouthRect.minY))
            b.alb.addLine(to: CGPoint(x: fx + 5, y: mouthRect.minY + 12))
            b.alb.addLine(to: CGPoint(x: fx + 10, y: mouthRect.minY))
            b.alb.closePath()
            b.alb.fillPath()
        }
        b.alb.restoreGState()
    }
}
