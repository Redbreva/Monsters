import AppKit
import CoreGraphics
import CoreText
import ImageIO

/// High-resolution procedural vector art + embedded PS5-ready 3D CG character sprites for MONSTERS.
/// Drawn in y-up design coordinates and packed cleanly into the 4K mip-mapped texture atlas.
enum Art {
    typealias Add = (_ name: String, _ w: Int, _ h: Int, _ design: CGSize?, _ draw: @escaping (CGContext) -> Void) -> Void

    static func cgImage(named key: String) -> CGImage? {
        guard let b64 = SpriteBankData.pngBase64[key],
              let data = Data(base64Encoded: b64) as CFData?,
              let src = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: - Core Graphics Helpers

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static func path(_ pts: [(CGFloat, CGFloat)], close: Bool = true) -> CGPath {
        let p = CGMutablePath()
        guard let f = pts.first else { return p }
        p.move(to: CGPoint(x: f.0, y: f.1))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        if close { p.closeSubpath() }
        return p
    }

    static func bezier(_ start: (CGFloat, CGFloat), _ segs: [(c1: (CGFloat, CGFloat), c2: (CGFloat, CGFloat), to: (CGFloat, CGFloat))],
                       close: Bool = true) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: start.0, y: start.1))
        for s in segs {
            p.addCurve(to: CGPoint(x: s.to.0, y: s.to.1),
                       control1: CGPoint(x: s.c1.0, y: s.c1.1),
                       control2: CGPoint(x: s.c2.0, y: s.c2.1))
        }
        if close { p.closeSubpath() }
        return p
    }

    static func linear(_ ctx: CGContext, _ p: CGPath, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint, locations: [CGFloat]? = nil) {
        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
        ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    static func radial(_ ctx: CGContext, _ colors: [CGColor], center: CGPoint, radius: CGFloat, locations: [CGFloat]? = nil,
                       clip: CGPath? = nil) {
        ctx.saveGState()
        if let clip { ctx.addPath(clip); ctx.clip() }
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        ctx.restoreGState()
    }

    static func stroke(_ ctx: CGContext, _ p: CGPath, _ c: CGColor, _ w: CGFloat, cap: CGLineCap = .round) {
        ctx.saveGState()
        ctx.addPath(p)
        ctx.setStrokeColor(c)
        ctx.setLineWidth(w)
        ctx.setLineCap(cap)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func fill(_ ctx: CGContext, _ p: CGPath, _ c: CGColor) {
        ctx.saveGState()
        ctx.addPath(p)
        ctx.setFillColor(c)
        ctx.fillPath()
        ctx.restoreGState()
    }

    static func line(_ ctx: CGContext, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ c: CGColor, _ w: CGFloat) {
        stroke(ctx, path([a, b], close: false), c, w)
    }

    static func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2), transform: nil)
    }

    static func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2), transform: nil)
    }

    static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat = 0) -> CGPath {
        r > 0 ? CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
              : CGPath(rect: CGRect(x: x, y: y, width: w, height: h), transform: nil)
    }

    static func hazard(_ ctx: CGContext, _ clip: CGPath, from x0: CGFloat, to x1: CGFloat, y0: CGFloat, y1: CGFloat,
                       width: CGFloat, a: CGColor, b: CGColor) {
        ctx.saveGState()
        ctx.addPath(clip)
        ctx.clip()
        ctx.setFillColor(a)
        ctx.fill(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        ctx.setFillColor(b)
        var x = x0 - (y1 - y0)
        while x < x1 {
            ctx.addPath(path([(x, y0), (x + width, y0), (x + width + (y1 - y0), y1), (x + (y1 - y0), y1)]))
            ctx.fillPath()
            x += width * 2
        }
        ctx.restoreGState()
    }

    static func rivets(_ ctx: CGContext, _ pts: [(CGFloat, CGFloat)], r: CGFloat) {
        for p in pts {
            radial(ctx, [rgb(0.95, 0.96, 1.0), rgb(0.32, 0.34, 0.38)],
                   center: CGPoint(x: p.0 - r * 0.3, y: p.1 + r * 0.3), radius: r * 1.25,
                   clip: circle(p.0, p.1, r))
            stroke(ctx, circle(p.0, p.1, r), ink, max(0.35, r * 0.25))
        }
    }

    static let ink = rgb(0.05, 0.04, 0.06)

    // MARK: - Registration

    static func register(_ add: Add) {
        add("white", 8, 8, nil) { ctx in
            ctx.setFillColor(rgb(1, 1, 1)); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }

        func addHiRes(_ name: String, _ w: Int, _ h: Int, fallbackDesign: CGSize, _ fallback: @escaping (CGContext) -> Void) {
            if let img = cgImage(named: name) {
                add(name, w, h, nil) { ctx in
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            } else {
                add(name, w, h, fallbackDesign, fallback)
            }
        }

        // EVA Space Miner (Player - PS5 3D CG)
        addHiRes("heroIdle", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .idle) }
        addHiRes("heroWalk0", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .walk0) }
        addHiRes("heroWalk1", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .idle) }
        addHiRes("heroWalk2", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .walk1) }
        addHiRes("heroWalk3", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .idle) }
        addHiRes("heroClimb0", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .climb0) }
        addHiRes("heroClimb1", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .climb1) }
        addHiRes("heroClimb2", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .climb0) }
        addHiRes("heroClimb3", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .climb1) }
        addHiRes("heroHit", 256, 288, fallbackDesign: CGSize(width: 48, height: 54)) { ctx in drawHero(ctx, pose: .hit) }
        addHiRes("heroDig0", 320, 288, fallbackDesign: CGSize(width: 60, height: 54)) { ctx in drawHeroWork(ctx, fillMode: false, phase: 0) }
        addHiRes("heroDig1", 320, 288, fallbackDesign: CGSize(width: 60, height: 54)) { ctx in drawHeroWork(ctx, fillMode: false, phase: 1) }
        addHiRes("heroFill0", 320, 288, fallbackDesign: CGSize(width: 60, height: 54)) { ctx in drawHeroWork(ctx, fillMode: true, phase: 0) }
        addHiRes("heroFill1", 320, 288, fallbackDesign: CGSize(width: 60, height: 54)) { ctx in drawHeroWork(ctx, fillMode: true, phase: 1) }
        add("cutterGlow", 240, 216, CGSize(width: 60, height: 54), drawCutterGlow)

        // Alien Monster Tiers (Red, Green Boss, Blue Super Boss - PS5 3D CG)
        for kind in [MonsterArtKind.red, .green, .blue] {
            let tag = kind.tag
            addHiRes("\(tag)0", 240, 220, fallbackDesign: CGSize(width: 50, height: 46)) { ctx in drawMonster(ctx, kind: kind, pose: .walk0) }
            addHiRes("\(tag)Fall", 240, 220, fallbackDesign: CGSize(width: 50, height: 46)) { ctx in drawMonster(ctx, kind: kind, pose: .fall) }
        }
        // Their animations: "<colour>.<row>.<frame>"
        for (tag, b64) in MonsterFrames.sheets {
            guard let data = Data(base64Encoded: b64) as CFData?, let src = CGImageSourceCreateWithData(data, nil),
                  let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let w = MonsterFrames.cellWidth
            var y = 0
            for row in MonsterFrames.rows {
                for i in 0 ..< row.count {
                    guard let img = sheet.cropping(to: CGRect(x: i * w, y: y, width: w, height: row.height)) else { continue }
                    add("\(tag).\(row.name).\(i)", w, row.height, nil) { ctx in
                        ctx.interpolationQuality = .high
                        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: row.height))
                    }
                }
                y += row.height
            }
        }
        add("monsterEyeGlow", 200, 184, CGSize(width: 50, height: 46), drawMonsterEyeGlow)
        add("stunStars", 128, 64, CGSize(width: 40, height: 20), drawStunStars)

        // Orbital Mining Station Deck & Ladders
        add("girderTile", 144, 64, CGSize(width: 36, height: 16), drawGirderTile)
        add("bedrockTile", 144, 64, CGSize(width: 36, height: 16), drawBedrockTile)
        add("girderCutL", 72, 64, CGSize(width: 18, height: 16)) { ctx in drawGirderCut(ctx, rightSide: false) }
        add("girderCutR", 72, 64, CGSize(width: 18, height: 16)) { ctx in drawGirderCut(ctx, rightSide: true) }
        add("cutGlow", 144, 80, CGSize(width: 36, height: 20), drawCutGlow)
        add("ladderSeg", 128, 128, CGSize(width: 32, height: 32), drawLadderSeg)

        // FX & UI
        add("dot", 128, 128, CGSize(width: 1, height: 1), drawDot)
        add("spark", 128, 32, CGSize(width: 4, height: 1), drawSpark)
        add("smoke", 128, 128, CGSize(width: 1, height: 1), drawSmoke)
        add("ring", 256, 256, CGSize(width: 1, height: 1), drawRing)
        add("flare", 256, 256, CGSize(width: 1, height: 1), drawFlare)
        for i in 0..<4 { add("debris\(i)", 64, 64, CGSize(width: 20, height: 20)) { ctx in drawDebris(ctx, seed: i) } }
        add("bolt", 128, 32, CGSize(width: 4, height: 1), drawBolt)
        // Logo
        add("logo", 1200, 280, CGSize(width: 1200, height: 280), drawLogo)

        // 8-bit Retro / BBC Micro pixel-art sprites
        RetroArt.register(add)
    }

    // MARK: - EVA Space Miner (Player)

    enum HeroPose { case idle, walk0, walk1, climb0, climb1, hit }

    static func drawHero(_ ctx: CGContext, pose: HeroPose) {
        if pose == .climb0 || pose == .climb1 {
            drawHeroClimb(ctx, alt: pose == .climb1)
            return
        }
        drawHeroSide(ctx, pose: pose, workPhase: nil, fillMode: false)
    }

    static func drawHeroWork(_ ctx: CGContext, fillMode: Bool, phase: Int) {
        drawHeroSide(ctx, pose: .idle, workPhase: phase, fillMode: fillMode)
    }

    private static func drawHeroSide(_ ctx: CGContext, pose: HeroPose, workPhase: Int?, fillMode: Bool) {
        let suitRed = rgb(0.88, 0.20, 0.18)
        let suitDark = rgb(0.48, 0.08, 0.09)
        let suitWhite = rgb(0.92, 0.94, 0.98)
        let suitSteel = rgb(0.55, 0.62, 0.72)
        let pantsLit = rgb(0.22, 0.66, 0.92)
        let pantsDark = rgb(0.10, 0.30, 0.56)
        let bootDark = rgb(0.20, 0.22, 0.28)
        let visorGold = rgb(1.0, 0.80, 0.24)
        let visorAmber = rgb(0.85, 0.38, 0.08)

        let bob: CGFloat = (pose == .walk0) ? 1.4 : (pose == .hit ? -2.0 : (workPhase == 1 ? -1.4 : 0))
        let lean: CGFloat = workPhase != nil ? 3.5 : 0
        if pose == .hit {
            ctx.saveGState()
            ctx.translateBy(x: 24, y: 20)
            ctx.rotate(by: -0.35)
            ctx.translateBy(x: -24, y: -20)
        }

        // Rear O2 backpack tank
        let pack = rect(11.5 + lean * 0.4, 21 + bob, 6.5, 14, r: 2.2)
        linear(ctx, pack, [suitWhite, suitSteel], CGPoint(x: 11, y: 34 + bob), CGPoint(x: 18, y: 22 + bob))
        stroke(ctx, pack, ink, 1.2)
        fill(ctx, rect(12.5 + lean * 0.4, 29 + bob, 4.5, 2.2), rgb(0.18, 0.85, 1.0))

        // Far arm (behind torso)
        if workPhase == nil {
            let bArmPts: [(CGFloat, CGFloat)]
            switch pose {
            case .walk0: bArmPts = [(21, 31 + bob), (14, 24 + bob), (17, 21 + bob), (24, 28 + bob)]
            case .walk1: bArmPts = [(21, 31 + bob), (29, 25 + bob), (32, 27 + bob), (25, 32 + bob)]
            default:     bArmPts = [(20, 31 + bob), (15, 22 + bob), (18, 20 + bob), (23, 28 + bob)]
            }
            fill(ctx, path(bArmPts), suitDark)
            stroke(ctx, path(bArmPts), ink, 1.1)
        }

        // Articulated pressure-suit legs & heavy mag-boots (feet planted at y = 4)
        func drawLeg(hip: (CGFloat, CGFloat), foot: (CGFloat, CGFloat), shade: Bool) {
            let leg = path([(hip.0 - 3.8, hip.1), (hip.0 + 3.8, hip.1), (foot.0 + 3.4, foot.1 + 4), (foot.0 - 3.4, foot.1 + 4)])
            linear(ctx, leg, shade ? [pantsDark, rgb(0.06, 0.16, 0.34)] : [pantsLit, pantsDark],
                   CGPoint(x: hip.0, y: hip.1), CGPoint(x: foot.0, y: foot.1 + 4))
            stroke(ctx, leg, ink, 1.2)
            let boot = rect(foot.0 - 3.8, foot.1, 8.8, 5.2, r: 1.8)
            linear(ctx, boot, [suitSteel, bootDark], CGPoint(x: foot.0, y: foot.1 + 5), CGPoint(x: foot.0, y: foot.1))
            stroke(ctx, boot, ink, 1.2)
            line(ctx, (foot.0 - 3.2, foot.1 + 0.7), (foot.0 + 4.4, foot.1 + 0.7), rgb(1, 0.72, 0.2), 1.1)
        }

        switch pose {
        case .walk0:
            drawLeg(hip: (22, 20 + bob), foot: (15, 5), shade: true)
            drawLeg(hip: (25, 20 + bob), foot: (31, 4), shade: false)
        case .walk1:
            drawLeg(hip: (25, 20 + bob), foot: (17, 4), shade: true)
            drawLeg(hip: (22, 20 + bob), foot: (28, 5), shade: false)
        default:
            drawLeg(hip: (20 + lean * 0.2, 20 + bob), foot: (17, 4), shade: true)
            drawLeg(hip: (26 + lean * 0.2, 20 + bob), foot: (29, 4), shade: false)
        }

        // Ribbed EVA armored torso + shoulder pauldron + utility belt
        let chest = bezier((17 + lean * 0.5, 20 + bob), [
            ((16 + lean * 0.6, 31 + bob), (19 + lean * 0.8, 36 + bob), (24 + lean * 0.8, 36 + bob)),
            ((30 + lean * 0.8, 36 + bob), (32 + lean * 0.6, 30 + bob), (31 + lean * 0.5, 20 + bob)),
            ((28 + lean * 0.4, 18 + bob), (19 + lean * 0.4, 18 + bob), (17 + lean * 0.5, 20 + bob))
        ])
        linear(ctx, chest, [rgb(1, 0.34, 0.28), suitRed, suitDark],
               CGPoint(x: 20 + lean, y: 36 + bob), CGPoint(x: 28 + lean, y: 19 + bob))
        stroke(ctx, chest, ink, 1.3)
        // Titanium chest O2 plate & utility belt
        let plate = rect(20 + lean * 0.7, 25 + bob, 9.5, 8.5, r: 2.0)
        linear(ctx, plate, [suitWhite, suitSteel], CGPoint(x: 24 + lean, y: 33 + bob), CGPoint(x: 24 + lean, y: 25 + bob))
        stroke(ctx, plate, ink, 1.0)
        fill(ctx, circle(25 + lean * 0.7, 29 + bob, 1.5), rgb(0.22, 0.92, 1.0))
        fill(ctx, rect(16.5 + lean * 0.5, 19.2 + bob, 15, 2.8, r: 1.0), rgb(0.24, 0.26, 0.34))
        stroke(ctx, rect(16.5 + lean * 0.5, 19.2 + bob, 15, 2.8, r: 1.0), ink, 0.9)

        // Contoured EVA Helmet + Recessed Jaw Guard + Reflective Gold Visor + Brow Lamp
        let hx = 24 + lean * 0.9, hy = 41.5 + bob
        let helmet = bezier((hx - 8.2, hy - 2), [
            ((hx - 8.8, hy + 7.5), (hx - 3.5, hy + 9.2), (hx + 0.5, hy + 8.8)),
            ((hx + 6.5, hy + 8.8), (hx + 9.2, hy + 4.5), (hx + 8.6, hy - 1.5)),
            ((hx + 7.8, hy - 6.8), (hx - 7.5, hy - 6.8), (hx - 8.2, hy - 2))
        ])
        linear(ctx, helmet, [suitWhite, suitSteel, rgb(0.32, 0.36, 0.44)],
               CGPoint(x: hx - 4, y: hy + 9), CGPoint(x: hx + 6, y: hy - 6))
        stroke(ctx, helmet, ink, 1.4)

        // Reflective curved gold visor facing +x
        let visor = bezier((hx + 0.5, hy - 2.8), [
            ((hx - 0.5, hy + 3.2), (hx + 3.5, hy + 5.2), (hx + 7.6, hy + 4.0)),
            ((hx + 9.2, hy + 1.5), (hx + 8.8, hy - 2.5), (hx + 6.8, hy - 4.0)),
            ((hx + 4.0, hy - 4.5), (hx + 1.2, hy - 4.0), (hx + 0.5, hy - 2.8))
        ])
        linear(ctx, visor, [rgb(1, 0.98, 0.72), visorGold, visorAmber],
               CGPoint(x: hx + 2, y: hy + 5), CGPoint(x: hx + 8, y: hy - 4))
        stroke(ctx, visor, ink, 1.2)
        line(ctx, (hx + 2.5, hy + 2.6), (hx + 6.2, hy + 2.0), rgb(1, 1, 1, 0.9), 1.3)

        // Brow headlamp pod
        let lamp = rect(hx - 1.5, hy + 5.6, 6.2, 3.0, r: 1.2)
        fill(ctx, lamp, suitRed)
        stroke(ctx, lamp, ink, 0.9)
        fill(ctx, circle(hx + 4.2, hy + 7.1, 1.3), rgb(0.45, 0.96, 1.0))

        // Foreground Arm (Walking / Idle OR Plasma Spade Digging / Welding!)
        if let wp = workPhase {
            let thrust: CGFloat = wp == 1 ? 3.5 : -1.0
            let arm = path([(22 + lean * 0.8, 32 + bob), (32 + thrust, 26 + bob), (31 + thrust, 21 + bob), (20 + lean * 0.7, 27 + bob)])
            linear(ctx, arm, [suitWhite, suitSteel], CGPoint(x: 24, y: 32 + bob), CGPoint(x: 28, y: 22 + bob))
            stroke(ctx, arm, ink, 1.2)
            fill(ctx, circle(33 + thrust, 23 + bob, 2.7), suitRed)
            stroke(ctx, circle(33 + thrust, 23 + bob, 2.7), ink, 1.0)

            // Plasma excavation spade angled downward into floor deck (or slamming horizontal deck plate on fill)
            let shaftEnd: (CGFloat, CGFloat) = fillMode ? (50 + thrust, 10 + bob) : (48 + thrust, 5 + bob)
            line(ctx, (27 + thrust, 29 + bob), shaftEnd, rgb(0.75, 0.80, 0.88), 3.0)
            line(ctx, (27 + thrust, 29 + bob), shaftEnd, ink, 0.9)

            let blade = fillMode
                ? path([(45 + thrust, 13 + bob), (56 + thrust, 13 + bob), (54 + thrust, 4.5), (44 + thrust, 4.5)])
                : path([(45 + thrust, 11 + bob), (55 + thrust, 8 + bob), (52 + thrust, 1.5), (43 + thrust, 4.5)])
            linear(ctx, blade, fillMode ? [rgb(0.45, 0.96, 1.0), rgb(0.18, 0.56, 0.94)] : [rgb(1.0, 0.90, 0.35), rgb(0.95, 0.42, 0.10)],
                   CGPoint(x: 47 + thrust, y: 12 + bob), CGPoint(x: 52 + thrust, y: 2))
            stroke(ctx, blade, ink, 1.2)
        } else {
            let fArm: [(CGFloat, CGFloat)]
            let glove: (CGFloat, CGFloat)
            switch pose {
            case .walk0: fArm = [(22, 31 + bob), (30, 26 + bob), (32, 29 + bob), (24, 34 + bob)]; glove = (32, 27.5 + bob)
            case .walk1: fArm = [(22, 31 + bob), (15, 25 + bob), (17, 22 + bob), (24, 28 + bob)]; glove = (16, 23.5 + bob)
            default:     fArm = [(21, 31 + bob), (27, 22 + bob), (30, 23 + bob), (24, 32 + bob)]; glove = (28.5, 22 + bob)
            }
            let ap = path(fArm)
            linear(ctx, ap, [suitWhite, suitSteel], CGPoint(x: 22, y: 34 + bob), CGPoint(x: glove.0, y: glove.1))
            stroke(ctx, ap, ink, 1.2)
            fill(ctx, circle(glove.0, glove.1, 2.6), suitRed)
            stroke(ctx, circle(glove.0, glove.1, 2.6), ink, 1.0)
        }

        if pose == .hit { ctx.restoreGState() }
    }

    static func drawCutterGlow(_ ctx: CGContext) {
        radial(ctx, [rgb(1, 0.96, 0.72, 1), rgb(1, 0.55, 0.12, 0)], center: CGPoint(x: 52, y: 7), radius: 13)
    }

    private static func drawHeroClimb(_ ctx: CGContext, alt: Bool) {
        let suitRed = rgb(0.88, 0.20, 0.18)
        let suitDark = rgb(0.48, 0.08, 0.09)
        let suitWhite = rgb(0.92, 0.94, 0.98)
        let suitSteel = rgb(0.55, 0.62, 0.72)
        let pantsLit = rgb(0.22, 0.66, 0.92)
        let pantsDark = rgb(0.10, 0.30, 0.56)

        let lFootY: CGFloat = alt ? 4 : 8
        let rFootY: CGFloat = alt ? 8 : 4
        let lHandY: CGFloat = alt ? 42 : 34
        let rHandY: CGFloat = alt ? 34 : 42

        for (ax, ay, sx) in [(13.5 as CGFloat, lHandY, 17.5 as CGFloat), (34.5, rHandY, 30.5)] {
            let ap = path([(sx, 32), (ax - 1.5, ay), (ax + 1.5, ay), (sx + (ax > 24 ? -2 : 2), 28)])
            linear(ctx, ap, [suitWhite, suitSteel], CGPoint(x: ax, y: ay), CGPoint(x: sx, y: 28))
            stroke(ctx, ap, ink, 1.2)
            fill(ctx, circle(ax, ay, 2.4), suitRed)
            stroke(ctx, circle(ax, ay, 2.4), ink, 1.0)
        }

        for (lx, fy) in [(19.5 as CGFloat, lFootY), (28.5, rFootY)] {
            let lp = rect(lx - 3.3, fy + 3, 6.6, 17 - (fy - 4) * 0.5, r: 2)
            linear(ctx, lp, [pantsLit, pantsDark], CGPoint(x: lx, y: 20), CGPoint(x: lx, y: fy + 3))
            stroke(ctx, lp, ink, 1.2)
            let bp = rect(lx - 3.6, fy, 7.2, 5, r: 1.8)
            fill(ctx, bp, rgb(0.22, 0.24, 0.30))
            stroke(ctx, bp, ink, 1.1)
        }

        // Torso & Twin O2 tanks
        let torso = rect(16, 19, 16, 16, r: 4)
        linear(ctx, torso, [suitRed, suitDark], CGPoint(x: 24, y: 35), CGPoint(x: 24, y: 19))
        stroke(ctx, torso, ink, 1.3)
        for tx in [18.0 as CGFloat, 25.0] {
            let tank = rect(tx, 21, 5.5, 13, r: 2.2)
            linear(ctx, tank, [suitWhite, suitSteel], CGPoint(x: tx, y: 30), CGPoint(x: tx + 5.5, y: 24))
            stroke(ctx, tank, ink, 1.0)
        }

        // Back of helmet
        let helmet = circle(24, 41, 7.6)
        linear(ctx, helmet, [suitWhite, suitSteel], CGPoint(x: 21, y: 47), CGPoint(x: 27, y: 35))
        stroke(ctx, helmet, ink, 1.3)
        fill(ctx, rect(21.5, 45, 5, 2.2, r: 0.8), suitRed)
    }

    // MARK: - Alien Monster Tiers (No simple domes or rectangle mouths!)

    enum MonsterArtKind {
        case red, green, blue
        var tag: String { switch self { case .red: return "red"; case .green: return "green"; case .blue: return "blue" } }
    }
    enum MonsterPose { case walk0, walk1, trapped, fall, stun }

    static func drawMonster(_ ctx: CGContext, kind: MonsterArtKind, pose: MonsterPose) {
        let hi: CGColor, mid: CGColor, lo: CGColor, hornA: CGColor, hornB: CGColor, eyeC: CGColor
        switch kind {
        case .red:
            hi = rgb(1.0, 0.36, 0.30); mid = rgb(0.86, 0.12, 0.18); lo = rgb(0.38, 0.04, 0.08)
            hornA = rgb(1.0, 0.90, 0.35); hornB = rgb(0.95, 0.45, 0.08)
            eyeC = rgb(1.0, 0.92, 0.32)
        case .green:
            hi = rgb(0.45, 1.0, 0.56); mid = rgb(0.14, 0.72, 0.30); lo = rgb(0.05, 0.28, 0.12)
            hornA = rgb(1.0, 0.35, 0.95); hornB = rgb(0.62, 0.10, 0.65)
            eyeC = rgb(1.0, 0.96, 0.42)
        case .blue:
            hi = rgb(0.42, 0.88, 1.0); mid = rgb(0.14, 0.42, 0.92); lo = rgb(0.05, 0.14, 0.42)
            hornA = rgb(0.82, 0.98, 1.0); hornB = rgb(0.25, 0.82, 1.0)
            eyeC = rgb(1.0, 0.32, 0.38)
        }

        if pose == .fall {
            ctx.saveGState()
            ctx.translateBy(x: 25, y: 23)
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -25, y: -23)
        }

        let bob: CGFloat = pose == .walk1 ? 1.5 : (pose == .trapped ? -1.5 : 0)

        // Articulated clawed scuttle legs (planted cleanly around y = 4)
        let strideShift: CGFloat = pose == .walk1 ? 3.5 : (pose == .walk0 ? -3.5 : 0)
        let legOffsets: [(CGFloat, CGFloat)] = [
            (13, strideShift), (19.5, -strideShift * 0.6), (30.5, strideShift * 0.6), (37, -strideShift)
        ]
        for (i, pair) in legOffsets.enumerated() {
            let side: CGFloat = i < 2 ? -1 : 1
            let footX = pair.0 + pair.1 * 0.5
            let footY: CGFloat = (pose == .trapped || pose == .fall) ? 8 : 4.2
            let leg = path([(25 + side * 9, 13 + bob), (footX + side * 2, footY + 3), (footX, footY),
                            (footX - side * 3.5, footY), (25 + side * 4, 11 + bob)])
            linear(ctx, leg, [mid, lo], CGPoint(x: footX, y: 12 + bob), CGPoint(x: footX, y: footY))
            stroke(ctx, leg, ink, 1.2)
        }

        // Horns / Crown Spines depending on Monster Tier!
        switch kind {
        case .red:
            // Twin sweeping jagged insect-devil horns
            for s in [-1.0 as CGFloat, 1.0] {
                let h = bezier((25 + s * 6, 33 + bob), [
                    ((25 + s * 11, 39 + bob), (25 + s * 16, 43 + bob), (25 + s * 19, 44 + bob)),
                    ((25 + s * 14, 38 + bob), (25 + s * 11, 34 + bob), (25 + s * 10, 30 + bob))
                ])
                linear(ctx, h, [hornA, hornB], CGPoint(x: 25 + s * 18, y: 44 + bob), CGPoint(x: 25 + s * 8, y: 31 + bob))
                stroke(ctx, h, ink, 1.2)
            }
        case .green:
            // Heavy curved bull-boss horns + central ridge crest
            for s in [-1.0 as CGFloat, 1.0] {
                let h = bezier((25 + s * 8, 34 + bob), [
                    ((25 + s * 16, 35 + bob), (25 + s * 22, 41 + bob), (25 + s * 19, 45 + bob)),
                    ((25 + s * 16, 40 + bob), (25 + s * 13, 36 + bob), (25 + s * 12, 30 + bob))
                ])
                linear(ctx, h, [hornA, hornB], CGPoint(x: 25 + s * 19, y: 45 + bob), CGPoint(x: 25 + s * 10, y: 30 + bob))
                stroke(ctx, h, ink, 1.3)
            }
            let crest = path([(21, 35 + bob), (25, 43 + bob), (29, 35 + bob)])
            fill(ctx, crest, hornA); stroke(ctx, crest, ink, 1.1)
        case .blue:
            // Triple crystalline apex crown horns
            for (hx, hy, hw) in [(13.0 as CGFloat, 44.0 as CGFloat, 4.0 as CGFloat), (25.0, 45.5, 4.5), (37.0, 44.0, 4.0)] {
                let spike = path([(hx - hw, 32 + bob), (hx, hy + bob * 0.5), (hx + hw, 32 + bob)])
                linear(ctx, spike, [hornA, hornB], CGPoint(x: hx, y: hy), CGPoint(x: hx, y: 32 + bob))
                stroke(ctx, spike, ink, 1.2)
            }
        }

        // Sculpted Carapace / Armored Body Silhouette
        let widthBonus: CGFloat = kind == .blue ? 2.5 : (kind == .green ? 1.5 : 0)
        let body = bezier((7 - widthBonus * 0.5, 16 + bob), [
            ((5 - widthBonus, 27 + bob), (11, 36.5 + bob), (25, 36.5 + bob)),
            ((39, 36.5 + bob), (45 + widthBonus, 27 + bob), (43 + widthBonus * 0.5, 16 + bob)),
            ((40, 10.5 + bob), (32, 9.5 + bob), (25, 11 + bob)),
            ((18, 9.5 + bob), (10, 10.5 + bob), (7 - widthBonus * 0.5, 16 + bob))
        ])
        linear(ctx, body, [hi, mid, lo], CGPoint(x: 22, y: 36 + bob), CGPoint(x: 28, y: 10 + bob), locations: [0, 0.45, 1])
        stroke(ctx, body, ink, 1.8)

        // Carapace armor segmentation lines
        let plateLine = bezier((9, 25 + bob), [((17, 29 + bob), (33, 29 + bob), (41, 25 + bob))], close: false)
        stroke(ctx, plateLine, rgb(0, 0, 0, 0.35), 1.4)
        if kind == .blue {
            stroke(ctx, plateLine, rgb(0.55, 0.96, 1.0, 0.7), 0.9)
        }

        // Fierce Angled Eyes + Overhanging Brow Plates
        for s in [-1.0 as CGFloat, 1.0] {
            let ex = 25 + s * 7.2, ey = 25.0 + bob
            let socket = bezier((ex - 4.2, ey - 1.5), [
                ((ex - 4.5, ey + 3.2), (ex + 3.5, ey + 3.6), (ex + 4.4, ey - 0.5)),
                ((ex + 3.0, ey - 3.6), (ex - 3.0, ey - 3.4), (ex - 4.2, ey - 1.5))
            ])
            fill(ctx, socket, rgb(0.06, 0.04, 0.06))
            fill(ctx, ellipse(ex + s * 0.3, ey, 2.6, 2.2), eyeC)
            fill(ctx, circle(ex + s * 0.8, ey - 0.2, 1.0), ink)
            // Scowling brow ridge
            line(ctx, (ex - 4.8, ey + 3.2 - s * 1.4), (ex + 4.8, ey + 1.8 + s * 1.4), ink, 1.7)
        }

        // Jagged Snarling Fanged Maw
        let mouthOpen: CGFloat = (pose == .trapped || pose == .walk1) ? 4.4 : 3.2
        let jaw = bezier((14, 16 + bob), [
            ((19, 17.5 + bob), (31, 17.5 + bob), (36, 16 + bob)),
            ((35, 14 - mouthOpen + bob), (15, 14 - mouthOpen + bob), (14, 16 + bob))
        ])
        fill(ctx, jaw, rgb(0.14, 0.03, 0.05))
        stroke(ctx, jaw, ink, 1.2)
        // Curved white fangs + Green/Blue lower tusks
        for tx in [-8.0 as CGFloat, -3.8, 0, 3.8, 8.0] {
            let fh: CGFloat = abs(tx) > 5 ? 3.5 : 2.3
            fill(ctx, path([(25 + tx - 1.3, 16.8 + bob), (25 + tx + 1.3, 16.8 + bob), (25 + tx, 16.8 - fh + bob)]), rgb(0.98, 0.96, 0.90))
        }
        if kind != .red {
            for s in [-1.0 as CGFloat, 1.0] {
                let tx = 25 + s * 7.5
                let tusk = path([(tx - 1.5, 11.8 + bob), (tx + 1.5, 11.8 + bob), (tx - s * 0.4, 17.0 + bob)])
                fill(ctx, tusk, rgb(0.96, 0.95, 0.86))
                stroke(ctx, tusk, ink, 0.7)
            }
        }

        if pose == .fall { ctx.restoreGState() }
    }

    static func drawMonsterEyeGlow(_ ctx: CGContext) {
        for s in [-1.0 as CGFloat, 1.0] {
            radial(ctx, [rgb(1, 1, 1, 1), rgb(1, 0.9, 0.6, 0)], center: CGPoint(x: 25 + s * 7.2, y: 25), radius: 7)
        }
    }

    static func drawStunStars(_ ctx: CGContext) {
        for i in 0..<3 {
            let sx = 8 + CGFloat(i) * 12
            let sy = 10 + sin(CGFloat(i) * 1.6) * 4
            fill(ctx, circle(sx, sy, 3.2), rgb(1.0, 0.92, 0.25))
            stroke(ctx, circle(sx, sy, 3.2), ink, 0.9)
        }
    }

    // MARK: - Orbital Deck Architecture & Molten Cut Openings

    static func drawGirderTile(_ ctx: CGContext) {
        let topFlange = rect(0, 12.2, 36, 3.6)
        linear(ctx, topFlange, [rgb(1, 1, 1), rgb(0.76, 0.80, 0.86)], CGPoint(x: 0, y: 15.8), CGPoint(x: 0, y: 12.2))
        let botFlange = rect(0, 0.2, 36, 3.3)
        linear(ctx, botFlange, [rgb(0.68, 0.72, 0.78), rgb(0.38, 0.42, 0.48)], CGPoint(x: 0, y: 3.5), CGPoint(x: 0, y: 0.2))
        fill(ctx, rect(0, 3.5, 36, 8.7), rgb(0.22, 0.24, 0.30))
        for x0 in [0.0 as CGFloat, 18.0] {
            let s1 = path([(x0, 3.5), (x0 + 3.0, 3.5), (x0 + 10.5, 12.2), (x0 + 7.5, 12.2)])
            fill(ctx, s1, rgb(0.72, 0.76, 0.84)); stroke(ctx, s1, ink, 0.5)
            let s2 = path([(x0 + 7.5, 12.2), (x0 + 10.5, 12.2), (x0 + 18.0, 3.5), (x0 + 15.0, 3.5)])
            fill(ctx, s2, rgb(0.50, 0.54, 0.62)); stroke(ctx, s2, ink, 0.5)
        }
        line(ctx, (0, 15.4), (36, 15.4), rgb(1, 1, 1, 0.9), 0.9)
        line(ctx, (0, 12.2), (36, 12.2), ink, 0.7)
        line(ctx, (0, 3.5), (36, 3.5), ink, 0.7)
        line(ctx, (0, 0.4), (36, 0.4), ink, 0.8)
        rivets(ctx, [(6, 14), (18, 14), (30, 14), (12, 1.8), (24, 1.8)], r: 0.9)
    }

    static func drawBedrockTile(_ ctx: CGContext) {
        let beam = rect(0, 0.5, 36, 15)
        hazard(ctx, beam, from: 0, to: 36, y0: 0.5, y1: 15.5, width: 6, a: rgb(0.88, 0.68, 0.14), b: rgb(0.16, 0.17, 0.22))
        fill(ctx, rect(0, 11.8, 36, 3.7), rgb(0.78, 0.82, 0.90))
        line(ctx, (0, 15.2), (36, 15.2), rgb(1, 1, 1), 0.9)
        stroke(ctx, beam, ink, 0.8)
        rivets(ctx, [(9, 13.5), (27, 13.5)], r: 1.0)
    }

    static func drawGirderCut(_ ctx: CGContext, rightSide: Bool) {
        // Sheared deck lip with glowing plasma-cut edge
        let body = rect(0, 0.4, 18, 15.2)
        linear(ctx, body, [rgb(0.85, 0.88, 0.94), rgb(0.32, 0.35, 0.42)], CGPoint(x: 9, y: 15.6), CGPoint(x: 9, y: 0.4))
        fill(ctx, rect(0, 3.5, 18, 8.7), rgb(0.20, 0.22, 0.28))
        stroke(ctx, body, ink, 0.8)
        let edgeX: CGFloat = rightSide ? 1.5 : 16.5
        line(ctx, (edgeX, 0.5), (edgeX, 15.5), rgb(1.0, 0.62, 0.14), 2.6)
        line(ctx, (edgeX, 1.5), (edgeX, 14.5), rgb(1.0, 0.96, 0.72), 1.1)
    }

    static func drawCutGlow(_ ctx: CGContext) {
        radial(ctx, [rgb(1, 0.82, 0.35, 0.95), rgb(1, 0.35, 0.05, 0)], center: CGPoint(x: 18, y: 10), radius: 14)
    }

    static func drawLadderSeg(_ ctx: CGContext) {
        for rx in [4.0 as CGFloat, 25.0] {
            let rail = rect(rx, 0, 3.2, 32)
            linear(ctx, rail, [rgb(0.92, 0.95, 1.0), rgb(0.45, 0.50, 0.58)], CGPoint(x: rx, y: 0), CGPoint(x: rx + 3.2, y: 0))
            stroke(ctx, rail, ink, 0.6)
        }
        for ry in [4.0 as CGFloat, 14.5, 25.0] {
            let rung = rect(6.2, ry, 19.6, 3.2, r: 1.0)
            linear(ctx, rung, [rgb(1, 1, 1), rgb(0.55, 0.60, 0.68)], CGPoint(x: 16, y: ry + 3.2), CGPoint(x: 16, y: ry))
            stroke(ctx, rung, ink, 0.7)
        }
    }

    // MARK: - FX & UI

    static func drawDot(_ ctx: CGContext) {
        radial(ctx, [rgb(1, 1, 1, 1), rgb(1, 1, 1, 0.55), rgb(1, 1, 1, 0)],
               center: CGPoint(x: 0.5, y: 0.5), radius: 0.5, locations: [0, 0.35, 1])
    }

    static func drawSpark(_ ctx: CGContext) {
        radial(ctx, [rgb(1, 1, 1, 1), rgb(1, 1, 1, 0)], center: CGPoint(x: 2, y: 0.5), radius: 2, clip: rect(0, 0, 4, 1, r: 0.5))
    }

    static func drawSmoke(_ ctx: CGContext) {
        var r = SplitMix(seed: 19)
        for _ in 0..<8 {
            let x = 0.35 + CGFloat(r.unit()) * 0.3, y = 0.35 + CGFloat(r.unit()) * 0.3
            let rad = 0.2 + CGFloat(r.unit()) * 0.18
            radial(ctx, [rgb(1, 1, 1, 0.18), rgb(1, 1, 1, 0)], center: CGPoint(x: x, y: y), radius: rad)
        }
    }

    static func drawRing(_ ctx: CGContext) {
        let r: CGFloat = 0.44
        stroke(ctx, circle(0.5, 0.5, r), rgb(1, 1, 1, 0.9), 0.055)
        stroke(ctx, circle(0.5, 0.5, r), rgb(1, 1, 1, 0.25), 0.12)
    }

    static func drawFlare(_ ctx: CGContext) {
        radial(ctx, [rgb(1, 1, 1, 1), rgb(1, 1, 1, 0)], center: CGPoint(x: 0.5, y: 0.5), radius: 0.45)
        line(ctx, (0.04, 0.5), (0.96, 0.5), rgb(1, 1, 1, 0.85), 0.03)
        line(ctx, (0.5, 0.14), (0.5, 0.86), rgb(1, 1, 1, 0.85), 0.025)
    }

    static func drawBolt(_ ctx: CGContext) {
        fill(ctx, rect(0, 0.2, 4, 0.6, r: 0.3), rgb(1, 1, 1, 0.95))
    }

    static func drawDebris(_ ctx: CGContext, seed: Int) {
        var r = SplitMix(seed: UInt64(seed + 53))
        var pts: [(CGFloat, CGFloat)] = []
        let n = 4 + seed % 3
        for k in 0..<n {
            let a = CGFloat(k) / CGFloat(n) * 2 * .pi + CGFloat(r.unit()) * 0.5
            let rad = 3.5 + CGFloat(r.unit()) * 5.5
            pts.append((10 + cos(a) * rad, 10 + sin(a) * rad * 0.72))
        }
        let p = path(pts)
        linear(ctx, p, [rgb(0.45, 0.88, 1.0), rgb(0.16, 0.32, 0.56)], CGPoint(x: 4, y: 16), CGPoint(x: 16, y: 4))
        stroke(ctx, p, ink, 0.9)
    }

    // MARK: - Title Logo

    static func drawLogo(_ ctx: CGContext) {
        // Riveted orbital bulkhead bar
        let beam = rect(140, 26, 920, 36, r: 6)
        linear(ctx, beam, [rgb(0.22, 0.62, 0.96), rgb(0.08, 0.24, 0.56), rgb(0.04, 0.12, 0.30)],
               CGPoint(x: 140, y: 62), CGPoint(x: 140, y: 26))
        stroke(ctx, beam, rgb(0.03, 0.04, 0.06), 3.0)
        for i in 0..<9 { rivets(ctx, [(190 + CGFloat(i) * 102, 44)], r: 5.5) }

        var fontSize: CGFloat = 178
        var kern: CGFloat = 8
        var ctLine: CTLine
        var w: Double = 0
        repeat {
            let font = CTFontCreateWithName("AvenirNextCondensed-Heavy" as CFString, fontSize, nil)
            let attr = NSAttributedString(string: "MONSTERS", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTKernAttributeName as String): kern
            ])
            ctLine = CTLineCreateWithAttributedString(attr)
            w = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
            if w <= 1040 { break }
            fontSize -= 6
            kern = max(4, kern - 0.5)
        } while fontSize > 110
        let origin = CGPoint(x: (1200 - CGFloat(w)) / 2, y: 84)

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.setLineJoin(.round)
        ctx.setTextDrawingMode(.stroke)
        ctx.setLineWidth(20)
        ctx.setStrokeColor(rgb(0.18, 0.92, 0.45, 0.30))
        ctx.textPosition = origin
        CTLineDraw(ctLine, ctx)
        ctx.setLineWidth(10)
        ctx.setStrokeColor(rgb(0.04, 0.03, 0.05, 1))
        ctx.textPosition = origin
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.setTextDrawingMode(.clip)
        ctx.textPosition = origin
        CTLineDraw(ctLine, ctx)
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [rgb(1, 0.98, 0.92), rgb(0.35, 0.96, 1.0), rgb(0.14, 0.72, 0.45), rgb(0.96, 0.25, 0.28), rgb(1, 0.85, 0.38)] as CFArray,
                           locations: [0, 0.30, 0.50, 0.72, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 250), end: CGPoint(x: 0, y: 78), options: [])
        ctx.setFillColor(rgb(0.03, 0.04, 0.06, 0.35))
        ctx.fill(CGRect(x: 0, y: 152, width: 1200, height: 3.5))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.setTextDrawingMode(.stroke)
        ctx.setLineWidth(1.8)
        ctx.setStrokeColor(rgb(1, 0.98, 0.92, 0.8))
        ctx.textPosition = origin
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
