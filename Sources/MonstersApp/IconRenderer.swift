import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Renders the 1024px app icon directly from Art.swift (`MonstersApp --icon <file.png>`).
enum IconRenderer {
    static func write(to path: String) {
        let size = 1024
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        let S = CGFloat(size)
        let inset: CGFloat = 100
        let tile = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
        let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: Art.rgb(0, 0, 0, 0.55))
        ctx.addPath(shape)
        ctx.setFillColor(Art.rgb(0.03, 0.05, 0.10))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()

        // Deep orbital space gradient + twinkling stars
        Art.linear(ctx, shape, [Art.rgb(0.07, 0.15, 0.35), Art.rgb(0.13, 0.25, 0.50), Art.rgb(0.06, 0.11, 0.27)],
                   CGPoint(x: 0, y: S - inset), CGPoint(x: 0, y: inset), locations: [0, 0.55, 1])

        var rng = SplitMix(seed: 71)
        for _ in 0..<55 {
            let x = inset + CGFloat(rng.unit()) * tile.width
            let y = inset + CGFloat(rng.unit()) * tile.height
            Art.radial(ctx, [Art.rgb(0.7, 0.92, 1.0, 0.8), Art.rgb(0.3, 0.7, 1.0, 0)],
                       center: CGPoint(x: x, y: y), radius: 2 + CGFloat(rng.unit()) * 4)
        }

        // Cyan-steel riveted girder decks + golden ladder
        func drawCyanGirder(x0: CGFloat, x1: CGFloat, y: CGFloat) {
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let count = max(1, Int(ceil((x1 - x0) / 108)))
            let segW = (x1 - x0) / CGFloat(count)
            for i in 0..<count {
                ctx.saveGState()
                ctx.translateBy(x: x0 + CGFloat(i) * segW, y: y)
                ctx.scaleBy(x: segW / 36, y: 48 / 16)
                Art.drawGirderTile(ctx)
                ctx.restoreGState()
            }
            ctx.setBlendMode(.sourceAtop)
            ctx.setFillColor(Art.rgb(0.14, 0.62, 1.0, 0.58))
            ctx.fill(CGRect(x: x0, y: y, width: x1 - x0, height: 48))
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        // Golden ladder on left span
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for k in 0..<6 {
            ctx.saveGState()
            ctx.translateBy(x: 195, y: 150 + CGFloat(k) * 110)
            ctx.scaleBy(x: 3.4, y: 3.5)
            Art.drawLadderSeg(ctx)
            ctx.restoreGState()
        }
        ctx.setBlendMode(.sourceAtop)
        ctx.setFillColor(Art.rgb(1.0, 0.78, 0.16, 0.6))
        ctx.fill(CGRect(x: 185, y: 140, width: 130, height: 690))
        ctx.endTransparencyLayer()
        ctx.restoreGState()

        // Bottom deck + Split middle deck (gap at x=460..585) + Upper deck
        drawCyanGirder(x0: 100, x1: 924, y: 165)
        drawCyanGirder(x0: 100, x1: 458, y: 440)
        drawCyanGirder(x0: 586, x1: 924, y: 440)
        drawCyanGirder(x0: 100, x1: 924, y: 715)

        // Glowing plasma-cut lips around middle trap hole
        Art.radial(ctx, [Art.rgb(1.0, 0.72, 0.22, 0.85), Art.rgb(1.0, 0.30, 0.04, 0)],
                   center: CGPoint(x: 522, y: 465), radius: 130)
        ctx.saveGState()
        ctx.translateBy(x: 428, y: 440)
        ctx.scaleBy(x: 2.0, y: 3.0)
        Art.drawGirderCut(ctx, rightSide: false)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.translateBy(x: 586, y: 440)
        ctx.scaleBy(x: 2.0, y: 3.0)
        Art.drawGirderCut(ctx, rightSide: true)
        ctx.restoreGState()

        // Trapped Red Monster sunk in the middle trap breach (PS5 3D CG with procedural fallback)
        if let data = Data(base64Encoded: MonsterFrames.icon) as CFData?, let src = CGImageSourceCreateWithData(data, nil),
           let redImg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            // Held at the waist by the deck, arms above it and legs hanging below, as in the game
            ctx.interpolationQuality = .high
            ctx.draw(redImg, in: CGRect(x: 409.5, y: 325, width: 225, height: 300))
        } else {
            ctx.saveGState()
            ctx.translateBy(x: 522, y: 432)
            ctx.scaleBy(x: 3.6, y: 3.6)
            ctx.translateBy(x: -25, y: -12)
            Art.drawMonster(ctx, kind: .red, pose: .trapped)
            ctx.restoreGState()
        }

        // Green Brute Boss stalking upper deck (PS5 3D CG with procedural fallback)
        if let greenImg = Art.cgImage(named: "green1") {
            ctx.saveGState()
            ctx.translateBy(x: 815, y: 734)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(greenImg, in: CGRect(x: 0, y: 0, width: 205, height: 188))
            ctx.restoreGState()
        } else {
            ctx.saveGState()
            ctx.translateBy(x: 685, y: 745)
            ctx.scaleBy(x: 3.8, y: 3.8)
            ctx.translateBy(x: -25, y: -4)
            Art.drawMonster(ctx, kind: .green, pose: .walk1)
            ctx.restoreGState()
        }

        // EVA Space Miner cutting/filling from the right side of the middle trap (facing left)
        Art.radial(ctx, [Art.rgb(0.35, 0.90, 1.0, 0.40), Art.rgb(0.2, 0.6, 1.0, 0)],
                   center: CGPoint(x: 720, y: 560), radius: 130)
        if let heroImg = Art.cgImage(named: "heroDig1") {
            ctx.saveGState()
            ctx.translateBy(x: 825, y: 472)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(heroImg, in: CGRect(x: 0, y: 0, width: 280, height: 252))
            ctx.restoreGState()
        } else {
            ctx.saveGState()
            ctx.translateBy(x: 725, y: 472)
            ctx.scaleBy(x: -4.2, y: 4.2)
            ctx.translateBy(x: -24, y: -4)
            Art.drawHeroWork(ctx, fillMode: false, phase: 1)
            ctx.restoreGState()
        }

        ctx.restoreGState()
        Art.stroke(ctx, shape, Art.rgb(0.38, 0.92, 1.0, 0.30), 5)

        guard let img = ctx.makeImage() else { return }
        let url = URL(fileURLWithPath: path)
        if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil)
            CGImageDestinationFinalize(dest)
        }
    }
}
