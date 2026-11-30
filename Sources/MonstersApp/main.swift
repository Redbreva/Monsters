import AppKit
import Foundation
import Metal
import MonstersCore

private func savePreviewPNG(_ cgImage: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "MonstersPreview", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

@MainActor
private func runPreviewExport(outputDir: String) -> Never {
    guard let device = MTLCreateSystemDefaultDevice(),
          let renderer = MetalRenderer(device: device, colorPixelFormat: .bgra8Unorm) else {
        fputs("Failed to initialize Metal GPU preview renderer\n", stderr)
        exit(1)
    }

    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

    let size = CGSize(width: 900, height: 960)

    // 1. Title screen preview
    let titleEngine = GameEngine()
    guard let titleImg = renderer.renderOffscreenImage(engine: titleEngine, time: 2.4, pixelSize: size) else {
        fputs("Failed to render title preview\n", stderr)
        exit(1)
    }

    // 2. Active gameplay showcase preview (Level 1 + Red/Green/Blue monsters + open hole + sparks + floating score)
    let playEngine = GameEngine()
    playEngine.clearForTesting(level: 1)
    playEngine.addPointsForTesting(2_450)
    playEngine.setHoleForTesting(floor: 1, col: 6, progress: 1.0)
    playEngine.setHoleForTesting(floor: 2, col: 11, progress: 0.55)
    let trappedId = playEngine.spawnTestMonster(kind: .red, floor: 1, col: 5, dirX: 1, speed: 120.0)
    for _ in 0..<24 {
        playEngine.update(dt: 1.0 / 60.0)
        if let m = playEngine.monsters.first(where: { $0.id == trappedId }), case .trapped = m.state {
            break
        }
    }
    // Showcase a mid-flight falling monster + patrol monsters + live dig sparks
    playEngine.setHoleForTesting(floor: 0, col: 11, progress: 1.0)
    let greenDrop = playEngine.spawnTestMonster(kind: .green, floor: 0, col: 10, dirX: 1, speed: 120.0)
    for _ in 0..<24 {
        playEngine.update(dt: 1.0 / 60.0)
        if let m = playEngine.monsters.first(where: { $0.id == greenDrop }), case .trapped = m.state {
            break
        }
    }
    playEngine.spawnTestMonster(kind: .green, floor: 0, col: 4, dirX: 1, speed: 75.0)
    playEngine.spawnTestMonster(kind: .blue, floor: 3, col: 7, dirX: 1, speed: 82.0)
    playEngine.spawnTestMonster(kind: .red, floor: 4, col: 13, dirX: -1, speed: 75.0)
    // Position miner on floor 2 col 10 digging adjacent col 11 using smartActionHeld to verify smart-dig!
    playEngine.setPlayerForTesting(floor: 2, col: 10, facing: 1)
    for _ in 0..<18 {
        playEngine.update(dt: 1.0 / 60.0, input: PlayerInput(smartActionHeld: true))
    }

    guard let playImg = renderer.renderOffscreenImage(engine: playEngine, time: 3.6, pixelSize: size) else {
        fputs("Failed to render gameplay preview\n", stderr)
        exit(1)
    }

    do {
        try savePreviewPNG(titleImg, to: outURL.appendingPathComponent("title.png"))
        try savePreviewPNG(playImg, to: outURL.appendingPathComponent("gameplay.png"))
        print("Exported GPU previews to \(outURL.path)")
    } catch {
        fputs("Failed saving preview PNGs: \(error)\n", stderr)
        exit(1)
    }
    exit(0)
}

MainActor.assumeIsolated {
    if let idx = CommandLine.arguments.firstIndex(of: "--render-preview"),
       idx + 1 < CommandLine.arguments.count {
        runPreviewExport(outputDir: CommandLine.arguments[idx + 1])
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
