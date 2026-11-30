import AppKit
import CoreGraphics
import Foundation
import Metal
import MetalKit
import MonstersCore
import simd

@MainActor
public final class MetalRenderer: NSObject {
    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue

    // Offscreen HDR + Separable Bloom Pyramid
    private let sceneTexture: MTLTexture
    private let bloomHalfTexture: MTLTexture
    private let bloomPingTexture: MTLTexture
    private let bloomPongTexture: MTLTexture

    // Pipelines
    private let backdropPipeline: MTLRenderPipelineState
    private let litSpritePipeline: MTLRenderPipelineState
    private let additivePipeline: MTLRenderPipelineState
    private let uiPanelPipeline: MTLRenderPipelineState
    private let textPipeline: MTLRenderPipelineState
    private let bloomExtractPipeline: MTLRenderPipelineState
    private let bloomBlurPipeline: MTLRenderPipelineState
    private let postPipeline: MTLRenderPipelineState

    // Procedural PBR Atlas & Retina Typography
    private let atlas: SpriteAtlasBuilder
    private let textCache: TextAtlasRenderer

    // Frame Batches
    private var litVertices: [LitSpriteVertex] = []
    private var additiveVertices: [LitSpriteVertex] = []
    private var panelVertices: [UIPanelVertex] = []
    private var lights: [SceneLight] = []

    private struct TextDrawCmd {
        let texture: MTLTexture
        let vertices: [TextVertex]
    }
    private var textCommands: [TextDrawCmd] = []

    // Renderer-Side Atmospheric & Impact VFX State
    private struct VisualParticle {
        var sprite: SpriteID
        var pos: SIMD2<Float>
        var vel: SIMD2<Float>
        var size: SIMD2<Float>
        var startScale: Float
        var endScale: Float
        var rotation: Float
        var age: Float
        var lifetime: Float
        var color: SIMD4<Float>
    }

    private struct TransientLight {
        var pos: SIMD2<Float>
        var radius: Float
        var color: SIMD3<Float>
        var intensity: Float
        var age: Float
        var lifetime: Float
    }

    private struct AmbientMote {
        var pos: SIMD2<Float>
        var vel: SIMD2<Float>
        var size: Float
        var phase: Float
        var tintMix: Float
    }

    private var startTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var lastRenderTime: Float = 0
    private var vfxParticles: [VisualParticle] = []
    private var transientLights: [TransientLight] = []
    private var ambientMotes: [AmbientMote] = []

    // State delta trackers for automatic impact VFX
    private var prevMonsterPositions: [Int: (pos: SIMD2<Float>, kind: MonsterKind, stateTag: Int)] = [:]
    private var prevOpenHoles: Set<Int> = []
    private var prevPhaseWasPlaying: Bool = false

    public var displayMode: DisplayMode = .phosphorHD
    public var isMuted: Bool = false
    public var activeGlyphStyle: InputGlyphStyle = .keyboardMouse
    public var connectedControllerName: String?
    public var mouseTargetLogical: Vec2?

