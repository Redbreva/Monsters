import AppKit
import ImageIO
import Metal
import MonstersCore
import UniformTypeIdentifiers

/// Renders staged screenshots headlessly (`MonstersApp --snapshot <dir>`).
enum Snapshot {
    static func run(outputDirectory: String) {
        guard let device = MTLCreateSystemDefaultDevice(), let renderer = Renderer(device: device) else {
            print("snapshot: no Metal device")
            return
        }
        let dir = URL(fileURLWithPath: outputDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let audio = AudioEngine()
        audio.masterMuted = true
        let input = InputManager()
        let scene = GameScene(renderer: renderer, audio: audio, input: input)
        let points = CGSize(width: 1440, height: 900)
        let px = (w: 1920, h: 1200)
        scene.debugSetView(points, pixelHeight: CGFloat(px.h))
        let frame = FrameData()

        func shoot(_ name: String) {
            scene.buildFrame(frame)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: renderer.outputFormat, width: px.w, height: px.h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .shared
            guard let tex = device.makeTexture(descriptor: d), let cb = renderer.queue.makeCommandBuffer() else { return }
            renderer.render(frame, to: tex, commandBuffer: cb)
            cb.commit()
            cb.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: px.w * px.h * 4)
            tex.getBytes(&bytes, bytesPerRow: px.w * 4, from: MTLRegionMake2D(0, 0, px.w, px.h), mipmapLevel: 0)
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
            guard let ctx = CGContext(data: &bytes, width: px.w, height: px.h, bitsPerComponent: 8, bytesPerRow: px.w * 4, space: cs,
                                      bitmapInfo: info), let img = ctx.makeImage() else { return }
            let url = dir.appendingPathComponent(name + ".png")
            if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, img, nil)
                CGImageDestinationFinalize(dest)
            }
            print("wrote \(url.path)")
        }

        // Title + High Scores
        scene.debugAdvanceTitle(3)
        shoot("00_title")
        scene.debugAdvanceTitle(8)
        shoot("01_title_scores")

        let e = scene.engine

        // Level 1 (Acorn Cyan Steel): active digging & trapped Red monster
        e.clearForTesting(level: 1)
        e.setHoleForTesting(floor: 1, col: 7, progress: 1.0)
        e.spawnTestMonster(kind: .red, floor: 1, col: 6, dirX: 1, speed: 90)
        e.spawnTestMonster(kind: .red, floor: 0, col: 12, dirX: -1, speed: 70)
        e.spawnTestMonster(kind: .red, floor: 3, col: 4, dirX: 1, speed: 70)
        e.setPlayerForTesting(floor: 2, col: 10, facing: 1)
        scene.debugPump(input: PlayerInput(digHeld: true), seconds: 0.35)
        shoot("02_level1")

        // Level 2 (Emerald Foundry): Red + Green Boss + 2-floor aligned trap (diggable col 8)
        e.clearForTesting(level: 2)
        e.setHoleForTesting(floor: 1, col: 8, progress: 1.0)
        e.setHoleForTesting(floor: 2, col: 8, progress: 1.0)
        e.spawnTestMonster(kind: .green, floor: 1, col: 7, dirX: 1, speed: 95)
        e.spawnTestMonster(kind: .red, floor: 0, col: 14, dirX: -1, speed: 75)
        e.spawnTestMonster(kind: .green, floor: 3, col: 10, dirX: 1, speed: 75)
        e.setPlayerForTesting(floor: 1, col: 6, facing: 1)
        scene.debugPump(input: PlayerInput(), seconds: 0.35)
        shoot("03_level2_emerald")

        // Level 4 (Amber Scaffolding): Red, Green & Blue Super Boss
        e.clearForTesting(level: 4)
        e.setHoleForTesting(floor: 2, col: 11, progress: 1.0)
        e.spawnTestMonster(kind: .blue, floor: 1, col: 6, dirX: 1, speed: 85)
        e.spawnTestMonster(kind: .green, floor: 3, col: 14, dirX: -1, speed: 80)
        e.spawnTestMonster(kind: .red, floor: 4, col: 5, dirX: 1, speed: 80)
        e.setPlayerForTesting(floor: 2, col: 10, facing: 1)
        scene.debugPump(input: PlayerInput(fillHeld: true), seconds: 0.25)
        shoot("04_level4_amber")

        // Level 3 (Crimson Reactor): monster cascade & display modes
        e.clearForTesting(level: 3)
        e.setHoleForTesting(floor: 0, col: 8, progress: 1.0)
        e.spawnTestMonster(kind: .green, floor: 0, col: 7, dirX: 1, speed: 90)
        e.spawnTestMonster(kind: .red, floor: 2, col: 13, dirX: -1, speed: 80)
        e.spawnTestMonster(kind: .blue, floor: 3, col: 4, dirX: 1, speed: 85)
        e.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        scene.debugPump(input: PlayerInput(), seconds: 0.35)
        shoot("05_level3_crimson")

        scene.displayMode = .crt
        shoot("10_crt")
        scene.displayMode = .micro
        shoot("11_micro")
        scene.displayMode = .modern
        scene.debugSetView(CGSize(width: 960, height: 900), pixelHeight: 1200)
        shoot("13_narrow")
        scene.debugSetView(points, pixelHeight: CGFloat(px.h))
        scene.debugPause()
        shoot("12_pause")
    }
}
