import AppKit
import BBCFrame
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
        // The BBC frame at 2x: a 2048 x 1536 picture over the 128-pixel strip.
        let points = FrameLayout.logical
        let px = (w: 2048, h: 1664)
        let layout = FrameLayout.fit(points)
        scene.debugSetView(layout.picture.size, pixelHeight: layout.picture.height * 2)
        scene.stripRect = layout.strip
        scene.hostViewSize = points
        let frame = FrameData()

        func shoot(_ name: String) {
            scene.buildFrame(frame)
            frame.picturePx = layout.picturePixels(viewSize: points, targetWidth: px.w, targetHeight: px.h)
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

        scene.debugAdvanceTitle(2.5)
        shoot("00_title")
        scene.pressKey(5)
        shoot("07_high_scores")
        scene.pressKey(6)
        shoot("08_controls")
        scene.pressKey(7)
        shoot("09_scoring")
        scene.displayMode = .micro
        shoot("10_scoring_micro")
        scene.pressKey(7)
        shoot("10_title_micro")
        scene.displayMode = .modern

        let e = scene.engine

        // Level 1 (Acorn Cyan Steel): active digging & trapped Red monster
        e.clearForTesting(level: 1)
        e.setHoleForTesting(floor: 1, col: 10, progress: 1.0)
        e.setHoleForTesting(floor: 2, col: 22, progress: 0.5)
        e.setHoleForTesting(floor: 3, col: 4, progress: 0.75)
        e.setHoleForTesting(floor: 4, col: 20, progress: 0.25)
        e.spawnTestMonster(kind: .red, floor: 1, col: 9, dirX: 1, speed: 90)
        e.spawnTestMonster(kind: .red, floor: 0, col: 20, dirX: -1, speed: 70)
        e.spawnTestMonster(kind: .red, floor: 3, col: 9, dirX: 1, speed: 70)
        e.setPlayerForTesting(floor: 2, col: 23, facing: -1)
        scene.debugPump(input: PlayerInput(digHeld: true), seconds: 0.35)
        shoot("02_level1")

        // Level 2 (Emerald Foundry): Red + Green Boss + 2-floor aligned trap (diggable col 8)
        e.clearForTesting(level: 2)
        e.setHoleForTesting(floor: 1, col: 12, progress: 1.0)
        e.setHoleForTesting(floor: 2, col: 12, progress: 1.0)
        e.setHoleForTesting(floor: 3, col: 25, progress: 0.5)
        e.spawnTestMonster(kind: .green, floor: 1, col: 11, dirX: 1, speed: 95)
        e.spawnTestMonster(kind: .red, floor: 0, col: 22, dirX: -1, speed: 75)
        e.spawnTestMonster(kind: .green, floor: 3, col: 17, dirX: 1, speed: 75)
        e.setPlayerForTesting(floor: 1, col: 7, facing: 1)
        scene.debugPump(input: PlayerInput(), seconds: 0.35)
        shoot("03_level2_emerald")

        // Level 4 (Amber Scaffolding): Red, Green & Blue Super Boss
        e.clearForTesting(level: 4)
        e.setHoleForTesting(floor: 2, col: 15, progress: 1.0)
        e.setHoleForTesting(floor: 1, col: 20, progress: 0.75)
        e.spawnTestMonster(kind: .blue, floor: 1, col: 9, dirX: 1, speed: 85)
        e.spawnTestMonster(kind: .green, floor: 3, col: 24, dirX: -1, speed: 80)
        e.spawnTestMonster(kind: .red, floor: 4, col: 8, dirX: 1, speed: 80)
        e.setPlayerForTesting(floor: 2, col: 14, facing: 1)
        scene.debugPump(input: PlayerInput(fillHeld: true), seconds: 0.25)
        shoot("04_level4_amber")

        // Level 3 (Crimson Reactor): monster cascade & display modes
        e.clearForTesting(level: 3)
        e.setHoleForTesting(floor: 0, col: 11, progress: 1.0)
        e.setHoleForTesting(floor: 2, col: 15, progress: 0.25)
        e.spawnTestMonster(kind: .green, floor: 0, col: 10, dirX: 1, speed: 90)
        e.spawnTestMonster(kind: .red, floor: 2, col: 20, dirX: -1, speed: 80)
        e.spawnTestMonster(kind: .blue, floor: 3, col: 6, dirX: 1, speed: 85)
        e.setPlayerForTesting(floor: 0, col: 8, facing: 1)
        scene.debugPump(input: PlayerInput(), seconds: 0.35)
        shoot("05_level3_crimson")

        scene.displayMode = .micro
        shoot("11_micro")
        scene.displayMode = .modern
        // The monsters' poses: one of each kind in a hole and one of each walking
        e.clearForTesting(level: 4)
        for (i, k) in [MonsterKind.red, .green, .blue].enumerated() {
            e.setHoleForTesting(floor: 2, col: 8 + i * 5, progress: 1.0)
            e.spawnTestMonster(kind: k, floor: 2, col: 7 + i * 5, dirX: 1, speed: 90)
            e.spawnTestMonster(kind: k, floor: 4, col: 10 + i * 4, dirX: 1, speed: 80)
        }
        e.setPlayerForTesting(floor: 0, col: 28, facing: -1)
        for _ in 0 ..< 400 {
            scene.debugPump(input: PlayerInput(), seconds: 1.0 / 60)
            let trapped = e.monsters.filter { if case .trapped = $0.state { return true } else { return false } }.count
            if trapped == 3 { break }
        }
        shoot("14_monsters")
        scene.displayMode = .micro
        shoot("14_monsters_micro")
        scene.displayMode = .modern
        // One on a ladder, seen from behind
        for _ in 0 ..< 3000 {
            scene.debugPump(input: PlayerInput(), seconds: 1.0 / 60)
            if e.monsters.contains(where: { if case .climbing = $0.state { return abs($0.pos.y - ArenaSpec.floorY($0.floor)) > 40 } else { return false } }) { break }
        }
        shoot("15_monster_climbing")
        // A green boss dropped only one floor: stunned, not killed
        e.clearForTesting(level: 2)
        e.setHoleForTesting(floor: 1, col: 12, progress: 1.0)
        e.spawnTestMonster(kind: .green, floor: 1, col: 11, dirX: 1, speed: 95)
        e.setPlayerForTesting(floor: 1, col: 13, facing: -1)
        for i in 0 ..< 400 {
            scene.debugPump(input: PlayerInput(fillHeld: i > 40), seconds: 1.0 / 60)
            if e.monsters.contains(where: { if case .stunned = $0.state { return true } else { return false } }) { break }
        }
        scene.debugPump(input: PlayerInput(), seconds: 0.3)
        shoot("16_monster_stunned")
        scene.debugPause()
        shoot("12_pause")
        scene.debugResume()
        e.addPointsForTesting(20_000)
        scene.debugBeginInitials()
        shoot("13_initials")
    }
}