    public init?(device: MTLDevice, colorPixelFormat: MTLPixelFormat) {
        self.device = device
        guard let queue = device.makeCommandQueue() else { return nil }
        self.commandQueue = queue

        guard let atlas = SpriteAtlasBuilder(device: device) else {
            NSLog("Monsters SpriteAtlasBuilder initialization failed")
            return nil
        }
        self.atlas = atlas
        self.textCache = TextAtlasRenderer(device: device)

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: MetalShaderSource.source, options: nil)
        } catch {
            NSLog("Monsters Metal shader compile error: \(error)")
            return nil
        }

        func makeHDRTarget(w: Int, h: Int) -> MTLTexture? {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: w,
                height: h,
                mipmapped: false
            )
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            return device.makeTexture(descriptor: desc)
        }

        guard let sTex = makeHDRTarget(w: 1800, h: 1920),
              let bHalf = makeHDRTarget(w: 900, h: 960),
              let bPing = makeHDRTarget(w: 450, h: 480),
              let bPong = makeHDRTarget(w: 450, h: 480) else {
            return nil
        }
        self.sceneTexture = sTex
        self.bloomHalfTexture = bHalf
        self.bloomPingTexture = bPing
        self.bloomPongTexture = bPong

        func enablePremultiplied(_ att: MTLRenderPipelineColorAttachmentDescriptor) {
            att.isBlendingEnabled = true
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }

        func enableAdditive(_ att: MTLRenderPipelineColorAttachmentDescriptor) {
            att.isBlendingEnabled = true
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .one
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .one
        }

        let backdropDesc = MTLRenderPipelineDescriptor()
        backdropDesc.vertexFunction = library.makeFunction(name: "backdropVertex")
        backdropDesc.fragmentFunction = library.makeFunction(name: "backdropFragment")
        backdropDesc.colorAttachments[0].pixelFormat = .rgba16Float

        let litDesc = MTLRenderPipelineDescriptor()
        litDesc.vertexFunction = library.makeFunction(name: "litSpriteVertex")
        litDesc.fragmentFunction = library.makeFunction(name: "litSpriteFragment")
        litDesc.colorAttachments[0].pixelFormat = .rgba16Float
        enablePremultiplied(litDesc.colorAttachments[0])

        let addDesc = MTLRenderPipelineDescriptor()
        addDesc.vertexFunction = library.makeFunction(name: "litSpriteVertex")
        addDesc.fragmentFunction = library.makeFunction(name: "additiveVFXFragment")
        addDesc.colorAttachments[0].pixelFormat = .rgba16Float
        enableAdditive(addDesc.colorAttachments[0])

        let panelDesc = MTLRenderPipelineDescriptor()
        panelDesc.vertexFunction = library.makeFunction(name: "uiPanelVertex")
        panelDesc.fragmentFunction = library.makeFunction(name: "uiPanelFragment")
        panelDesc.colorAttachments[0].pixelFormat = .rgba16Float
        enablePremultiplied(panelDesc.colorAttachments[0])

        let textDesc = MTLRenderPipelineDescriptor()
        textDesc.vertexFunction = library.makeFunction(name: "textVertex")
        textDesc.fragmentFunction = library.makeFunction(name: "textFragment")
        textDesc.colorAttachments[0].pixelFormat = .rgba16Float
        enablePremultiplied(textDesc.colorAttachments[0])

        let extractDesc = MTLRenderPipelineDescriptor()
        extractDesc.vertexFunction = library.makeFunction(name: "postVertex")
        extractDesc.fragmentFunction = library.makeFunction(name: "bloomExtractFragment")
        extractDesc.colorAttachments[0].pixelFormat = .rgba16Float

        let blurDesc = MTLRenderPipelineDescriptor()
        blurDesc.vertexFunction = library.makeFunction(name: "postVertex")
        blurDesc.fragmentFunction = library.makeFunction(name: "bloomBlurFragment")
        blurDesc.colorAttachments[0].pixelFormat = .rgba16Float

        let postDesc = MTLRenderPipelineDescriptor()
        postDesc.vertexFunction = library.makeFunction(name: "postVertex")
        postDesc.fragmentFunction = library.makeFunction(name: "postFragment")
        postDesc.colorAttachments[0].pixelFormat = colorPixelFormat

        do {
            self.backdropPipeline = try device.makeRenderPipelineState(descriptor: backdropDesc)
            self.litSpritePipeline = try device.makeRenderPipelineState(descriptor: litDesc)
            self.additivePipeline = try device.makeRenderPipelineState(descriptor: addDesc)
            self.uiPanelPipeline = try device.makeRenderPipelineState(descriptor: panelDesc)
            self.textPipeline = try device.makeRenderPipelineState(descriptor: textDesc)
            self.bloomExtractPipeline = try device.makeRenderPipelineState(descriptor: extractDesc)
            self.bloomBlurPipeline = try device.makeRenderPipelineState(descriptor: blurDesc)
            self.postPipeline = try device.makeRenderPipelineState(descriptor: postDesc)
        } catch {
            NSLog("Monsters pipeline creation error: \(error)")
            return nil
        }

        super.init()

        litVertices.reserveCapacity(10_000)
        additiveVertices.reserveCapacity(6_000)
        panelVertices.reserveCapacity(512)
        lights.reserveCapacity(32)
        textCommands.reserveCapacity(128)
        seedAmbientMotes()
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
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let now = Float(CFAbsoluteTimeGetCurrent() - startTime)
        let dt = min(0.05, max(0.0, now - lastRenderTime))
        lastRenderTime = now

        encodePipeline(
            engine: engine,
            time: now,
            dt: dt,
            targetPass: renderPassDesc,
            drawableSize: view.drawableSize,
            commandBuffer: commandBuffer
        )

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Renders a single snapshot offscreen on the live GPU for visual QA or screenshot export.
    public func renderOffscreenImage(engine: GameEngine, time: Float, pixelSize: CGSize) -> CGImage? {
        let w = max(64, Int(pixelSize.width))
        let h = max(64, Int(pixelSize.height))
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let outTex = device.makeTexture(descriptor: desc),
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return nil
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = outTex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.008, green: 0.012, blue: 0.022, alpha: 1.0)
        pass.colorAttachments[0].storeAction = .store

        encodePipeline(
            engine: engine,
            time: time,
            dt: 1.0 / 60.0,
            targetPass: pass,
            drawableSize: CGSize(width: w, height: h),
            commandBuffer: commandBuffer
        )
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        let bytesPerRow = w * 4
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * h)
        outTex.getBytes(&bgra, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bgra) as CFData) else { return nil }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    // MARK: - Multi-Pass GPU Encoding

    private func encodePipeline(
        engine: GameEngine,
        time: Float,
        dt: Float,
        targetPass: MTLRenderPassDescriptor,
        drawableSize: CGSize,
        commandBuffer: MTLCommandBuffer
    ) {
        updateVFX(engine: engine, time: time, dt: dt)
        let frameUniforms = buildFrameGeometryAndLights(engine: engine, time: time)

        // Pass 1: HDR Offscreen Scene (Backdrop -> Lit Sprites -> Additive VFX -> Glass Panels -> Retina Text)
        let pass1Desc = MTLRenderPassDescriptor()
        pass1Desc.colorAttachments[0].texture = sceneTexture
        pass1Desc.colorAttachments[0].loadAction = .dontCare
        pass1Desc.colorAttachments[0].storeAction = .store

        if let enc1 = commandBuffer.makeRenderCommandEncoder(descriptor: pass1Desc) {
            var fu = frameUniforms

            // 1a. Atmospheric Space Station Backdrop
            enc1.setRenderPipelineState(backdropPipeline)
            enc1.setFragmentBytes(&fu, length: MemoryLayout<SceneFrameUniforms>.stride, index: 0)
            enc1.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            // 1b. Lit PBR Normal-Mapped World Geometry (Girders, Ladders, Characters)
            if !litVertices.isEmpty {
                let vBytes = litVertices.count * MemoryLayout<LitSpriteVertex>.stride
                let lightList = lights.isEmpty ? [SceneLight(pos: .zero, radius: 1, color: .zero, intensity: 0)] : lights
                let lBytes = lightList.count * MemoryLayout<SceneLight>.stride
                if let vb = device.makeBuffer(bytes: litVertices, length: vBytes, options: .storageModeShared),
                   let lb = device.makeBuffer(bytes: lightList, length: lBytes, options: .storageModeShared) {
                    enc1.setRenderPipelineState(litSpritePipeline)
                    enc1.setVertexBuffer(vb, offset: 0, index: 0)
                    enc1.setVertexBytes(&fu, length: MemoryLayout<SceneFrameUniforms>.stride, index: 1)
                    enc1.setFragmentTexture(atlas.albedoTexture, index: 0)
                    enc1.setFragmentTexture(atlas.normalTexture, index: 1)
                    enc1.setFragmentTexture(atlas.emissiveTexture, index: 2)
                    enc1.setFragmentBytes(&fu, length: MemoryLayout<SceneFrameUniforms>.stride, index: 0)
                    enc1.setFragmentBuffer(lb, offset: 0, index: 1)
                    enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: litVertices.count)
                }
            }

            // 1c. Additive HDR VFX (Coronas, Spark Streaks, Arcs, Shockwaves, Dust)
            if !additiveVertices.isEmpty {
                let aBytes = additiveVertices.count * MemoryLayout<LitSpriteVertex>.stride
                if let ab = device.makeBuffer(bytes: additiveVertices, length: aBytes, options: .storageModeShared) {
                    enc1.setRenderPipelineState(additivePipeline)
                    enc1.setVertexBuffer(ab, offset: 0, index: 0)
                    enc1.setVertexBytes(&fu, length: MemoryLayout<SceneFrameUniforms>.stride, index: 1)
                    enc1.setFragmentTexture(atlas.albedoTexture, index: 0)
                    enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: additiveVertices.count)
                }
            }

            // 1d. Frosted-Glass Rounded-Rect UI Panels
            if !panelVertices.isEmpty {
                let pBytes = panelVertices.count * MemoryLayout<UIPanelVertex>.stride
                if let pb = device.makeBuffer(bytes: panelVertices, length: pBytes, options: .storageModeShared) {
                    enc1.setRenderPipelineState(uiPanelPipeline)
                    enc1.setVertexBuffer(pb, offset: 0, index: 0)
                    enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: panelVertices.count)
                }
            }

            // 1e. Crisp Retina Typography & Glass Overlays' Sprites
            if !textCommands.isEmpty {
                enc1.setRenderPipelineState(textPipeline)
                for cmd in textCommands {
                    let tBytes = cmd.vertices.count * MemoryLayout<TextVertex>.stride
                    if let tb = device.makeBuffer(bytes: cmd.vertices, length: tBytes, options: .storageModeShared) {
                        enc1.setVertexBuffer(tb, offset: 0, index: 0)
                        enc1.setFragmentTexture(cmd.texture, index: 0)
                        enc1.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: cmd.vertices.count)
                    }
                }
            }

            enc1.endEncoding()
        }

        // Pass 2: Bright-Pass Downsample (sceneTexture -> bloomHalfTexture)
        encodeFullscreenPass(
            commandBuffer: commandBuffer,
            target: bloomHalfTexture,
            pipeline: bloomExtractPipeline,
            tex0: sceneTexture,
            uniform: BlurUniforms(texelStep: SIMD2<Float>(1.0 / 1800.0, 1.0 / 1920.0), threshold: 0.86, knee: 0.48)
        )

        // Pass 3: Wide Horizontal Gaussian Blur (bloomHalfTexture -> bloomPingTexture)
        encodeFullscreenPass(
            commandBuffer: commandBuffer,
            target: bloomPingTexture,
            pipeline: bloomBlurPipeline,
            tex0: bloomHalfTexture,
            uniform: BlurUniforms(texelStep: SIMD2<Float>(2.4 / 900.0, 0.0))
        )

        // Pass 4: Wide Vertical Gaussian Blur (bloomPingTexture -> bloomPongTexture)
        encodeFullscreenPass(
            commandBuffer: commandBuffer,
            target: bloomPongTexture,
            pipeline: bloomBlurPipeline,
            tex0: bloomPingTexture,
            uniform: BlurUniforms(texelStep: SIMD2<Float>(0.0, 2.4 / 480.0))
        )

        // Pass 5: Final ACES Filmic Composite to Window Drawable (or Snapshot Target)
        if let enc5 = commandBuffer.makeRenderCommandEncoder(descriptor: targetPass) {
            let pf = Self.playfieldRect(in: CGRect(origin: .zero, size: drawableSize))
            let destRect = SIMD4<Float>(
                Float(pf.minX / max(1, drawableSize.width)),
                Float(pf.minY / max(1, drawableSize.height)),
                Float(pf.width / max(1, drawableSize.width)),
                Float(pf.height / max(1, drawableSize.height))
            )
            let isHit: Float
            if case .playerHit = engine.phase {
                isHit = 0.72
            } else if engine.isLowOxygen && Int(time * 6.0) % 2 == 0 {
                isHit = 0.24
            } else {
                isHit = 0.0
            }

            let bloomStrength: Float
            switch displayMode {
            case .phosphorHD: bloomStrength = 0.72
            case .arcadeCRT:  bloomStrength = 0.85
            case .pureCrisp:  bloomStrength = 0.28
            }

            let pal = engine.levelConfig.palette
            var postU = PostUniforms(
                destRect: destRect,
                paletteTint: SIMD4<Float>(pal.girderHighlight.r, pal.girderHighlight.g, pal.girderHighlight.b, 1.0),
                displayMode: Int32(displayMode.rawValue),
                time: time,
                flash: isHit,
                bloomStrength: bloomStrength
            )
            enc5.setRenderPipelineState(postPipeline)
            enc5.setFragmentTexture(sceneTexture, index: 0)
            enc5.setFragmentTexture(bloomHalfTexture, index: 1)
            enc5.setFragmentTexture(bloomPongTexture, index: 2)
            enc5.setFragmentBytes(&postU, length: MemoryLayout<PostUniforms>.stride, index: 0)
            enc5.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc5.endEncoding()
        }
    }

    private func encodeFullscreenPass(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        pipeline: MTLRenderPipelineState,
        tex0: MTLTexture,
        uniform: BlurUniforms
    ) {
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = target
        desc.colorAttachments[0].loadAction = .dontCare
        desc.colorAttachments[0].storeAction = .store
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: desc) else { return }
        var u = uniform
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentTexture(tex0, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<BlurUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
    }

    // MARK: - VFX Simulation

    private func seedAmbientMotes() {
        ambientMotes.removeAll()
        for i in 0..<68 {
            ambientMotes.append(AmbientMote(
                pos: SIMD2<Float>(Float((i * 73) % 660) + 30.0, Float((i * 119) % 620) + 86.0),
                vel: SIMD2<Float>(Float((i % 5) - 2) * 3.2, -5.0 - Float(i % 4) * 2.4),
                size: 3.5 + Float(i % 4) * 1.4,
                phase: Float(i) * 0.61,
                tintMix: Float(i % 3) * 0.5
            ))
        }
    }

    private func updateVFX(engine: GameEngine, time: Float, dt: Float) {
        // Drift ambient atmospheric dust motes
        for idx in ambientMotes.indices {
            ambientMotes[idx].pos += ambientMotes[idx].vel * dt
            ambientMotes[idx].pos.x += sinf(time * 0.9 + ambientMotes[idx].phase) * 4.5 * dt
            if ambientMotes[idx].pos.y < 82 { ambientMotes[idx].pos.y = 708 }
            if ambientMotes[idx].pos.x < 34 { ambientMotes[idx].pos.x = 686 }
            if ambientMotes[idx].pos.x > 686 { ambientMotes[idx].pos.x = 34 }
        }

        // Advance visual particles & lights
        for idx in vfxParticles.indices.reversed() {
            vfxParticles[idx].age += dt
            if vfxParticles[idx].age >= vfxParticles[idx].lifetime {
                vfxParticles.remove(at: idx)
            } else {
                vfxParticles[idx].pos += vfxParticles[idx].vel * dt
                vfxParticles[idx].vel *= powf(0.28, dt)
            }
        }
        for idx in transientLights.indices.reversed() {
            transientLights[idx].age += dt
            if transientLights[idx].age >= transientLights[idx].lifetime {
                transientLights.remove(at: idx)
            }
        }

        let playingNow: Bool
        switch engine.phase {
        case .playing, .playerHit, .levelClear: playingNow = true
        default: playingNow = false
        }

        if !playingNow {
            prevMonsterPositions.removeAll()
            prevOpenHoles.removeAll()
            prevPhaseWasPlaying = false
            return
        }

        // Detect open hole transitions -> molten burst ring + light flash
        var currentOpenHoles = Set<Int>()
        for floor in 0..<ArenaSpec.floors {
            for col in 0..<ArenaSpec.cols where engine.girders[floor][col].isOpen {
                let key = floor * 100 + col
                currentOpenHoles.insert(key)
                if prevPhaseWasPlaying && !prevOpenHoles.contains(key) {
                    let hx = Float(ArenaSpec.colCenterX(col))
                    let hy = Float(ArenaSpec.floorY(floor)) + 7.0
                    spawnShockwave(at: SIMD2<Float>(hx, hy), size: 78, color: SIMD4<Float>(1.3, 0.72, 0.25, 0.95), lifetime: 0.35)
                    transientLights.append(TransientLight(pos: SIMD2<Float>(hx, hy), radius: 165, color: SIMD3<Float>(1.0, 0.65, 0.2), intensity: 2.2, age: 0, lifetime: 0.30))
                }
            }
        }
        prevOpenHoles = currentOpenHoles

        // Track monster kills & falling landings
        var nextMap: [Int: (pos: SIMD2<Float>, kind: MonsterKind, stateTag: Int)] = [:]
        for m in engine.monsters {
            let tag: Int
            switch m.state {
            case .patrolling, .climbing: tag = 0
            case .trapped: tag = 1
            case .falling: tag = 2
            case .stunned: tag = 3
            }
            let mp = SIMD2<Float>(Float(m.pos.x), Float(m.pos.y) - 10.0)
            nextMap[m.id] = (mp, m.kind, tag)

            if let prev = prevMonsterPositions[m.id], prev.stateTag == 2 && tag == 3 {
                // Heavy floor slam landing
                let col = monsterLightRGB(m.kind)
                spawnShockwave(at: SIMD2<Float>(Float(m.pos.x), Float(m.pos.y)), size: 96, color: SIMD4<Float>(col.x * 1.2, col.y * 1.2, col.z * 1.2, 0.9), lifetime: 0.36)
                spawnSmokeBurst(at: SIMD2<Float>(Float(m.pos.x), Float(m.pos.y) - 4), count: 5)
            }
        }

        if prevPhaseWasPlaying {
            for (oldId, oldInfo) in prevMonsterPositions where nextMap[oldId] == nil {
                let col = monsterLightRGB(oldInfo.kind)
                spawnShockwave(at: oldInfo.pos, size: 136, color: SIMD4<Float>(col.x * 1.5, col.y * 1.5, col.z * 1.5, 1.0), lifetime: 0.45)
                spawnSmokeBurst(at: oldInfo.pos, count: 7)
                transientLights.append(TransientLight(pos: oldInfo.pos, radius: 220, color: col, intensity: 2.8, age: 0, lifetime: 0.38))
            }
        }
        prevMonsterPositions = nextMap
        prevPhaseWasPlaying = true

        // Continuous plasma cutter smoke while digging/filling
        if case .playing = engine.phase, !engine.isPaused {
            switch engine.player.action {
            case let .digging(floor, col), let .filling(floor, col):
                if vfxParticles.count < 85 && Float.random(in: 0...1) < dt * 24.0 {
                    let tx = Float(ArenaSpec.colCenterX(col)) + Float.random(in: -8...8)
                    let ty = Float(ArenaSpec.floorY(floor)) + 2.0
                    vfxParticles.append(VisualParticle(
                        sprite: .smokePuff,
                        pos: SIMD2<Float>(tx, ty),
                        vel: SIMD2<Float>(Float.random(in: -14...14), Float.random(in: -48 ... -22)),
                        size: SIMD2<Float>(24, 24),
                        startScale: 0.65,
                        endScale: 1.75,
                        rotation: Float.random(in: 0...6.28),
                        age: 0,
                        lifetime: 0.55,
                        color: SIMD4<Float>(0.55, 0.85, 1.05, 0.36)
                    ))
                }
            case .none:
                break
            }
        }
    }

    private func spawnShockwave(at pos: SIMD2<Float>, size: Float, color: SIMD4<Float>, lifetime: Float) {
        vfxParticles.append(VisualParticle(
            sprite: .shockwaveRing,
            pos: pos,
            vel: .zero,
            size: SIMD2<Float>(size, size),
            startScale: 0.20,
            endScale: 1.15,
            rotation: 0,
            age: 0,
            lifetime: lifetime,
            color: color
        ))
    }

    private func spawnSmokeBurst(at pos: SIMD2<Float>, count: Int) {
        for _ in 0..<count {
            let ang = Float.random(in: 0...(2.0 * .pi))
            let spd = Float.random(in: 22...82)
            vfxParticles.append(VisualParticle(
                sprite: .smokePuff,
                pos: pos,
                vel: SIMD2<Float>(cosf(ang) * spd, sinf(ang) * spd * 0.6 - 18),
                size: SIMD2<Float>(28, 28),
                startScale: 0.65,
                endScale: 1.65,
                rotation: Float.random(in: 0...6.28),
                age: 0,
                lifetime: 0.52,
                color: SIMD4<Float>(0.75, 0.82, 0.96, 0.42)
            ))
        }
    }

    private func monsterLightRGB(_ kind: MonsterKind) -> SIMD3<Float> {
        switch kind {
        case .red:   return SIMD3<Float>(1.00, 0.24, 0.32)
        case .green: return SIMD3<Float>(0.24, 1.00, 0.45)
        case .blue:  return SIMD3<Float>(0.26, 0.72, 1.00)
        }
    }

    // MARK: - Frame Geometry & Lighting Builder

    private func buildFrameGeometryAndLights(engine: GameEngine, time: Float) -> SceneFrameUniforms {
        litVertices.removeAll(keepingCapacity: true)
        additiveVertices.removeAll(keepingCapacity: true)
        panelVertices.removeAll(keepingCapacity: true)
        textCommands.removeAll(keepingCapacity: true)
        lights.removeAll(keepingCapacity: true)

        let palette = engine.levelConfig.palette
        let shakeMag = Float(engine.screenShake)
        let shakeX = shakeMag > 0.05 ? sinf(time * 95.0) * shakeMag : 0
        let shakeY = shakeMag > 0.05 ? cosf(time * 112.0) * shakeMag * 0.7 : 0
        let shake = SIMD2<Float>(shakeX, shakeY)

        buildDynamicLights(engine: engine, palette: palette, time: time, shake: shake)

        // World Architecture
        drawSidePillars(palette: palette, shake: shake, time: time)
        drawGirders(engine: engine, palette: palette, shake: shake, time: time)
        drawLadders(engine: engine, palette: palette, shake: shake)

        // Monsters
        for monster in engine.monsters {
            drawMonster(monster, shake: shake, time: time)
        }

        // Player Space Explorer
        switch engine.phase {
        case .playing, .levelIntro, .levelClear:
            let blinkHide = engine.player.invulnTimer > 0 && Int(time * 14.0) % 2 == 0
            if !blinkHide {
                drawPlayer(engine.player, palette: palette, shake: shake, time: time)
            }
        default:
            break
        }

        // Additive HDR VFX (dust motes, molten hole coronas, plasma arcs, engine sparks, shockwaves)
        drawAmbientAndParticleVFX(engine: engine, palette: palette, shake: shake, time: time)

        // Mouse reticle
        if case .playing = engine.phase, !engine.isPaused, let mt = mouseTargetLogical, activeGlyphStyle == .keyboardMouse {
            let pulse = 0.75 + 0.25 * sinf(time * 7.0)
            emitAdditiveSprite(
                .stunStar,
                center: SIMD2<Float>(Float(mt.x), Float(mt.y)),
                size: SIMD2<Float>(18, 18),
                rotation: time * 1.4,
                color: SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 0.55 * pulse)
            )
        }

        // Floating Score Popups
        drawFloatingScores(engine: engine, shake: shake)

        // Sleek Frosted-Glass HUD + Overlays
        drawHUD(engine: engine, palette: palette, time: time)

        switch engine.phase {
        case .title:
            drawTitleOverlay(engine: engine, palette: palette, time: time)
        case .levelIntro:
            drawLevelIntroBanner(engine: engine, palette: palette)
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

        let pMain = SIMD3<Float>(palette.girderMain.r, palette.girderMain.g, palette.girderMain.b)
        let pSec = SIMD3<Float>(palette.girderHighlight.r, palette.girderHighlight.g, palette.girderHighlight.b)
        return SceneFrameUniforms(
            ambientSky: SIMD4<Float>(0.24, 0.29, 0.40, time),
            ambientGround: SIMD4<Float>(max(0.08, pMain.x * 0.25), max(0.08, pMain.y * 0.25), max(0.14, pMain.z * 0.32), shakeX),
            palettePrimary: SIMD4<Float>(pMain.x, pMain.y, pMain.z, Float(engine.level)),
            paletteSecondary: SIMD4<Float>(pSec.x, pSec.y, pSec.z, Float(engine.oxygenRatio)),
            keyLightDir: SIMD4<Float>(-0.26, -0.78, 0.57, engine.isLowOxygen ? 1.0 : 0.0),
            keyLightColor: SIMD4<Float>(0.88, 0.94, 1.02, Float(min(32, lights.count)))
        )
    }

    private func buildDynamicLights(engine: GameEngine, palette: LevelPalette, time: Float, shake: SIMD2<Float>) {
        // 1. Hero flashlight / shovel work glow projected forward onto the deck
        let pPos = SIMD2<Float>(Float(engine.player.pos.x) + Float(engine.player.facing) * 26.0, Float(engine.player.pos.y) - 30.0) + shake
        lights.append(SceneLight(pos: pPos, z: 58, radius: 175, color: SIMD3<Float>(0.92, 0.96, 1.0), intensity: 0.55))

        // 2. Active plasma cutter / weld arc light
        switch engine.player.action {
        case let .digging(floor, col), let .filling(floor, col):
            let flicker = 1.05 + 0.35 * sinf(time * 43.0)
            let isDig: Bool
            if case .digging = engine.player.action { isDig = true } else { isDig = false }
            let colRGB = isDig ? SIMD3<Float>(0.35, 0.95, 1.0) : SIMD3<Float>(1.0, 0.85, 0.28)
            lights.append(SceneLight(
                pos: SIMD2<Float>(Float(ArenaSpec.colCenterX(col)), Float(ArenaSpec.floorY(floor)) + 2.0) + shake,
                z: 42,
                radius: 175,
                color: colRGB,
                intensity: flicker
            ))
        case .none:
            break
        }

        // 3. Monsters bio-luminescent glow
        for m in engine.monsters {
            if lights.count >= 28 { break }
            let isTrapped: Bool
            if case .trapped = m.state { isTrapped = true } else { isTrapped = false }
            let boost: Float = isTrapped ? (1.25 + 0.35 * sinf(time * 18.0)) : 0.85
            lights.append(SceneLight(
                pos: SIMD2<Float>(Float(m.pos.x), Float(m.pos.y) - 12.0) + shake,
                z: 40,
                radius: 130,
                color: monsterLightRGB(m.kind),
                intensity: boost
            ))
        }

        // 4. Open / cracking molten girder holes
        for floor in 0..<ArenaSpec.floors {
            for col in 0..<ArenaSpec.cols {
                if lights.count >= 30 { break }
                let tile = engine.girders[floor][col]
                if tile.digProgress > 0.12 {
                    let hx = Float(ArenaSpec.colCenterX(col)) + shake.x
                    let hy = Float(ArenaSpec.floorY(floor)) + 6.0 + shake.y
                    lights.append(SceneLight(
                        pos: SIMD2<Float>(hx, hy),
                        z: 28,
                        radius: 108,
                        color: SIMD3<Float>(1.0, 0.52, 0.14),
                        intensity: Float(tile.digProgress) * 1.15
                    ))
                }
            }
        }

        // 5. Transient impact burst flashes
        for tl in transientLights {
            if lights.count >= 32 { break }
            let fade = 1.0 - tl.age / tl.lifetime
            lights.append(SceneLight(pos: tl.pos + shake, z: 45, radius: tl.radius, color: tl.color, intensity: tl.intensity * fade))
        }

        // Fallback accent fill
        if lights.count < 32 {
            lights.append(SceneLight(
                pos: SIMD2<Float>(360, 690),
                z: 90,
                radius: 420,
                color: SIMD3<Float>(palette.girderHighlight.r, palette.girderHighlight.g, palette.girderHighlight.b),
                intensity: 0.45
            ))
        }
    }

    // MARK: - World Geometry

    private func drawSidePillars(palette: LevelPalette, shake: SIMD2<Float>, time: Float) {
        let pUV = atlas.uvRect(for: .wallPillar, insetPixels: 0.5)
        let em = SIMD4<Float>(palette.girderHighlight.r * 0.9, palette.girderHighlight.g * 0.9, palette.girderHighlight.b * 0.9, 1.0)
        let tint = SIMD4<Float>(0.85, 0.90, 0.98, 1.0)
        let params = SIMD4<Float>(1.0, 0.72 + 0.15 * sinf(time * 2.4), 1.0, 0.20)

        for ySeg in stride(from: Float(92), through: Float(660), by: Float(84)) {
            emitLitQuad(rect: CGRect(x: Double(2 + shake.x), y: Double(ySeg + shake.y), width: 32, height: 84), uv: pUV, color: tint, emissiveTint: em, params: params)
            emitLitQuad(rect: CGRect(x: Double(686 + shake.x), y: Double(ySeg + shake.y), width: 32, height: 84), uv: pUV, color: tint, emissiveTint: em, params: params)
        }
    }

    private func drawGirders(engine: GameEngine, palette: LevelPalette, shake: SIMD2<Float>, time: Float) {
        let cw = Float(ArenaSpec.colWidth)
        let visH: Float = 19.0
        let yOffset: Float = -2.5

        let mainT = palette.girderMain
        let hiT = palette.girderHighlight
        let girderTint = SIMD4<Float>(
            0.35 + mainT.r * 0.68,
            0.35 + mainT.g * 0.68,
            0.38 + mainT.b * 0.68,
            1.0
        )
        let conduitEmissive = SIMD4<Float>(hiT.r * 1.15, hiT.g * 1.15, hiT.b * 1.15, 1.0)
        let moltenEmissive = SIMD4<Float>(1.35, 0.78, 0.35, 1.0)

        let solidUV = atlas.uvRect(for: .girderSolid, insetPixels: 0.5)
        let cutLUV = atlas.uvRect(for: .girderCutLeft, insetPixels: 0.5)
        let cutRUV = atlas.uvRect(for: .girderCutRight, insetPixels: 0.5)
        let capLUV = atlas.uvRect(for: .girderLeftCap, insetPixels: 1.0)
        let capRUV = atlas.uvRect(for: .girderRightCap, insetPixels: 1.0)
        let crackUVs = [
            atlas.uvRect(for: .girderCrack1, insetPixels: 0.5),
            atlas.uvRect(for: .girderCrack2, insetPixels: 0.5),
            atlas.uvRect(for: .girderCrack3, insetPixels: 0.5)
        ]

        // Sample only the steel stub portion from cutLeft / cutRight cells so the center gap is wide & clean
        let stubLUV = SIMD4<Float>(cutLUV.x, cutLUV.y, cutLUV.x + (cutLUV.z - cutLUV.x) * 0.48, cutLUV.w)
        let stubRUV = SIMD4<Float>(cutRUV.x + (cutRUV.z - cutRUV.x) * 0.52, cutRUV.y, cutRUV.z, cutRUV.w)

        for floor in 0..<ArenaSpec.floors {
            let fy = Float(ArenaSpec.floorY(floor)) + shake.y + yOffset
            for col in 0..<ArenaSpec.cols {
                let tile = engine.girders[floor][col]
                let x = Float(ArenaSpec.marginX) + Float(col) * cw + shake.x

                // Subtle under-girder contact shadow
                emitLitQuad(
                    rect: CGRect(x: Double(x), y: Double(fy + visH - 2), width: Double(cw), height: 7),
                    uv: atlas.uvRect(for: .softGlow),
                    color: SIMD4<Float>(0, 0, 0, 0.45),
                    emissiveTint: SIMD4<Float>(0, 0, 0, 1),
                    params: SIMD4<Float>(0, 0, 1, 0)
                )

                if tile.isOpen {
                    // Glowing molten sheared left & right cut ends leaving wide 25px cavity
                    emitLitQuad(
                        rect: CGRect(x: Double(x - 0.5), y: Double(fy), width: 6.0, height: Double(visH)),
                        uv: stubLUV,
                        color: girderTint,
                        emissiveTint: moltenEmissive,
                        params: SIMD4<Float>(1.0, 1.35 + 0.15 * sinf(time * 9.0), 1.1, 0.15)
                    )
                    emitLitQuad(
                        rect: CGRect(x: Double(x + cw - 5.5), y: Double(fy), width: 6.0, height: Double(visH)),
                        uv: stubRUV,
                        color: girderTint,
                        emissiveTint: moltenEmissive,
                        params: SIMD4<Float>(1.0, 1.35 + 0.15 * sinf(time * 9.0), 1.1, 0.15)
                    )
                } else if tile.isPartiallyDug {
                    let stage = tile.digProgress < 0.38 ? 0 : (tile.digProgress < 0.72 ? 1 : 2)
                    emitLitQuad(
                        rect: CGRect(x: Double(x), y: Double(fy), width: Double(cw), height: Double(visH)),
                        uv: crackUVs[stage],
                        color: girderTint,
                        emissiveTint: moltenEmissive,
                        params: SIMD4<Float>(1.0, 1.35, 1.1, 0.12)
                    )
                } else {
                    emitLitQuad(
                        rect: CGRect(x: Double(x), y: Double(fy), width: Double(cw), height: Double(visH)),
                        uv: solidUV,
                        color: girderTint,
                        emissiveTint: conduitEmissive,
                        params: SIMD4<Float>(1.0, 0.85, 1.2, 0.16)
                    )
                }
            }

            // Bolted hazard clamp brackets at left & right ends of each deck
            let xLeft = Float(ArenaSpec.marginX) - 6.0 + shake.x
            let xRight = Float(ArenaSpec.marginX + Double(ArenaSpec.cols) * ArenaSpec.colWidth) - 8.0 + shake.x
            emitLitQuad(rect: CGRect(x: Double(xLeft), y: Double(fy - 1), width: 14, height: Double(visH + 2)), uv: capLUV, color: SIMD4<Float>(1, 1, 1, 1), emissiveTint: SIMD4<Float>(0, 0, 0, 1), params: SIMD4<Float>(1.0, 0.0, 1.0, 0.2))
            emitLitQuad(rect: CGRect(x: Double(xRight), y: Double(fy - 1), width: 14, height: Double(visH + 2)), uv: capRUV, color: SIMD4<Float>(1, 1, 1, 1), emissiveTint: SIMD4<Float>(0, 0, 0, 1), params: SIMD4<Float>(1.0, 0.0, 1.0, 0.2))
        }
    }

    private func drawLadders(engine: GameEngine, palette: LevelPalette, shake: SIMD2<Float>) {
        let lUV = atlas.uvRect(for: .ladderSegment, insetPixels: 0.5)
        let lc = palette.ladderColor
        let lr = palette.ladderRung
        let tint = SIMD4<Float>(0.55 + lc.r * 0.50, 0.55 + lc.g * 0.50, 0.45 + lc.b * 0.50, 1.0)
        let em = SIMD4<Float>(lr.r * 0.9, lr.g * 0.9, lr.b * 0.9, 1.0)

        for gap in 0..<engine.levelConfig.ladders.count {
            let yTop = Float(ArenaSpec.floorY(gap)) + shake.y + 4.0
            let yBot = Float(ArenaSpec.floorY(gap + 1)) + shake.y + 1.0
            let spanH = yBot - yTop
            let halfH = spanH * 0.5

            for col in engine.levelConfig.ladders[gap] {
                let cx = Float(ArenaSpec.colCenterX(col)) + shake.x
                let w: Float = 26.0
                // Two stacked high-res ladder segments cleanly span the 104px bay
                emitLitQuad(rect: CGRect(x: Double(cx - w * 0.5), y: Double(yTop), width: Double(w), height: Double(halfH)), uv: lUV, color: tint, emissiveTint: em, params: SIMD4<Float>(1.0, 0.52, 1.35, 0.22))
                emitLitQuad(rect: CGRect(x: Double(cx - w * 0.5), y: Double(yTop + halfH), width: Double(w), height: Double(halfH)), uv: lUV, color: tint, emissiveTint: em, params: SIMD4<Float>(1.0, 0.52, 1.35, 0.22))
            }
        }
    }

    // MARK: - Characters

    private func drawPlayer(_ player: Player, palette: LevelPalette, shake: SIMD2<Float>, time: Float) {
        let sprite: SpriteID
        var flipX: Float = (player.facing >= 0) ? 1.0 : -1.0

        if player.onLadder {
            sprite = Int(player.animPhase * 1.1) % 2 == 0 ? .playerClimb0 : .playerClimb1
            flipX = 1.0
        } else {
            switch player.action {
            case .digging:
                sprite = Int(player.animPhase * 1.4) % 2 == 0 ? .playerDig0 : .playerDig1
            case .filling:
                sprite = Int(player.animPhase * 1.4) % 2 == 0 ? .playerFill0 : .playerFill1
            case .none:
                let walkTick = Int(floor(abs(player.animPhase) * 0.85))
                if abs(player.animPhase) > 0.05 && Int(player.animPhase * 100) != 0 {
                    let runFrames: [SpriteID] = [.playerRun0, .playerRun1, .playerRun2, .playerRun3]
                    sprite = runFrames[walkTick % runFrames.count]
                } else {
                    sprite = .playerIdle
                }
            }
        }

        let px = Float(player.pos.x) + shake.x
        let py = Float(player.pos.y) + shake.y
        // Bay clearance between decks is 88px; 76x76 quad with 90% cell fill renders hero ~69px (~78% bay height)
        let size: Float = 76.0

        // Contact ground shadow
        if !player.onLadder {
            emitLitQuad(
                rect: CGRect(x: Double(px - 22), y: Double(py - 5), width: 44, height: 11),
                uv: atlas.uvRect(for: .softGlow),
                color: SIMD4<Float>(0, 0, 0, 0.58),
                emissiveTint: SIMD4<Float>(0, 0, 0, 1),
                params: SIMD4<Float>(0, 0, 1, 0)
            )
        }

        var uv = atlas.uvRect(for: sprite)
        if flipX < 0 {
            uv = SIMD4<Float>(uv.z, uv.y, uv.x, uv.w)
        }

        let bob: Float = player.onLadder ? 0.0 : sinf(Float(player.animPhase) * 2.0) * 1.4
        let isActiveWork: Bool
        switch player.action {
        case .digging, .filling: isActiveWork = true
        case .none: isActiveWork = false
        }
        let emGain: Float = isActiveWork ? (0.95 + 0.18 * sinf(time * 24.0)) : 0.35
        emitLitQuad(
            rect: CGRect(x: Double(px - size * 0.5), y: Double(py - size + 4.5 + bob), width: Double(size), height: Double(size)),
            uv: uv,
            color: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            emissiveTint: SIMD4<Float>(0.55, 1.15, 1.25, flipX),
            params: SIMD4<Float>(1.0, emGain, 1.15, 0.14)
        )
    }

    private func drawMonster(_ monster: Monster, shake: SIMD2<Float>, time: Float) {
        var cx = Float(monster.pos.x) + shake.x
        var cy = Float(monster.pos.y) + shake.y
        var drawW: Float
        var drawH: Float
        switch monster.kind {
        case .red:   drawW = 58.0; drawH = 48.0
        case .green: drawW = 62.0; drawH = 50.0
        case .blue:  drawW = 62.0; drawH = 52.0
        }
        var flipX: Float = monster.dirX >= 0 ? 1.0 : -1.0

        let sprite: SpriteID
        let walkPair: (SpriteID, SpriteID, SpriteID, SpriteID)
        switch monster.kind {
        case .red:   walkPair = (.redWalk0, .redWalk1, .redTrapped, .redFalling)
        case .green: walkPair = (.greenWalk0, .greenWalk1, .greenTrapped, .greenFalling)
        case .blue:  walkPair = (.blueWalk0, .blueWalk1, .blueTrapped, .blueFalling)
        }

        var rotation: Float = 0
        switch monster.state {
        case .patrolling, .climbing:
            sprite = Int(monster.animPhase * 1.2) % 2 == 0 ? walkPair.0 : walkPair.1
            // Contact shadow under monster
            emitLitQuad(
                rect: CGRect(x: Double(cx - 22), y: Double(cy - 5), width: 44, height: 11),
                uv: atlas.uvRect(for: .softGlow),
                color: SIMD4<Float>(0, 0, 0, 0.58),
                emissiveTint: SIMD4<Float>(0, 0, 0, 1),
                params: SIMD4<Float>(0, 0, 1, 0)
            )
        case .trapped:
            sprite = walkPair.2
            drawW = 46.0
            drawH = 38.0
            cx += sinf(time * 30.0 + Float(monster.id)) * 2.2
            cy += 8.0
            flipX = 1.0
        case .falling:
            sprite = walkPair.3
            rotation = sinf(time * 16.0 + Float(monster.id)) * 0.35
            flipX = 1.0
            emitAdditiveSprite(.softGlow, center: SIMD2<Float>(cx, cy - 26), size: SIMD2<Float>(40, 56), rotation: 0, color: SIMD4<Float>(monsterLightRGB(monster.kind).x * 0.42, monsterLightRGB(monster.kind).y * 0.42, monsterLightRGB(monster.kind).z * 0.42, 0.42))
        case .stunned:
            sprite = walkPair.0
        }

        var uv = atlas.uvRect(for: sprite)
        if flipX < 0 {
            uv = SIMD4<Float>(uv.z, uv.y, uv.x, uv.w)
        }

        let mRGB = monsterLightRGB(monster.kind)
        let center = SIMD2<Float>(cx, cy - drawH * 0.5 + 5.0)
        emitLitQuadRotated(
            center: center,
            size: SIMD2<Float>(drawW, drawH),
            rotation: rotation,
            uv: uv,
            color: SIMD4<Float>(1, 1, 1, 1),
            emissiveTint: SIMD4<Float>(0.88 + mRGB.x * 0.25, 0.85 + mRGB.y * 0.25, 0.82 + mRGB.z * 0.25, flipX),
            params: SIMD4<Float>(1.0, 0.85, 1.2, 0.18)
        )

        // Orbiting glowing holographic stun stars
        if case .stunned = monster.state {
            for i in 0..<3 {
                let a = time * 6.5 + Float(i) * (2.0 * .pi / 3.0)
                let sx = cx + cosf(a) * 20.0
                let sy = cy - drawH + 2.0 + sinf(a) * 5.0
                emitAdditiveSprite(
                    .stunStar,
                    center: SIMD2<Float>(sx, sy),
                    size: SIMD2<Float>(14, 14),
                    rotation: time * 4.0 + Float(i),
                    color: SIMD4<Float>(1.4, 1.25, 0.45, 0.95)
                )
            }
        }
    }

    // MARK: - VFX & Sparks

    private func drawAmbientAndParticleVFX(engine: GameEngine, palette: LevelPalette, shake: SIMD2<Float>, time: Float) {
        let pSec = SIMD3<Float>(palette.girderHighlight.r, palette.girderHighlight.g, palette.girderHighlight.b)

        // Backlit Atmospheric Dust Motes
        for mote in ambientMotes {
            let pulse = 0.45 + 0.55 * sinf(time * 2.2 + mote.phase)
            let rgb = mix(SIMD3<Float>(0.55, 0.78, 1.0), pSec, t: mote.tintMix)
            emitAdditiveSprite(
                .softGlow,
                center: mote.pos,
                size: SIMD2<Float>(mote.size, mote.size),
                rotation: 0,
                color: SIMD4<Float>(rgb.x, rgb.y, rgb.z, 0.16 * pulse)
            )
        }

        // Open hole molten glow coronas + trapped monster restraint arcs
        for floor in 0..<ArenaSpec.floors {
            for col in 0..<ArenaSpec.cols {
                let tile = engine.girders[floor][col]
                if tile.digProgress > 0.10 {
                    let hx = Float(ArenaSpec.colCenterX(col)) + shake.x
                    let hy = Float(ArenaSpec.floorY(floor)) + 7.0 + shake.y
                    let inten = Float(tile.digProgress) * (0.28 + 0.08 * sinf(time * 11.0 + Float(col)))
                    emitAdditiveSprite(
                        .softGlow,
                        center: SIMD2<Float>(hx, hy),
                        size: SIMD2<Float>(54, 34),
                        rotation: 0,
                        color: SIMD4<Float>(1.25, 0.52, 0.12, inten)
                    )
                }
            }
        }

        // Crackling energy arcs around trapped monsters + active digging cutter
        for m in engine.monsters {
            if case .trapped = m.state {
                let arcA = time * 14.0 + Float(m.id)
                emitAdditiveSprite(
                    .electricArc,
                    center: SIMD2<Float>(Float(m.pos.x) + shake.x, Float(m.pos.y) + 8.0 + shake.y),
                    size: SIMD2<Float>(34, 14),
                    rotation: sinf(arcA) * 0.20,
                    color: SIMD4<Float>(1.1, 0.65, 0.22, 0.36)
                )
            }
        }

        if case .playing = engine.phase, !engine.isPaused {
            switch engine.player.action {
            case let .digging(floor, col), let .filling(floor, col):
                let isDig: Bool
                if case .digging = engine.player.action { isDig = true } else { isDig = false }
                let arcCol = isDig ? SIMD4<Float>(0.35, 1.15, 1.25, 0.62) : SIMD4<Float>(1.25, 0.95, 0.30, 0.62)
                let tx = Float(ArenaSpec.colCenterX(col)) + shake.x
                let ty = Float(ArenaSpec.floorY(floor)) + 4.0 + shake.y
                emitAdditiveSprite(.softGlow, center: SIMD2<Float>(tx, ty), size: SIMD2<Float>(48, 42), rotation: 0, color: arcCol * 0.28)
                emitAdditiveSprite(.electricArc, center: SIMD2<Float>(tx, ty), size: SIMD2<Float>(30, 16), rotation: time * 19.0, color: arcCol)
            case .none:
                break
            }
        }

        // Velocity-stretched HDR Spark Streaks from GameEngine
        for sp in engine.sparks {
            let life = Float(max(0.0, 1.0 - sp.age / sp.lifetime))
            let vel = SIMD2<Float>(Float(sp.vel.x), Float(sp.vel.y))
            let spd = simd_length(vel)
            let ang = spd > 1.0 ? atan2f(vel.y, vel.x) : 0
            let len = max(8.0, min(28.0, Float(sp.size) * 3.8 + spd * 0.08))
            let thick = max(4.0, Float(sp.size) * 2.2)
            emitAdditiveSprite(
                .sparkStreak,
                center: SIMD2<Float>(Float(sp.pos.x), Float(sp.pos.y)) + shake,
                size: SIMD2<Float>(len, thick),
                rotation: ang,
                color: SIMD4<Float>(sp.color.r * 1.45, sp.color.g * 1.45, sp.color.b * 1.45, life)
            )
        }

        // Renderer Visual Particles (Shockwave rings & smoke puffs)
        for vp in vfxParticles {
            let t = vp.age / vp.lifetime
            let scale = mixFloat(vp.startScale, vp.endScale, t: t)
            let fade = 1.0 - t * t
            emitAdditiveSprite(
                vp.sprite,
                center: vp.pos + shake,
                size: vp.size * scale,
                rotation: vp.rotation,
                color: SIMD4<Float>(vp.color.x, vp.color.y, vp.color.z, vp.color.w * fade)
            )
        }
    }

    private func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, t: Float) -> SIMD3<Float> {
        a + (b - a) * t
    }

    private func mixFloat(_ a: Float, _ b: Float, t: Float) -> Float {
        a + (b - a) * t
    }

    // MARK: - HUD & Modern Frosted-Glass Overlays

    private func drawFloatingScores(engine: GameEngine, shake: SIMD2<Float>) {
        for fs in engine.floatingScores {
            let progress = Float(fs.age / fs.lifetime)
            let alpha = max(0.0, 1.0 - progress * progress)
            let popScale: Float = progress < 0.14 ? (0.75 + (progress / 0.14) * 0.35) : 1.05
            emitText(
                fs.text,
                x: Float(fs.pos.x) + shake.x,
                y: Float(fs.pos.y) + shake.y,
                fontSize: 16.0 * popScale,
                style: .display,
                align: .center,
                color: SIMD4<Float>(fs.color.r * 1.3, fs.color.g * 1.3, fs.color.b * 1.3, alpha)
            )
        }
    }

    private func drawHUD(engine: GameEngine, palette: LevelPalette, time: Float) {
        let p1 = SIMD4<Float>(palette.hudPrimary.r, palette.hudPrimary.g, palette.hudPrimary.b, 1.0)
        let p2 = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        let glassFill = SIMD4<Float>(0.025, 0.036, 0.068, 0.78)
        let glassBorder = SIMD4<Float>(palette.girderHighlight.r * 0.75, palette.girderHighlight.g * 0.75, palette.girderHighlight.b * 0.75, 0.42)

        // Top HUD Glass Cards: 1UP Score | HIGH SCORE | LEVEL + OXYGEN BAR
        addPanel(x: 16, y: 10, w: 186, h: 46, cornerRadius: 9, border: 1.2, fill: glassFill, borderColor: glassBorder)
        emitText("1UP SCORE", x: 28, y: 13, fontSize: 9.5, style: .hudLabel, align: .left, color: p1)
        emitText("\(engine.score)", x: 28, y: 27, fontSize: 19.0, style: .hudNumber, align: .left, color: SIMD4<Float>(1, 1, 1, 1))

        addPanel(x: 214, y: 10, w: 292, h: 46, cornerRadius: 9, border: 1.2, fill: glassFill, borderColor: glassBorder)
        emitText("HIGH SCORE", x: 360, y: 13, fontSize: 9.5, style: .hudLabel, align: .center, color: p2)
        emitText("\(engine.highScore)", x: 360, y: 27, fontSize: 19.0, style: .hudNumber, align: .center, color: SIMD4<Float>(1.0, 0.94, 0.55, 1.0))

        addPanel(x: 518, y: 10, w: 186, h: 46, cornerRadius: 9, border: 1.2, fill: glassFill, borderColor: glassBorder)
        emitText("SECTOR DECK", x: 692, y: 13, fontSize: 9.5, style: .hudLabel, align: .right, color: p1)
        emitText("LEVEL \(engine.level)", x: 692, y: 27, fontSize: 17.5, style: .hudNumber, align: .right, color: SIMD4<Float>(1, 1, 1, 1))

        // Segmented Oxygen Gauge Bar
        let oxyRGB: SIMD3<Float>
        if engine.isLowOxygen {
            oxyRGB = (Int(time * 7.0) % 2 == 0) ? SIMD3<Float>(1.25, 0.22, 0.28) : SIMD3<Float>(1.25, 0.85, 0.22)
        } else if engine.oxygenRatio < 0.45 {
            oxyRGB = SIMD3<Float>(1.15, 0.74, 0.14)
        } else {
            oxyRGB = SIMD3<Float>(0.24, 0.96, 1.15)
        }
        let oxyCol = SIMD4<Float>(oxyRGB.x, oxyRGB.y, oxyRGB.z, 1.0)

        addPanel(x: 16, y: 62, w: 688, h: 24, cornerRadius: 7, border: 1.1, fill: glassFill, borderColor: SIMD4<Float>(oxyRGB.x * 0.55, oxyRGB.y * 0.55, oxyRGB.z * 0.55, 0.55))
        emitText("O2", x: 28, y: 65.5, fontSize: 11.5, style: .hudLabel, align: .left, color: oxyCol)
        emitText("\(Int(max(0, engine.oxygen)))", x: 108, y: 64.5, fontSize: 12.5, style: .hudNumber, align: .right, color: SIMD4<Float>(1, 1, 1, 0.95))

        // Segmented Glowing Gauge Track
        let trackX: Float = 122
        let trackY: Float = 68
        let trackW: Float = 570
        let segCount = 30
        let segGap: Float = 3.0
        let segW = (trackW - Float(segCount - 1) * segGap) / Float(segCount)
        let ratio = Float(engine.oxygenRatio)
        for s in 0..<segCount {
            let sx = trackX + Float(s) * (segW + segGap)
            let threshold = Float(s) / Float(segCount)
            let isActive = ratio > threshold
            let fill = isActive ? oxyCol : SIMD4<Float>(0.08, 0.11, 0.18, 0.65)
            addPanel(x: sx, y: trackY, w: segW, h: 12, cornerRadius: 2.5, border: 0, fill: fill, borderColor: fill)
        }

        // Extra Life Flash Banner
        if engine.extraLifeFlashTimer > 0 && Int(time * 8.0) % 2 == 0 {
            emitText("EXTRA LIFE AWARDED!", x: 360, y: 90, fontSize: 20.0, style: .display, align: .center, color: SIMD4<Float>(1.3, 1.15, 0.35, 1.0))
        }

        // Bottom Reserve Helmets + Status Strip
        addPanel(x: 16, y: 716, w: 688, h: 42, cornerRadius: 10, border: 1.0, fill: SIMD4<Float>(0.018, 0.026, 0.048, 0.72), borderColor: glassBorder * SIMD4<Float>(1, 1, 1, 0.7))

        let reserve = max(0, engine.lives - 1)
        let helmetUV = atlas.uvRect(for: .playerHelmetIcon)
        for i in 0..<min(5, reserve) {
            emitOverlaySprite(
                rect: CGRect(x: 28 + Double(i) * 30, y: 724, width: 26, height: 26),
                uv: helmetUV,
                color: SIMD4<Float>(1, 1, 1, 1)
            )
        }
        if reserve == 0 {
            emitText("LAST LIFE", x: 30, y: 728, fontSize: 11.0, style: .hudLabel, align: .left, color: SIMD4<Float>(1.15, 0.32, 0.38, 0.92))
        }

        let padLabel = connectedControllerName.map { "PAD: \($0.uppercased())" } ?? "KEYBOARD + MOUSE"
        emitText(padLabel, x: 360, y: 729, fontSize: 10.5, style: .hudLabel, align: .center, color: SIMD4<Float>(0.72, 0.82, 0.96, 0.75))

        let rightBadge = (isMuted ? "MUTED  •  " : "") + displayMode.title.uppercased()
        emitText(rightBadge, x: 690, y: 729, fontSize: 10.5, style: .hudLabel, align: .right, color: p2 * SIMD4<Float>(1, 1, 1, 0.85))
    }

    private func drawLevelIntroBanner(engine: GameEngine, palette: LevelPalette) {
        let pAcc = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        addPanel(x: 140, y: 248, w: 440, h: 120, cornerRadius: 16, border: 1.8, fill: SIMD4<Float>(0.02, 0.03, 0.07, 0.86), borderColor: pAcc)
        emitText("SECTOR \(engine.level)  •  \(palette.name.uppercased())", x: 360, y: 266, fontSize: 13.0, style: .hudLabel, align: .center, color: pAcc)
        emitText("LEVEL \(engine.level)", x: 360, y: 288, fontSize: 34.0, style: .titleLogo, align: .center, color: SIMD4<Float>(1.15, 1.18, 1.25, 1.0))
        emitText("DIG PLASMA TRAPS & DROP MONSTERS!", x: 360, y: 334, fontSize: 13.0, style: .body, align: .center, color: SIMD4<Float>(0.86, 0.94, 1.0, 0.92))
    }

    private func drawLevelClearOverlay(bonus: OxygenBonusState, palette: LevelPalette) {
        let pAcc = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        addPanel(x: 130, y: 240, w: 460, h: 175, cornerRadius: 16, border: 2.0, fill: SIMD4<Float>(0.02, 0.035, 0.08, 0.90), borderColor: pAcc)
        emitText("SECTOR CLEARED!", x: 360, y: 262, fontSize: 30.0, style: .titleLogo, align: .center, color: SIMD4<Float>(1.25, 1.12, 0.35, 1.0))
        emitText("OXYGEN BONUS   +\(bonus.pointsAdded)", x: 360, y: 320, fontSize: 19.0, style: .hudNumber, align: .center, color: pAcc)
        emitText("REMAINING OXYGEN   \(bonus.remainingOxygen)", x: 360, y: 362, fontSize: 14.0, style: .hudLabel, align: .center, color: SIMD4<Float>(0.90, 0.95, 1.0, 0.90))
    }

    private func drawTitleOverlay(engine: GameEngine, palette: LevelPalette, time: Float) {
        let border = SIMD4<Float>(palette.girderHighlight.r, palette.girderHighlight.g, palette.girderHighlight.b, 0.72)
        let accent = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        addPanel(x: 64, y: 98, w: 592, h: 596, cornerRadius: 18, border: 1.8, fill: SIMD4<Float>(0.016, 0.024, 0.055, 0.84), borderColor: border)

        // Hero Title
        emitText("MONSTERS", x: 360, y: 112, fontSize: 52.0, style: .titleLogo, align: .center, color: SIMD4<Float>(1.30, 0.28, 0.38, 1.0))
        emitText("SPACE PANIC  •  REMASTERED EDITION", x: 360, y: 176, fontSize: 13.0, style: .hudLabel, align: .center, color: accent)

        // Monster Portrait Scoring Legend Card
        addPanel(x: 92, y: 204, w: 536, h: 72, cornerRadius: 12, border: 1.0, fill: SIMD4<Float>(0.03, 0.048, 0.095, 0.78), borderColor: SIMD4<Float>(1, 1, 1, 0.14))

        let legend: [(SpriteID, String, String, SIMD4<Float>, Float)] = [
            (.redWalk0, "1 FLOOR DROP", "100 PTS", SIMD4<Float>(1.25, 0.35, 0.42, 1.0), 178),
            (.greenWalk0, "2 FLOOR DROP", "400 PTS", SIMD4<Float>(0.35, 1.20, 0.55, 1.0), 360),
            (.blueWalk0, "3 FLOOR DROP", "900 PTS", SIMD4<Float>(0.35, 0.85, 1.30, 1.0), 542)
        ]
        for (sp, rule, pts, col, cx) in legend {
            emitOverlaySprite(rect: CGRect(x: Double(cx - 72), y: 221, width: 48, height: 39), uv: atlas.uvRect(for: sp), color: SIMD4<Float>(1, 1, 1, 1))
            emitText(rule, x: cx - 18, y: 220, fontSize: 10.0, style: .hudLabel, align: .left, color: SIMD4<Float>(0.85, 0.92, 1.0, 0.90))
            emitText(pts, x: cx - 18, y: 237, fontSize: 13.5, style: .hudNumber, align: .left, color: col)
        }

        // High Scores Leaderboard
        emitText("HALL OF FAME", x: 360, y: 292, fontSize: 15.0, style: .heading, align: .center, color: border)
        addPanel(x: 112, y: 318, w: 496, h: 224, cornerRadius: 12, border: 1.0, fill: SIMD4<Float>(0.015, 0.022, 0.048, 0.68), borderColor: SIMD4<Float>(1, 1, 1, 0.12))

        for (idx, entry) in engine.highScoreStore.entries.enumerated() {
            let rowY = 328 + Float(idx) * 25.5
            let col: SIMD4<Float> = idx == 0
                ? SIMD4<Float>(1.25, 1.05, 0.32, 1.0)
                : (idx == 1 ? SIMD4<Float>(0.90, 0.95, 1.05, 0.96) : SIMD4<Float>(0.78, 0.86, 0.96, 0.88))
            emitText("\(idx + 1).", x: 146, y: rowY, fontSize: 13.5, style: .hudNumber, align: .left, color: col)
            emitText(entry.initials, x: 204, y: rowY, fontSize: 13.5, style: .hudNumber, align: .left, color: col)
            emitText("\(entry.score)", x: 472, y: rowY, fontSize: 13.5, style: .hudNumber, align: .right, color: col)
            emitText("LV \(entry.level)", x: 576, y: rowY, fontSize: 12.5, style: .hudLabel, align: .right, color: SIMD4<Float>(palette.hudPrimary.r, palette.hudPrimary.g, palette.hudPrimary.b, 0.95))
        }

        // Pulsing Start Prompt Pill
        let promptPulse: Float = 0.72 + 0.28 * sinf(time * 4.5)
        let prompt: String
        switch activeGlyphStyle {
        case .playStation:   prompt = "PRESS CROSS (✕) TO DEPLOY"
        case .xbox:          prompt = "PRESS A TO DEPLOY"
        case .keyboardMouse: prompt = "CLICK OR PRESS SPACE TO DEPLOY"
        }
        addPanel(x: 162, y: 558, w: 396, h: 42, cornerRadius: 21, border: 1.5, fill: SIMD4<Float>(0.04, 0.14, 0.26, 0.82 * promptPulse), borderColor: accent * SIMD4<Float>(1, 1, 1, promptPulse))
        emitText(prompt, x: 360, y: 569, fontSize: 14.5, style: .heading, align: .center, color: SIMD4<Float>(1.2, 1.2, 1.2, promptPulse))

        emitText("DIG PLASMA TRAPS, LURE MONSTERS IN, FILL TO DROP THEM!", x: 360, y: 616, fontSize: 11.5, style: .body, align: .center, color: accent)
        emitText("P PAUSE   •   G DISPLAY MODE   •   M MUTE   •   F FULLSCREEN", x: 360, y: 644, fontSize: 10.5, style: .hudLabel, align: .center, color: SIMD4<Float>(0.68, 0.78, 0.92, 0.82))
    }

    private func drawHighScoreEntryOverlay(state: HighScoreEntryState, palette: LevelPalette, time: Float) {
        let gold = SIMD4<Float>(1.25, 1.05, 0.30, 1.0)
        let acc = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        addPanel(x: 90, y: 185, w: 540, h: 336, cornerRadius: 16, border: 2.0, fill: SIMD4<Float>(0.02, 0.03, 0.07, 0.92), borderColor: gold)

        emitText("NEW HIGH SCORE!", x: 360, y: 208, fontSize: 30.0, style: .titleLogo, align: .center, color: gold)
        emitText("SCORE \(state.score)   •   LEVEL \(state.level)", x: 360, y: 256, fontSize: 15.0, style: .hudNumber, align: .center, color: acc)
        emitText("ENTER YOUR INITIALS", x: 360, y: 294, fontSize: 13.0, style: .hudLabel, align: .center, color: SIMD4<Float>(1, 1, 1, 0.92))

        let blink = Int(time * 5.0) % 2 == 0
        for slot in 0..<3 {
            let cx = 278 + Float(slot) * 82
            let ch = String(HighScoreEntryState.alphabet[state.letters[slot]])
            let isActive = slot == state.activeSlot
            addPanel(
                x: cx - 30,
                y: 338,
                w: 60,
                h: 68,
                cornerRadius: 10,
                border: isActive ? 2.2 : 1.0,
                fill: SIMD4<Float>(0.04, 0.06, 0.14, 0.85),
                borderColor: isActive ? (blink ? acc : gold) : SIMD4<Float>(1, 1, 1, 0.25)
            )
            emitText(ch, x: cx, y: 349, fontSize: 34.0, style: .titleLogo, align: .center, color: isActive ? gold : SIMD4<Float>(1, 1, 1, 1))
        }

        let hint: String
        switch activeGlyphStyle {
        case .playStation:   hint = "D-PAD LETTER / SLOT   •   CROSS NEXT   •   CIRCLE BACK"
        case .xbox:          hint = "D-PAD LETTER / SLOT   •   A NEXT   •   B BACK"
        case .keyboardMouse: hint = "TYPE INITIALS OR ARROWS + RETURN TO SAVE"
        }
        emitText(hint, x: 360, y: 458, fontSize: 11.0, style: .hudLabel, align: .center, color: SIMD4<Float>(0.72, 0.82, 0.96, 0.85))
    }

    private func drawGameOverOverlay(engine: GameEngine, palette: LevelPalette, time: Float) {
        let pri = SIMD4<Float>(palette.hudPrimary.r, palette.hudPrimary.g, palette.hudPrimary.b, 1.0)
        let acc = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        addPanel(x: 80, y: 120, w: 560, h: 482, cornerRadius: 18, border: 2.0, fill: SIMD4<Float>(0.018, 0.024, 0.055, 0.90), borderColor: pri)

        emitText("GAME OVER", x: 360, y: 144, fontSize: 40.0, style: .titleLogo, align: .center, color: pri)
        emitText("FINAL SCORE \(engine.score)   •   LEVEL \(engine.level)", x: 360, y: 198, fontSize: 15.0, style: .hudNumber, align: .center, color: SIMD4<Float>(1.2, 1.05, 0.35, 1.0))

        emitText("HIGH SCORES", x: 360, y: 236, fontSize: 14.0, style: .heading, align: .center, color: acc)
        addPanel(x: 120, y: 262, w: 480, h: 218, cornerRadius: 12, border: 1.0, fill: SIMD4<Float>(0.015, 0.020, 0.044, 0.72), borderColor: SIMD4<Float>(1, 1, 1, 0.12))

        for (idx, entry) in engine.highScoreStore.entries.enumerated() {
            let rowY = 272 + Float(idx) * 25.0
            let col = entry.score == engine.score ? SIMD4<Float>(1.25, 1.05, 0.35, 1.0) : SIMD4<Float>(0.85, 0.90, 0.98, 0.92)
            emitText("\(idx + 1).", x: 152, y: rowY, fontSize: 13.0, style: .hudNumber, align: .left, color: col)
            emitText(entry.initials, x: 208, y: rowY, fontSize: 13.0, style: .hudNumber, align: .left, color: col)
            emitText("\(entry.score)", x: 468, y: rowY, fontSize: 13.0, style: .hudNumber, align: .right, color: col)
            emitText("LV \(entry.level)", x: 568, y: rowY, fontSize: 12.0, style: .hudLabel, align: .right, color: pri)
        }

        let pulse: Float = 0.72 + 0.28 * sinf(time * 4.5)
        let prompt: String
        switch activeGlyphStyle {
        case .playStation:   prompt = "PRESS CROSS (✕) TO PLAY AGAIN"
        case .xbox:          prompt = "PRESS A TO PLAY AGAIN"
        case .keyboardMouse: prompt = "CLICK OR PRESS SPACE TO PLAY AGAIN"
        }
        addPanel(x: 162, y: 522, w: 396, h: 42, cornerRadius: 21, border: 1.5, fill: SIMD4<Float>(0.04, 0.14, 0.26, 0.80 * pulse), borderColor: acc * SIMD4<Float>(1, 1, 1, pulse))
        emitText(prompt, x: 360, y: 533, fontSize: 14.0, style: .heading, align: .center, color: SIMD4<Float>(1.2, 1.2, 1.2, pulse))
    }

    private func drawPauseOverlay(engine: GameEngine, palette: LevelPalette) {
        let acc = SIMD4<Float>(palette.hudAccent.r, palette.hudAccent.g, palette.hudAccent.b, 1.0)
        addPanel(x: 0, y: 0, w: Float(ArenaSpec.width), h: Float(ArenaSpec.height), cornerRadius: 0, border: 0, fill: SIMD4<Float>(0, 0, 0, 0.56), borderColor: .zero)
        addPanel(x: 72, y: 196, w: 576, h: 356, cornerRadius: 18, border: 2.0, fill: SIMD4<Float>(0.02, 0.03, 0.07, 0.94), borderColor: acc)

        emitText("PAUSED", x: 360, y: 218, fontSize: 38.0, style: .titleLogo, align: .center, color: SIMD4<Float>(1.25, 1.05, 0.35, 1.0))

        let lines: [String]
        switch activeGlyphStyle {
        case .playStation:
            lines = [
                "STICKS / D-PAD  :  WALK & CLIMB",
                "SQUARE / L1 / L2  :  DIG     •     CIRCLE / R1 / R2  :  FILL",
                "CROSS  :  SMART DIG / FILL",
                "OPTIONS  :  RESUME     •     G  :  DISPLAY MODE",
                "M  :  MUTE     •     F  :  FULLSCREEN"
            ]
        case .xbox:
            lines = [
                "STICKS / D-PAD  :  WALK & CLIMB",
                "X / LB / LT  :  DIG     •     B / RB / RT  :  FILL",
                "A  :  SMART DIG / FILL",
                "MENU  :  RESUME     •     G  :  DISPLAY MODE",
                "M  :  MUTE     •     F  :  FULLSCREEN"
            ]
        case .keyboardMouse:
            lines = [
                "ARROWS / WASD / MOUSE  :  WALK & CLIMB",
                "SPACE / LEFT CLICK  :  SMART DIG / FILL",
                "J / Q  :  DIG     •     K / E / RIGHT CLICK  :  FILL",
                "G  :  DISPLAY MODE  (\(displayMode.title.uppercased()))",
                "P / ESC  :  RESUME     •     M  :  MUTE"
            ]
        }

        for (idx, line) in lines.enumerated() {
            emitText(line, x: 360, y: 292 + Float(idx) * 34, fontSize: 13.0, style: .body, align: .center, color: SIMD4<Float>(0.88, 0.94, 1.0, 0.95))
        }

        emitText("LEVEL \(engine.level)   •   SCORE \(engine.score)", x: 360, y: 496, fontSize: 15.0, style: .hudNumber, align: .center, color: SIMD4<Float>(palette.hudPrimary.r, palette.hudPrimary.g, palette.hudPrimary.b, 1.0))
    }

    // MARK: - Low-Level Batch Helpers

    private func emitLitQuad(
        rect: CGRect,
        uv: SIMD4<Float>,
        color: SIMD4<Float>,
        emissiveTint: SIMD4<Float>,
        params: SIMD4<Float>
    ) {
        let x0 = Float(rect.minX)
        let y0 = Float(rect.minY)
        let x1 = Float(rect.maxX)
        let y1 = Float(rect.maxY)

        let v0 = LitSpriteVertex(pos: SIMD2<Float>(x0, y0), uv: SIMD2<Float>(uv.x, uv.y), color: color, emissiveTint: emissiveTint, params: params)
        let v1 = LitSpriteVertex(pos: SIMD2<Float>(x1, y0), uv: SIMD2<Float>(uv.z, uv.y), color: color, emissiveTint: emissiveTint, params: params)
        let v2 = LitSpriteVertex(pos: SIMD2<Float>(x1, y1), uv: SIMD2<Float>(uv.z, uv.w), color: color, emissiveTint: emissiveTint, params: params)
        let v3 = LitSpriteVertex(pos: SIMD2<Float>(x0, y1), uv: SIMD2<Float>(uv.x, uv.w), color: color, emissiveTint: emissiveTint, params: params)
        litVertices.append(contentsOf: [v0, v1, v2, v0, v2, v3])
    }

    private func emitLitQuadRotated(
        center: SIMD2<Float>,
        size: SIMD2<Float>,
        rotation: Float,
        uv: SIMD4<Float>,
        color: SIMD4<Float>,
        emissiveTint: SIMD4<Float>,
        params: SIMD4<Float>
    ) {
        let hw = size.x * 0.5
        let hh = size.y * 0.5
        let c = cosf(rotation)
        let s = sinf(rotation)
        func rot(_ dx: Float, _ dy: Float) -> SIMD2<Float> {
            center + SIMD2<Float>(dx * c - dy * s, dx * s + dy * c)
        }
        let v0 = LitSpriteVertex(pos: rot(-hw, -hh), uv: SIMD2<Float>(uv.x, uv.y), color: color, emissiveTint: emissiveTint, params: params)
        let v1 = LitSpriteVertex(pos: rot( hw, -hh), uv: SIMD2<Float>(uv.z, uv.y), color: color, emissiveTint: emissiveTint, params: params)
        let v2 = LitSpriteVertex(pos: rot( hw,  hh), uv: SIMD2<Float>(uv.z, uv.w), color: color, emissiveTint: emissiveTint, params: params)
        let v3 = LitSpriteVertex(pos: rot(-hw,  hh), uv: SIMD2<Float>(uv.x, uv.w), color: color, emissiveTint: emissiveTint, params: params)
        litVertices.append(contentsOf: [v0, v1, v2, v0, v2, v3])
    }

    private func emitAdditiveSprite(
        _ sprite: SpriteID,
        center: SIMD2<Float>,
        size: SIMD2<Float>,
        rotation: Float,
        color: SIMD4<Float>
    ) {
        let uv = atlas.uvRect(for: sprite)
        let hw = size.x * 0.5
        let hh = size.y * 0.5
        let c = cosf(rotation)
        let s = sinf(rotation)
        func rot(_ dx: Float, _ dy: Float) -> SIMD2<Float> {
            center + SIMD2<Float>(dx * c - dy * s, dx * s + dy * c)
        }
        let v0 = LitSpriteVertex(pos: rot(-hw, -hh), uv: SIMD2<Float>(uv.x, uv.y), color: color)
        let v1 = LitSpriteVertex(pos: rot( hw, -hh), uv: SIMD2<Float>(uv.z, uv.y), color: color)
        let v2 = LitSpriteVertex(pos: rot( hw,  hh), uv: SIMD2<Float>(uv.z, uv.w), color: color)
        let v3 = LitSpriteVertex(pos: rot(-hw,  hh), uv: SIMD2<Float>(uv.x, uv.w), color: color)
        additiveVertices.append(contentsOf: [v0, v1, v2, v0, v2, v3])
    }

    private func addPanel(
        x: Float,
        y: Float,
        w: Float,
        h: Float,
        cornerRadius: Float,
        border: Float,
        fill: SIMD4<Float>,
        borderColor: SIMD4<Float>
    ) {
        let hw = w * 0.5
        let hh = h * 0.5
        let pad: Float = 6.0 // extra margin outside rounded rect for crisp AA outer shadow feathering
        let sr = SIMD4<Float>(hw, hh, cornerRadius, border)
        let x0 = x - pad
        let y0 = y - pad
        let x1 = x + w + pad
        let y1 = y + h + pad

        let v0 = UIPanelVertex(pos: SIMD2<Float>(x0, y0), localPos: SIMD2<Float>(-hw - pad, -hh - pad), sizeRadius: sr, fillColor: fill, borderColor: borderColor)
        let v1 = UIPanelVertex(pos: SIMD2<Float>(x1, y0), localPos: SIMD2<Float>( hw + pad, -hh - pad), sizeRadius: sr, fillColor: fill, borderColor: borderColor)
        let v2 = UIPanelVertex(pos: SIMD2<Float>(x1, y1), localPos: SIMD2<Float>( hw + pad,  hh + pad), sizeRadius: sr, fillColor: fill, borderColor: borderColor)
        let v3 = UIPanelVertex(pos: SIMD2<Float>(x0, y1), localPos: SIMD2<Float>(-hw - pad,  hh + pad), sizeRadius: sr, fillColor: fill, borderColor: borderColor)
        panelVertices.append(contentsOf: [v0, v1, v2, v0, v2, v3])
    }

    private enum TextAlign {
        case left, center, right
    }

    private func emitText(
        _ string: String,
        x: Float,
        y: Float,
        fontSize: Float,
        style: TextAtlasRenderer.TextStyle,
        align: TextAlign,
        color: SIMD4<Float>
    ) {
        guard let cached = textCache.entry(for: string, fontSize: fontSize, style: style) else { return }
        let w = cached.logicalSize.x
        let h = cached.logicalSize.y
        let pad: Float = ceil(fontSize * 0.35 + 4.0)
        let drawX: Float
        switch align {
        case .left:   drawX = x - pad
        case .center: drawX = x - w * 0.5
        case .right:  drawX = x - (w - pad)
        }
        let drawY = y - ceil(fontSize * 0.30 + 4.0)

        let v0 = TextVertex(pos: SIMD2<Float>(drawX,     drawY),     uv: SIMD2<Float>(0, 0), color: color)
        let v1 = TextVertex(pos: SIMD2<Float>(drawX + w, drawY),     uv: SIMD2<Float>(1, 0), color: color)
        let v2 = TextVertex(pos: SIMD2<Float>(drawX + w, drawY + h), uv: SIMD2<Float>(1, 1), color: color)
        let v3 = TextVertex(pos: SIMD2<Float>(drawX,     drawY + h), uv: SIMD2<Float>(0, 1), color: color)
        textCommands.append(TextDrawCmd(texture: cached.texture, vertices: [v0, v1, v2, v0, v2, v3]))
    }

    private func emitOverlaySprite(rect: CGRect, uv: SIMD4<Float>, color: SIMD4<Float>) {
        let x0 = Float(rect.minX)
        let y0 = Float(rect.minY)
        let x1 = Float(rect.maxX)
        let y1 = Float(rect.maxY)
        let v0 = TextVertex(pos: SIMD2<Float>(x0, y0), uv: SIMD2<Float>(uv.x, uv.y), color: color)
        let v1 = TextVertex(pos: SIMD2<Float>(x1, y0), uv: SIMD2<Float>(uv.z, uv.y), color: color)
        let v2 = TextVertex(pos: SIMD2<Float>(x1, y1), uv: SIMD2<Float>(uv.z, uv.w), color: color)
        let v3 = TextVertex(pos: SIMD2<Float>(x0, y1), uv: SIMD2<Float>(uv.x, uv.w), color: color)
        textCommands.append(TextDrawCmd(texture: atlas.albedoTexture, vertices: [v0, v1, v2, v0, v2, v3]))
    }
}
