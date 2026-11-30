import AppKit
import Foundation
import Metal
import MetalKit
import MonstersCore
import simd

@MainActor
public final class MetalRenderer: NSObject {
    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue

    private let sceneTexture: MTLTexture
    private let scenePipeline: MTLRenderPipelineState
    private let postPipeline: MTLRenderPipelineState

    private var sceneVertices: [SceneVertex] = []
    private var startTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    public var displayMode: DisplayMode = .phosphorHD
    public var isMuted: Bool = false
    public var activeGlyphStyle: InputGlyphStyle = .keyboardMouse
    public var connectedControllerName: String?
    public var mouseTargetLogical: Vec2?

    public init?(device: MTLDevice, colorPixelFormat: MTLPixelFormat) {
        self.device = device
        guard let queue = device.makeCommandQueue() else { return nil }
        self.commandQueue = queue

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: MetalShaderSource.source, options: nil)
        } catch {
            NSLog("Monsters Metal shader compile error: \(error)")
            return nil
        }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: 1440,
            height: 1536,
            mipmapped: false
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        texDesc.storageMode = .private
        guard let offscreenTex = device.makeTexture(descriptor: texDesc) else { return nil }
        self.sceneTexture = offscreenTex

        let sceneDesc = MTLRenderPipelineDescriptor()
        sceneDesc.vertexFunction = library.makeFunction(name: "sceneVertex")
        sceneDesc.fragmentFunction = library.makeFunction(name: "sceneFragment")
        sceneDesc.colorAttachments[0].pixelFormat = .rgba16Float
        sceneDesc.colorAttachments[0].isBlendingEnabled = true
        sceneDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        sceneDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        sceneDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        sceneDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

        let postDesc = MTLRenderPipelineDescriptor()
        postDesc.vertexFunction = library.makeFunction(name: "postVertex")
        postDesc.fragmentFunction = library.makeFunction(name: "postFragment")
        postDesc.colorAttachments[0].pixelFormat = colorPixelFormat

        do {
            self.scenePipeline = try device.makeRenderPipelineState(descriptor: sceneDesc)
            self.postPipeline = try device.makeRenderPipelineState(descriptor: postDesc)
        } catch {
            NSLog("Monsters pipeline creation error: \(error)")
            return nil
        }

        super.init()
        sceneVertices.reserveCapacity(16_000)
    }

    public static func playfieldRect(in bounds: CGRect) -> CGRect {
        guard bounds.width > 0 && bounds.height > 0 else { return .zero }
        let targetAspect: CGFloat = 15.0 / 16.0
        let viewAspect = bounds.width / bounds.height
        if viewAspect > targetAspect {
            let h = bounds.height
            let w = h * targetAspect
            return CGRect(x: bounds.midX - w * 0.5, y: bounds.minY, width: w, height: h)
        } else {
            let w = bounds.width
            let h = w / targetAspect
            return CGRect(x: bounds.minX, y: bounds.midY - h * 0.5, width: w, height: h)
        }
    }

    public func render(engine: GameEngine, in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let renderPassDesc = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }

        let now = Float(CFAbsoluteTimeGetCurrent() - startTime)
        buildFrameGeometry(engine: engine, time: now)

        let pass1Desc = MTLRenderPassDescriptor()
        pass1Desc.colorAttachments[0].texture = sceneTexture
        pass1Desc.colorAttachments[0].loadAction = .clear
        let sky = engine.levelConfig.palette.sky
        pass1Desc.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(sky.r),
            green: Double(sky.g),
            blue: Double(sky.b),
            alpha: 1.0
        )
        pass1Desc.colorAttachments[0].storeAction = .store

        if let enc1 = commandBuffer.makeRenderCommandEncoder(descriptor: pass1Desc) {
            if !sceneVertices.isEmpty {
                enc1.setRenderPipelineState(scenePipeline)
                let byteLen = sceneVertices.count * MemoryLayout<SceneVertex>.stride
                if let vb = device.makeBuffer(bytes: sceneVertices, length: byteLen, options: .storageModeShared) {
                    enc1.setVertexBuffer(vb, offset: 0, index: 0)
                    enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: sceneVertices.count)
                }
            }
            enc1.endEncoding()
        }

        if let enc2 = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDesc) {
            let drawableSize = view.drawableSize
            let pf = Self.playfieldRect(in: CGRect(origin: .zero, size: drawableSize))
            let destRect = SIMD4<Float>(
                Float(pf.minX / max(1, drawableSize.width)),
                Float(pf.minY / max(1, drawableSize.height)),
                Float(pf.width / max(1, drawableSize.width)),
                Float(pf.height / max(1, drawableSize.height))
            )
            let isHit: Float
            if case .playerHit = engine.phase {
                isHit = 0.78
            } else if engine.isLowOxygen && Int(now * 6.0) % 2 == 0 {
                isHit = 0.25
            } else {
                isHit = 0.0
            }
            var uniforms = PostUniforms(
                destRect: destRect,
                displayMode: Int32(displayMode.rawValue),
                time: now,
                flash: isHit
            )
            enc2.setRenderPipelineState(postPipeline)
            enc2.setFragmentTexture(sceneTexture, index: 0)
            enc2.setFragmentBytes(&uniforms, length: MemoryLayout<PostUniforms>.stride, index: 0)
            enc2.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc2.endEncoding()
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Scene Construction

    private func buildFrameGeometry(engine: GameEngine, time: Float) {
        sceneVertices.removeAll(keepingCapacity: true)

        let palette = engine.levelConfig.palette
        let shakeMag = Float(engine.screenShake)
        let shakeX = shakeMag > 0.05 ? sinf(time * 95.0) * shakeMag : 0
        let shakeY = shakeMag > 0.05 ? cosf(time * 112.0) * shakeMag * 0.7 : 0
        let shake = SIMD2<Float>(shakeX, shakeY)

        // 1. Girders & Ladders
        drawGirders(engine: engine, palette: palette, shake: shake)
        drawLadders(engine: engine, palette: palette, shake: shake)

        // 2. Monsters (trapped drawn slightly inside girder hole)
        for monster in engine.monsters {
            drawMonster(monster, shake: shake, time: time)
        }

        // 3. Player Space Explorer
        switch engine.phase {
        case .playing, .levelIntro, .levelClear:
            let blinkHide = engine.player.invulnTimer > 0 && Int(time * 14.0) % 2 == 0
            if !blinkHide {
                drawPlayer(engine.player, palette: palette, shake: shake, scale: 1.0)
            }
        default:
            break
        }

        // 4. Subtle mouse target reticle during play
        if case .playing = engine.phase, !engine.isPaused, let mt = mouseTargetLogical, activeGlyphStyle == .keyboardMouse {
            let tx = Float(mt.x)
            let ty = Float(mt.y)
            let col = palette.hudAccent.withAlpha(0.35)
            addLine(a: SIMD2<Float>(tx - 7, ty), b: SIMD2<Float>(tx + 7, ty), thickness: 1.4, color: col)
            addLine(a: SIMD2<Float>(tx, ty - 7), b: SIMD2<Float>(tx, ty + 7), thickness: 1.4, color: col)
        }

        // 5. Sparks & Floating Popups
        drawSparks(engine: engine, shake: shake)
        drawFloatingScores(engine: engine, shake: shake)

        // 6. Top & Bottom HUD
        drawHUD(engine: engine, palette: palette, time: time)

        // 7. Overlays
        switch engine.phase {
        case .title:
            drawTitleOverlay(engine: engine, palette: palette, time: time)
        case .levelIntro:
            ArcadeFont.emit("LEVEL \(engine.level)", x: 360, y: 270, pixelSize: 4.0, align: .center, color: palette.hudAccent.scaled(1.25)) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit("DIG TRAPS & DROP MONSTERS!", x: 360, y: 318, pixelSize: 2.0, align: .center, color: ColorRGBA.white) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        case let .levelClear(bonus):
            drawLevelClearOverlay(bonus: bonus, palette: palette)
        case let .highScoreEntry(state):
            drawHighScoreEntryOverlay(state: state, palette: palette, time: time)
        case .gameOver:
            drawGameOverOverlay(engine: engine, palette: palette, time: time)
        default:
            break
        }

        if engine.isPaused {
            drawPauseOverlay(engine: engine, palette: palette)
        }
    }

    private func drawGirders(engine: GameEngine, palette: LevelPalette, shake: SIMD2<Float>) {
        let cw = Float(ArenaSpec.colWidth)
        let gh = Float(ArenaSpec.girderThickness)
        let mainCol = palette.girderMain.scaled(1.08)
        let hiCol = palette.girderHighlight.scaled(1.18)

        for floor in 0..<ArenaSpec.floors {
            let fy = Float(ArenaSpec.floorY(floor)) + shake.y
            for col in 0..<ArenaSpec.cols {
                let tile = engine.girders[floor][col]
                let x = Float(ArenaSpec.marginX) + Float(col) * cw + shake.x

                if tile.isOpen {
                    // Clean hole edges showing cut girder ends
                    addRect(x: x, y: fy, w: 3.0, h: gh, color: hiCol)
                    addRect(x: x + cw - 3.0, y: fy, w: 3.0, h: gh, color: hiCol)
                } else {
                    // Solid steel girder beam + top flange + cross-truss
                    let alpha: Float = tile.isPartiallyDug ? Float(1.0 - tile.digProgress * 0.65) : 1.0
                    addRect(x: x, y: fy, w: cw, h: 3.0, color: hiCol.withAlpha(alpha))
                    addRect(x: x, y: fy + gh - 3.0, w: cw, h: 3.0, color: mainCol.withAlpha(alpha))
                    addLine(a: SIMD2<Float>(x + 2, fy + 2), b: SIMD2<Float>(x + cw - 2, fy + gh - 2), thickness: 2.0, color: mainCol.withAlpha(alpha * 0.85))
                    addLine(a: SIMD2<Float>(x + cw - 2, fy + 2), b: SIMD2<Float>(x + 2, fy + gh - 2), thickness: 2.0, color: mainCol.withAlpha(alpha * 0.85))

                    // Digging crack progress overlay
                    if tile.isPartiallyDug {
                        let gapW = Float(tile.digProgress) * (cw - 6.0)
                        addRect(x: x + (cw - gapW) * 0.5, y: fy + 1, w: gapW, h: gh - 2, color: palette.sky)
                    }
                }
            }
        }
    }

    private func drawLadders(engine: GameEngine, palette: LevelPalette, shake: SIMD2<Float>) {
        let railCol = palette.ladderColor.scaled(1.15)
        let rungCol = palette.ladderRung.scaled(1.15)
        let halfW: Float = 10.0

        for gap in 0..<engine.levelConfig.ladders.count {
            let yTop = Float(ArenaSpec.floorY(gap)) + shake.y
            let yBot = Float(ArenaSpec.floorY(gap + 1)) + shake.y
            for col in engine.levelConfig.ladders[gap] {
                let cx = Float(ArenaSpec.colCenterX(col)) + shake.x
                addLine(a: SIMD2<Float>(cx - halfW, yTop), b: SIMD2<Float>(cx - halfW, yBot), thickness: 2.8, color: railCol)
                addLine(a: SIMD2<Float>(cx + halfW, yTop), b: SIMD2<Float>(cx + halfW, yBot), thickness: 2.8, color: railCol)

                let rungCount = 6
                for r in 1...rungCount {
                    let ry = yTop + (yBot - yTop) * (Float(r) / Float(rungCount + 1))
                    addLine(a: SIMD2<Float>(cx - halfW, ry), b: SIMD2<Float>(cx + halfW, ry), thickness: 2.4, color: rungCol)
                }
            }
        }
    }

    private func drawPlayer(_ player: Player, palette: LevelPalette, shake: SIMD2<Float>, scale: Float) {
        let cx = Float(player.pos.x) + shake.x
        let cy = Float(player.pos.y) - 17.0 * scale + shake.y // feet rest on girder top!
        let suit = ColorRGBA.white.scaled(1.2)
        let visor = ColorRGBA(hex: 0x38F6FF).scaled(1.25)
        let pack = palette.hudPrimary.scaled(1.15)

        // Helmet & visor
        addDisc(center: SIMD2<Float>(cx, cy - 10 * scale), radius: 7.5 * scale, segments: 12, color: suit)
        let visorX = cx + Float(player.facing) * 2.0 * scale - 3.5 * scale
        addRect(x: visorX, y: cy - 12.5 * scale, w: 7.0 * scale, h: 4.5 * scale, color: visor)

        // Torso & backpack
        addRect(x: cx - 5.5 * scale, y: cy - 3 * scale, w: 11 * scale, h: 12 * scale, color: suit)
        addRect(x: cx - Float(player.facing) * 7.5 * scale - 2 * scale, y: cy - 2 * scale, w: 4 * scale, h: 9 * scale, color: pack)

        // Animated legs
        let stride = sinf(Float(player.animPhase)) * 4.5 * scale
        addLine(a: SIMD2<Float>(cx - 2.5 * scale, cy + 9 * scale), b: SIMD2<Float>(cx - 3.5 * scale - stride, cy + 17 * scale), thickness: 2.8 * scale, color: suit)
        addLine(a: SIMD2<Float>(cx + 2.5 * scale, cy + 9 * scale), b: SIMD2<Float>(cx + 3.5 * scale + stride, cy + 17 * scale), thickness: 2.8 * scale, color: suit)

        // Glowing Space Spade when digging or filling
        if case .none = player.action {
            // Neutral arm
            addLine(a: SIMD2<Float>(cx, cy), b: SIMD2<Float>(cx + Float(player.facing) * 8 * scale, cy + 5 * scale), thickness: 2.5 * scale, color: suit)
        } else {
            let swing = sinf(Float(player.animPhase)) * 5.0 * scale
            let hand = SIMD2<Float>(cx + Float(player.facing) * 10 * scale, cy + 4 * scale + swing)
            let tip = SIMD2<Float>(cx + Float(player.facing) * 14 * scale, cy + 16 * scale + swing * 0.5)
            addLine(a: SIMD2<Float>(cx, cy), b: hand, thickness: 2.5 * scale, color: suit)
            addLine(a: hand, b: tip, thickness: 2.6 * scale, color: ColorRGBA(hex: 0xFFE63B).scaled(1.3))
            addRect(x: tip.x - 4 * scale, y: tip.y - 2 * scale, w: 8 * scale, h: 5 * scale, color: visor)
        }
    }

    private func drawMonster(_ monster: Monster, shake: SIMD2<Float>, time: Float) {
        var cx = Float(monster.pos.x) + shake.x
        var cy = Float(monster.pos.y) - 16.0 + shake.y

        if case .trapped = monster.state {
            // Sunk into girder hole & wiggling frantically!
            cy = Float(monster.pos.y) + 2.0 + shake.y
            cx += sinf(time * 28.0 + Float(monster.id)) * 2.5
        } else if case .falling = monster.state {
            cy = Float(monster.pos.y) - 8.0 + shake.y
            cx += sinf(time * 24.0) * 2.0
        }

        let mainCol: ColorRGBA
        let accentCol: ColorRGBA
        switch monster.kind {
        case .red:
            mainCol = ColorRGBA(hex: 0xFF2840).scaled(1.22)
            accentCol = ColorRGBA(hex: 0xFFE63B).scaled(1.2)
        case .green:
            mainCol = ColorRGBA(hex: 0x22FF62).scaled(1.2)
            accentCol = ColorRGBA(hex: 0xFF3BF0).scaled(1.2)
        case .blue:
            mainCol = ColorRGBA(hex: 0x24C8FF).scaled(1.24)
            accentCol = ColorRGBA(hex: 0xFFE63B).scaled(1.25)
        }

        // Body silhouette
        addDisc(center: SIMD2<Float>(cx, cy), radius: 12.0, segments: 14, color: mainCol)
        addRect(x: cx - 10, y: cy + 2, w: 20, h: 9, color: mainCol)

        // Distinctive rank headgear: Red antennae, Green horns, Blue triple crown spikes
        switch monster.kind {
        case .red:
            addLine(a: SIMD2<Float>(cx - 5, cy - 10), b: SIMD2<Float>(cx - 8, cy - 17), thickness: 2.2, color: accentCol)
            addLine(a: SIMD2<Float>(cx + 5, cy - 10), b: SIMD2<Float>(cx + 8, cy - 17), thickness: 2.2, color: accentCol)
        case .green:
            addTriangle(SIMD2<Float>(cx - 10, cy - 6), SIMD2<Float>(cx - 14, cy - 18), SIMD2<Float>(cx - 4, cy - 10), color: accentCol)
            addTriangle(SIMD2<Float>(cx + 10, cy - 6), SIMD2<Float>(cx + 14, cy - 18), SIMD2<Float>(cx + 4, cy - 10), color: accentCol)
        case .blue:
            addTriangle(SIMD2<Float>(cx - 9, cy - 8), SIMD2<Float>(cx - 11, cy - 19), SIMD2<Float>(cx - 3, cy - 11), color: accentCol)
            addTriangle(SIMD2<Float>(cx - 3, cy - 11), SIMD2<Float>(cx, cy - 22), SIMD2<Float>(cx + 3, cy - 11), color: accentCol)
            addTriangle(SIMD2<Float>(cx + 3, cy - 11), SIMD2<Float>(cx + 11, cy - 19), SIMD2<Float>(cx + 9, cy - 8), color: accentCol)
        }

        // Eyes & teeth
        let look = Float(monster.dirX) * 1.5
        addRect(x: cx - 6 + look, y: cy - 5, w: 4.5, h: 5.0, color: ColorRGBA.white.scaled(1.3))
        addRect(x: cx + 1.5 + look, y: cy - 5, w: 4.5, h: 5.0, color: ColorRGBA.white.scaled(1.3))
        addRect(x: cx - 4.5 + look * 1.4, y: cy - 3.5, w: 2.2, h: 2.5, color: ColorRGBA(hex: 0x101020))
        addRect(x: cx + 3.0 + look * 1.4, y: cy - 3.5, w: 2.2, h: 2.5, color: ColorRGBA(hex: 0x101020))

        // Chittering teeth / feet
        let step = sinf(Float(monster.animPhase)) * 3.0
        addRect(x: cx - 6, y: cy + 3, w: 12, h: 2.5, color: accentCol)
        addRect(x: cx - 9 + step, y: cy + 11, w: 5, h: 5, color: accentCol)
        addRect(x: cx + 4 - step, y: cy + 11, w: 5, h: 5, color: accentCol)

        // Orbiting stars if stunned!
        if case .stunned = monster.state {
            for i in 0..<3 {
                let a = time * 8.0 + Float(i) * (2.0 * .pi / 3.0)
                let sx = cx + cosf(a) * 14.0
                let sy = cy - 17.0 + sinf(a) * 4.5
                addRect(x: sx - 2, y: sy - 2, w: 4, h: 4, color: ColorRGBA(hex: 0xFFE63B).scaled(1.35))
            }
        }
    }

    private func drawSparks(engine: GameEngine, shake: SIMD2<Float>) {
        for sp in engine.sparks {
            let alpha = Float(max(0.0, 1.0 - sp.age / sp.lifetime))
            let sz = Float(sp.size)
            addRect(
                x: Float(sp.pos.x) + shake.x - sz * 0.5,
                y: Float(sp.pos.y) + shake.y - sz * 0.5,
                w: sz,
                h: sz,
                color: sp.color.scaled(1.25, alpha: alpha)
            )
        }
    }

    private func drawFloatingScores(engine: GameEngine, shake: SIMD2<Float>) {
        for fs in engine.floatingScores {
            let alpha = Float(max(0.0, 1.0 - fs.age / fs.lifetime))
            ArcadeFont.emit(
                fs.text,
                x: Float(fs.pos.x) + shake.x,
                y: Float(fs.pos.y) + shake.y,
                pixelSize: 2.2,
                align: .center,
                color: fs.color.scaled(1.25, alpha: alpha)
            ) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }
    }

    private func drawHUD(engine: GameEngine, palette: LevelPalette, time: Float) {
        let p1 = palette.hudPrimary.scaled(1.15)
        let p2 = palette.hudAccent.scaled(1.15)

        // Top HUD Row
        ArcadeFont.emit("1UP", x: 30, y: 10, pixelSize: 2.0, align: .left, color: p1) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("\(engine.score)", x: 30, y: 30, pixelSize: 2.4, align: .left, color: ColorRGBA.white) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        ArcadeFont.emit("HIGH SCORE", x: 360, y: 10, pixelSize: 2.0, align: .center, color: p1) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("\(engine.highScore)", x: 360, y: 30, pixelSize: 2.4, align: .center, color: p2) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        ArcadeFont.emit("LEVEL \(engine.level)", x: 690, y: 10, pixelSize: 2.0, align: .right, color: p1) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        // Oxygen Bar
        let oxyColor: ColorRGBA
        if engine.isLowOxygen {
            oxyColor = (Int(time * 8.0) % 2 == 0) ? ColorRGBA(hex: 0xFF2840).scaled(1.3) : ColorRGBA(hex: 0xFFE63B)
        } else if engine.oxygenRatio < 0.45 {
            oxyColor = ColorRGBA(hex: 0xFFB81C).scaled(1.15)
        } else {
            oxyColor = ColorRGBA(hex: 0x38F6FF).scaled(1.15)
        }

        ArcadeFont.emit("OXYGEN \(Int(max(0, engine.oxygen)))", x: 240, y: 58, pixelSize: 1.7, align: .right, color: oxyColor) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        let barX: Float = 256
        let barY: Float = 59
        let barW: Float = 434
        let barH: Float = 10
        drawBoxBorder(x: barX, y: barY, w: barW, h: barH, thickness: 1.4, color: oxyColor.withAlpha(0.7))
        addRect(x: barX + 2, y: barY + 2, w: max(0, (barW - 4) * Float(engine.oxygenRatio)), h: barH - 4, color: oxyColor)

        // Bottom Reserve Lives & Extra Life Banner
        let reserve = max(0, engine.lives - 1)
        for i in 0..<min(5, reserve) {
            let p = Player(pos: Vec2(46 + Double(i) * 30, 732), floor: 5)
            drawPlayer(p, palette: palette, shake: .zero, scale: 0.62)
        }

        if engine.extraLifeFlashTimer > 0 && Int(time * 8.0) % 2 == 0 {
            ArcadeFont.emit("EXTRA LIFE!", x: 360, y: 84, pixelSize: 2.6, align: .center, color: ColorRGBA(hex: 0xFFE63B).scaled(1.3)) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }

        // Bottom Status Strip
        let padLabel = connectedControllerName.map { "PAD: \($0.uppercased())" } ?? "KB + MOUSE"
        ArcadeFont.emit(padLabel, x: 16, y: 752, pixelSize: 1.4, align: .left, color: ColorRGBA(r: 0.72, g: 0.80, b: 0.92, a: 0.65)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        let rightBadge = (isMuted ? "MUTED | " : "") + displayMode.title.uppercased()
        ArcadeFont.emit(rightBadge, x: 704, y: 752, pixelSize: 1.4, align: .right, color: ColorRGBA(r: 0.72, g: 0.80, b: 0.92, a: 0.65)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
    }

    private func drawLevelClearOverlay(bonus: OxygenBonusState, palette: LevelPalette) {
        addRect(x: 130, y: 245, w: 460, h: 170, color: ColorRGBA(r: 0.01, g: 0.02, b: 0.06, a: 0.88))
        drawBoxBorder(x: 130, y: 245, w: 460, h: 170, thickness: 2.2, color: palette.hudAccent)

        ArcadeFont.emit("LEVEL CLEAR!", x: 360, y: 272, pixelSize: 3.4, align: .center, color: ColorRGBA(hex: 0xFFE63B).scaled(1.2)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("OXYGEN BONUS  +\(bonus.pointsAdded)", x: 360, y: 332, pixelSize: 2.2, align: .center, color: ColorRGBA(hex: 0x38F6FF)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("REMAINING OXYGEN  \(bonus.remainingOxygen)", x: 360, y: 368, pixelSize: 1.8, align: .center, color: ColorRGBA.white) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
    }

    private func drawTitleOverlay(engine: GameEngine, palette: LevelPalette, time: Float) {
        addRect(x: 68, y: 92, w: 584, h: 552, color: ColorRGBA(r: 0.01, g: 0.015, b: 0.04, a: 0.82))
        drawBoxBorder(x: 68, y: 92, w: 584, h: 552, thickness: 2.0, color: palette.girderHighlight.withAlpha(0.8))

        ArcadeFont.emit("MONSTERS", x: 360, y: 118, pixelSize: 7.2, align: .center, color: ColorRGBA(hex: 0xFF3144).scaled(1.22)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("SPACE PANIC EDITION", x: 360, y: 180, pixelSize: 2.0, align: .center, color: palette.hudAccent) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        ArcadeFont.emit("RED 1 FLOOR:100   GREEN 2 FLOORS:400   BLUE 3 FLOORS:900", x: 360, y: 214, pixelSize: 1.4, align: .center, color: ColorRGBA(hex: 0xFFE63B)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        ArcadeFont.emit("HIGH SCORES", x: 360, y: 250, pixelSize: 2.4, align: .center, color: palette.girderHighlight) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        for (idx, entry) in engine.highScoreStore.entries.enumerated() {
            let rowY = 286 + Float(idx) * 26
            let col = idx == 0 ? ColorRGBA(hex: 0xFFE63B).scaled(1.15) : ColorRGBA(hex: 0xD8E4FF)
            ArcadeFont.emit("\(idx + 1).", x: 168, y: rowY, pixelSize: 2.0, align: .left, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit(entry.initials, x: 224, y: rowY, pixelSize: 2.0, align: .left, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit("\(entry.score)", x: 472, y: rowY, pixelSize: 2.0, align: .right, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit("L\(entry.level)", x: 552, y: rowY, pixelSize: 1.85, align: .right, color: palette.hudPrimary) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }

        if Int(time * 2.4) % 2 == 0 {
            let prompt: String
            switch activeGlyphStyle {
            case .playStation: prompt = "PRESS CROSS (X) TO START"
            case .xbox:        prompt = "PRESS A TO START"
            case .keyboardMouse: prompt = "CLICK OR PRESS SPACE TO START"
            }
            ArcadeFont.emit(prompt, x: 360, y: 534, pixelSize: 2.4, align: .center, color: ColorRGBA.white.scaled(1.2)) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }

        ArcadeFont.emit("DIG HOLES, LURE MONSTERS IN, FILL TO DROP THEM!", x: 360, y: 574, pixelSize: 1.5, align: .center, color: palette.hudAccent) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("P PAUSE   G DISPLAY MODE   M MUTE   F FULLSCREEN", x: 360, y: 602, pixelSize: 1.4, align: .center, color: ColorRGBA(hex: 0x99B2D9)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
    }

    private func drawHighScoreEntryOverlay(state: HighScoreEntryState, palette: LevelPalette, time: Float) {
        addRect(x: 90, y: 185, w: 540, h: 330, color: ColorRGBA(r: 0.01, g: 0.02, b: 0.05, a: 0.90))
        drawBoxBorder(x: 90, y: 185, w: 540, h: 330, thickness: 2.2, color: ColorRGBA(hex: 0xFFE63B))

        ArcadeFont.emit("NEW HIGH SCORE!", x: 360, y: 215, pixelSize: 3.3, align: .center, color: ColorRGBA(hex: 0xFFE63B).scaled(1.2)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("SCORE \(state.score)   LEVEL \(state.level)", x: 360, y: 262, pixelSize: 2.1, align: .center, color: palette.hudAccent) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("ENTER YOUR INITIALS", x: 360, y: 304, pixelSize: 2.0, align: .center, color: ColorRGBA.white) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        let blink = Int(time * 5.0) % 2 == 0
        for slot in 0..<3 {
            let cx = 278 + Float(slot) * 82
            let ch = String(HighScoreEntryState.alphabet[state.letters[slot]])
            let isActive = slot == state.activeSlot
            let col = isActive ? ColorRGBA(hex: 0xFFE63B).scaled(1.3) : ColorRGBA.white
            if isActive {
                drawBoxBorder(x: cx - 28, y: 344, w: 56, h: 60, thickness: 2.2, color: blink ? palette.hudAccent : ColorRGBA(hex: 0xFFE63B))
            }
            ArcadeFont.emit(ch, x: cx, y: 356, pixelSize: 5.0, align: .center, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }

        let hint: String
        switch activeGlyphStyle {
        case .playStation:   hint = "D-PAD LETTER/SLOT   CROSS NEXT   CIRCLE BACK"
        case .xbox:          hint = "D-PAD LETTER/SLOT   A NEXT   B BACK"
        case .keyboardMouse: hint = "TYPE INITIALS OR ARROWS + RETURN TO SAVE"
        }
        ArcadeFont.emit(hint, x: 360, y: 462, pixelSize: 1.4, align: .center, color: ColorRGBA(hex: 0x99B2D9)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
    }

    private func drawGameOverOverlay(engine: GameEngine, palette: LevelPalette, time: Float) {
        addRect(x: 80, y: 120, w: 560, h: 460, color: ColorRGBA(r: 0.01, g: 0.02, b: 0.05, a: 0.88))
        drawBoxBorder(x: 80, y: 120, w: 560, h: 460, thickness: 2.2, color: palette.hudPrimary)

        ArcadeFont.emit("GAME OVER", x: 360, y: 150, pixelSize: 4.8, align: .center, color: palette.hudPrimary.scaled(1.2)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
        ArcadeFont.emit("FINAL SCORE \(engine.score)   LEVEL \(engine.level)", x: 360, y: 206, pixelSize: 2.1, align: .center, color: ColorRGBA(hex: 0xFFE63B)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        ArcadeFont.emit("HIGH SCORES", x: 360, y: 248, pixelSize: 2.2, align: .center, color: palette.hudAccent) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        for (idx, entry) in engine.highScoreStore.entries.enumerated() {
            let rowY = 280 + Float(idx) * 25
            let col = entry.score == engine.score ? ColorRGBA(hex: 0xFFE63B).scaled(1.2) : ColorRGBA(hex: 0xD8E4FF)
            ArcadeFont.emit("\(idx + 1).", x: 174, y: rowY, pixelSize: 1.9, align: .left, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit(entry.initials, x: 228, y: rowY, pixelSize: 1.9, align: .left, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit("\(entry.score)", x: 468, y: rowY, pixelSize: 1.9, align: .right, color: col) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
            ArcadeFont.emit("L\(entry.level)", x: 544, y: rowY, pixelSize: 1.8, align: .right, color: palette.hudPrimary) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }

        if Int(time * 2.4) % 2 == 0 {
            let prompt: String
            switch activeGlyphStyle {
            case .playStation:   prompt = "PRESS CROSS (X) TO PLAY AGAIN"
            case .xbox:          prompt = "PRESS A TO PLAY AGAIN"
            case .keyboardMouse: prompt = "CLICK OR PRESS SPACE TO PLAY AGAIN"
            }
            ArcadeFont.emit(prompt, x: 360, y: 522, pixelSize: 2.3, align: .center, color: ColorRGBA.white.scaled(1.2)) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }
    }

    private func drawPauseOverlay(engine: GameEngine, palette: LevelPalette) {
        addRect(x: 0, y: 0, w: Float(ArenaSpec.width), h: Float(ArenaSpec.height), color: ColorRGBA(r: 0, g: 0, b: 0, a: 0.56))
        addRect(x: 70, y: 195, w: 580, h: 350, color: ColorRGBA(r: 0.02, g: 0.03, b: 0.08, a: 0.94))
        drawBoxBorder(x: 70, y: 195, w: 580, h: 350, thickness: 2.2, color: palette.hudAccent)

        ArcadeFont.emit("PAUSED", x: 360, y: 224, pixelSize: 4.5, align: .center, color: ColorRGBA(hex: 0xFFE63B).scaled(1.2)) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }

        let lines: [String]
        switch activeGlyphStyle {
        case .playStation:
            lines = [
                "STICKS / D-PAD : WALK & CLIMB",
                "SQUARE / L1 / L2 : DIG   CIRCLE / R1 / R2 : FILL",
                "CROSS : SMART DIG / FILL",
                "OPTIONS : RESUME   G : DISPLAY MODE",
                "M : MUTE   F : FULLSCREEN"
            ]
        case .xbox:
            lines = [
                "STICKS / D-PAD : WALK & CLIMB",
                "X / LB / LT : DIG   B / RB / RT : FILL",
                "A : SMART DIG / FILL",
                "MENU : RESUME   G : DISPLAY MODE",
                "M : MUTE   F : FULLSCREEN"
            ]
        case .keyboardMouse:
            lines = [
                "ARROWS / WASD / MOUSE : WALK & CLIMB",
                "SPACE / LEFT CLICK : SMART DIG / FILL",
                "J / Q : DIG   K / E / RIGHT CLICK : FILL",
                "G : DISPLAY MODE  (\(displayMode.title.uppercased()))",
                "P / ESC : RESUME   M : MUTE"
            ]
        }

        for (idx, line) in lines.enumerated() {
            ArcadeFont.emit(line, x: 360, y: 294 + Float(idx) * 34, pixelSize: 1.6, align: .center, color: ColorRGBA(hex: 0xD8E4FF)) { rx, ry, rw, rh, c in
                self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
            }
        }

        ArcadeFont.emit("LEVEL \(engine.level)   SCORE \(engine.score)", x: 360, y: 496, pixelSize: 2.0, align: .center, color: palette.hudPrimary) { rx, ry, rw, rh, c in
            self.addRect(x: rx, y: ry, w: rw, h: rh, color: c)
        }
    }

    // MARK: - Low-Level Geometry

    private func addRect(x: Float, y: Float, w: Float, h: Float, color: ColorRGBA) {
        let c = SIMD4<Float>(color.r, color.g, color.b, color.a)
        let p0 = SIMD2<Float>(x, y)
        let p1 = SIMD2<Float>(x + w, y)
        let p2 = SIMD2<Float>(x + w, y + h)
        let p3 = SIMD2<Float>(x, y + h)
        sceneVertices.append(SceneVertex(pos: p0, color: c))
        sceneVertices.append(SceneVertex(pos: p1, color: c))
        sceneVertices.append(SceneVertex(pos: p2, color: c))
        sceneVertices.append(SceneVertex(pos: p0, color: c))
        sceneVertices.append(SceneVertex(pos: p2, color: c))
        sceneVertices.append(SceneVertex(pos: p3, color: c))
    }

    private func addQuad(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>, color: ColorRGBA) {
        let col = SIMD4<Float>(color.r, color.g, color.b, color.a)
        sceneVertices.append(SceneVertex(pos: a, color: col))
        sceneVertices.append(SceneVertex(pos: b, color: col))
        sceneVertices.append(SceneVertex(pos: c, color: col))
        sceneVertices.append(SceneVertex(pos: a, color: col))
        sceneVertices.append(SceneVertex(pos: c, color: col))
        sceneVertices.append(SceneVertex(pos: d, color: col))
    }

    private func addTriangle(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, color: ColorRGBA) {
        let col = SIMD4<Float>(color.r, color.g, color.b, color.a)
        sceneVertices.append(SceneVertex(pos: a, color: col))
        sceneVertices.append(SceneVertex(pos: b, color: col))
        sceneVertices.append(SceneVertex(pos: c, color: col))
    }

    private func addLine(a: SIMD2<Float>, b: SIMD2<Float>, thickness: Float, color: ColorRGBA) {
        let delta = b - a
        let len = simd_length(delta)
        guard len > 0.001 else { return }
        let dir = delta / len
        let normal = SIMD2<Float>(-dir.y, dir.x) * (thickness * 0.5)
        addQuad(a + normal, b + normal, b - normal, a - normal, color: color)
    }

    private func addDisc(center: SIMD2<Float>, radius: Float, segments: Int, color: ColorRGBA) {
        for i in 0..<segments {
            let a0 = (Float(i) / Float(segments)) * 2.0 * .pi
            let a1 = (Float(i + 1) / Float(segments)) * 2.0 * .pi
            let p0 = center + SIMD2<Float>(cosf(a0), sinf(a0)) * radius
            let p1 = center + SIMD2<Float>(cosf(a1), sinf(a1)) * radius
            addTriangle(center, p0, p1, color: color)
        }
    }

    private func drawBoxBorder(x: Float, y: Float, w: Float, h: Float, thickness: Float, color: ColorRGBA) {
        addLine(a: SIMD2<Float>(x, y), b: SIMD2<Float>(x + w, y), thickness: thickness, color: color)
        addLine(a: SIMD2<Float>(x + w, y), b: SIMD2<Float>(x + w, y + h), thickness: thickness, color: color)
        addLine(a: SIMD2<Float>(x + w, y + h), b: SIMD2<Float>(x, y + h), thickness: thickness, color: color)
        addLine(a: SIMD2<Float>(x, y + h), b: SIMD2<Float>(x, y), thickness: thickness, color: color)
    }
}
