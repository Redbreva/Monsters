import AppKit
import simd
import MonstersCore

protocol GameSceneHost: AnyObject {
    func toggleFullscreen()
    func quitApp()
}

struct Banner {
    var title: String
    var subtitle: String
    var time: Double
    var duration: Double
    var tint: RGBA
}

extension ColorRGBA {
    var tint: RGBA { color(r, g, b, a) }
    func glowTint(_ k: Float) -> RGBA { glow(color(r, g, b), k) }
}

/// Drives MonstersCore.GameEngine, particle effects, audio and HUD, and builds each rendered frame.
final class GameScene {
    enum Overlay { case none, paused }

    let atlas: Atlas
    let renderer: Renderer
    let audio: AudioEngine
    let input: InputManager
    let effects = Effects()
    let engine: GameEngine
    weak var host: GameSceneHost?

    var displayMode: RenderDisplayMode = .modern
    private var overlay: Overlay = .none
    private var time = 0.0
    private var accumulator = 0.0
    private let fixedStep = 1.0 / 120.0

    // 720 x 768 playfield centered inside an 844-unit tall world with responsive sidebars that never clip or overlap the arena.
    private let viewWorldHeight: Float = 844
    private let minWorldWidth: Float = 1220
    private let cam = SIMD2<Float>(Float(ArenaSpec.width / 2), Float(ArenaSpec.height / 2))
    private var viewPoints = CGSize(width: 1440, height: 900)
    private var pixelHeight: Float = 1800

    private var menuIndex = 0
    private var menuRects: [CGRect] = []
    private var banner: Banner?
    private var fade: Float = 0
    private var gameOverTime = 0.0
    private var lastMouse: CGPoint?
    private var muted = false
    private var lastPhaseKey = ""
    private var heroMovedXThisFrame = false

    init(renderer: Renderer, audio: AudioEngine, input: InputManager) {
        self.renderer = renderer
        self.atlas = renderer.atlas
        self.audio = audio
        self.input = input
        self.engine = GameEngine()
        renderer.setEmptyField()
        audio.startSong(Song.title, loop: true)
    }

    private var effectiveViewWorldHeight: Float {
        let aspect = Float(max(1, viewPoints.width) / max(1, viewPoints.height))
        return max(viewWorldHeight, minWorldWidth / max(0.2, aspect))
    }

    private var scale: Float { Float(viewPoints.height) / effectiveViewWorldHeight }
    private var arenaRect: CGRect {
        let s = CGFloat(scale)
        let left = viewPoints.width / 2 - CGFloat(ArenaSpec.width) / 2 * s
        let bottom = viewPoints.height / 2 - CGFloat(cam.y) * s
        return CGRect(x: left, y: bottom, width: CGFloat(ArenaSpec.width) * s, height: CGFloat(ArenaSpec.height) * s)
    }

    /// Converts engine Y-down logical coordinate to Y-up renderer world coordinate.
    @inline(__always) private func w(_ p: Vec2) -> SIMD2<Float> {
        SIMD2(Float(p.x), Float(ArenaSpec.height - p.y))
    }

    private func viewPointToLogical(_ p: CGPoint) -> Vec2? {
        let s = CGFloat(scale)
        guard s > 0.01 else { return nil }
        let x = Double(cam.x) + (Double(p.x) - Double(viewPoints.width) / 2) / Double(s)
        let yUp = Double(cam.y) + (Double(p.y) - Double(viewPoints.height) / 2) / Double(s)
        return Vec2(min(ArenaSpec.width, max(0, x)), min(ArenaSpec.height, max(0, ArenaSpec.height - yUp)))
    }

    private var palette: LevelPalette { engine.levelConfig.palette }
    private var isTitle: Bool { if case .title = engine.phase { return true }; return false }
    private var isEntry: Bool { if case .highScoreEntry = engine.phase { return true }; return false }

    // MARK: - Commands

    func startGame() {
        engine.startNewGame()
        input.clearAll()
        effects.reset()
        fade = 0
        overlay = .none
        audio.startSong(nil, loop: false)
        audio.trappedOn = false
        banner = Banner(title: "LEVEL \(engine.level)",
                        subtitle: palette.name.uppercased(),
                        time: 0, duration: 2.0, tint: palette.hudAccent.tint)
        menuIndex = 0
        lastPhaseKey = ""
        heroMovedXThisFrame = false
    }

    private func returnToTitle() {
        engine.returnToTitle()
        input.clearAll()
        overlay = .none
        effects.reset()
        audio.trappedOn = false
        audio.startSong(Song.title, loop: true)
        menuIndex = 0
        fade = 0
        heroMovedXThisFrame = false
    }

    func pauseIfPlaying() {
        if !isTitle && !isEntry, overlay == .none, !engine.isPaused {
            engine.togglePause()
            overlay = .paused
            menuIndex = 0
            audio.trappedOn = false
            input.clearAll()
        }
    }

    func toggleMute() {
        muted.toggle()
        audio.masterMuted = muted
    }

    func cycleDisplayMode() {
        displayMode = RenderDisplayMode(rawValue: (displayMode.rawValue + 1) % RenderDisplayMode.allCases.count) ?? .modern
        banner = Banner(title: displayMode.title, subtitle: "DISPLAY MODE", time: 0, duration: 1.5, tint: color(0.45, 0.92, 1))
    }

    // MARK: - Update

    func update(dt rawDt: Double, viewPoints: CGSize, pixelHeight: CGFloat) {
        let dt = min(rawDt, 0.1)
        self.viewPoints = viewPoints
        self.pixelHeight = Float(pixelHeight)
        time += dt
        fade = min(1, fade + Float(dt) * 1.8)
        input.isInGameplay = (!isTitle && !isEntry && overlay == .none)

        if input.wasPressed(InputManager.K.m) && !isEntry { toggleMute() }
        if input.wasPressed(InputManager.K.g) && !isEntry { cycleDisplayMode() }
        if input.wasPressed(InputManager.K.f) && !isEntry { host?.toggleFullscreen() }

        if overlay == .paused {
            updatePaused()
        } else {
            switch engine.phase {
            case .title:
                updateTitle(dt)
            case .highScoreEntry:
                updateEntry()
            case .gameOver:
                stepEngine(dt, MonstersCore.PlayerInput())
                gameOverTime += dt
                if gameOverTime > 3.5 || input.wasPressed(InputManager.K.space) || input.wasPressed(InputManager.K.enter) {
                    gameOverTime = 0
                    returnToTitle()
                }
            default:
                updatePlaying(dt)
            }
        }

        if var b = banner {
            b.time += dt
            banner = b.time < b.duration ? b : nil
        }
        effects.update(dt: Float(dt))

        let isHit: Bool
        if case .playerHit = engine.phase { isHit = true } else { isHit = false }
        input.updateLightBar(
            isPlayerHit: isHit,
            lowOxygen: engine.isLowOxygen,
            trappedMonster: engine.hasTrappedMonster,
            active: !isTitle && overlay == .none
        )
        input.endFrame()
    }

    private func hoverMenu() {
        if let m = input.mousePoint, m != lastMouse {
            lastMouse = m
            if let i = menuRects.firstIndex(where: { $0.contains(m) }), i != menuIndex {
                menuIndex = i
                audio.menuMove()
            }
        }
    }

    private func titleItems() -> [String] {
        ["PLAY", "DISPLAY  \(displayMode.title)", "SOUND  \(muted ? "OFF" : "ON")", "QUIT"]
    }

    private func pauseItems() -> [String] {
        ["RESUME", "DISPLAY  \(displayMode.title)", "SOUND  \(muted ? "OFF" : "ON")", "ABANDON GAME"]
    }

    private func updateTitle(_ dt: Double) {
        stepEngine(dt, MonstersCore.PlayerInput())
        hoverMenu()
        let m = input.menu()
        let items = titleItems()
        if m.up { menuIndex = (menuIndex + items.count - 1) % items.count; audio.menuMove() }
        if m.down { menuIndex = (menuIndex + 1) % items.count; audio.menuMove() }
        if m.confirm {
            if input.lastDevice == .mouse, let mp = input.mousePoint, !menuRects.isEmpty,
               !menuRects.contains(where: { $0.contains(mp) }) {
                audio.menuSelect()
                startGame()
                return
            }
            audio.menuSelect()
            switch menuIndex {
            case 0: startGame()
            case 1: cycleDisplayMode()
            case 2: toggleMute()
            default: host?.quitApp()
            }
        }
    }

    private func updatePaused() {
        audio.trappedOn = false
        hoverMenu()
        let m = input.menu()
        let items = pauseItems()
        if m.pause || m.back || input.consumeControllerPauseEdge() {
            engine.togglePause()
            input.clearAll()
            overlay = .none
            return
        }
        if m.up { menuIndex = (menuIndex + items.count - 1) % items.count; audio.menuMove() }
        if m.down { menuIndex = (menuIndex + 1) % items.count; audio.menuMove() }
        if m.confirm {
            audio.menuSelect()
            switch menuIndex {
            case 0: engine.togglePause(); input.clearAll(); overlay = .none
            case 1: cycleDisplayMode()
            case 2: toggleMute()
            default:
                engine.togglePause()
                returnToTitle()
            }
        }
    }

    private func updateEntry() {
        for ch in input.typedCharacters where ch.isLetter || ch.isNumber || ch == " " {
            engine.highScoreTypeChar(ch)
            audio.menuMove()
        }
        if input.wasPressed(InputManager.K.delete) { engine.highScoreBackspace(); audio.menuMove() }
        let m = input.menu()
        if m.up { engine.highScoreMoveChar(delta: 1); audio.menuMove() }
        if m.down { engine.highScoreMoveChar(delta: -1); audio.menuMove() }
        if m.left { engine.highScorePrevSlot(); audio.menuMove() }
        if m.right { engine.highScoreNextSlot(); audio.menuMove() }
        if input.wasPressed(InputManager.K.enter) || input.wasPressed(InputManager.K.keypadEnter) {
            engine.highScoreNextSlot()
            audio.menuSelect()
        } else if m.confirm && !input.wasPressed(InputManager.K.space) {
            engine.highScoreNextSlot()
            audio.menuSelect()
        }
    }

    private func updatePlaying(_ dt: Double) {
        let m = input.menu()
        if m.pause || input.consumeControllerPauseEdge() {
            pauseIfPlaying()
            return
        }
        let pi = input.gameplay(playerLogicalPos: engine.player.pos, onLadder: engine.player.onLadder, viewToLogical: viewPointToLogical)
        let prevX = engine.player.pos.x
        stepEngine(dt, pi)
        heroMovedXThisFrame = abs(engine.player.pos.x - prevX) > 0.01 && !engine.player.onLadder
        if engine.isPaused { return }

        audio.trappedOn = engine.hasTrappedMonster && engine.phase == .playing
        if case .gameOver = engine.phase { gameOverTime = 0 }
    }

    private func stepEngine(_ dt: Double, _ pi: MonstersCore.PlayerInput) {
        accumulator += dt
        var steps = 0
        while accumulator >= fixedStep && steps < 12 {
            engine.update(dt: fixedStep, input: pi)
            harvestSparks()
            accumulator -= fixedStep
            steps += 1
        }
        if steps == 12 { accumulator = 0 }

        handleSounds(engine.drainSoundEvents())
        handleHaptics(engine.drainHapticEvents())
        watchPhase()
    }

    private func harvestSparks() {
        var clusters: [String: (SIMD2<Float>, RGBA, Int)] = [:]
        for s in engine.sparks where s.age <= fixedStep + 1e-6 {
            let key = "\(Int(s.pos.x / 8)),\(Int(s.pos.y / 8))"
            let wp = w(s.pos)
            let tc = s.color.tint
            if var c = clusters[key] { c.2 += 1; clusters[key] = c } else { clusters[key] = (wp, tc, 1) }
        }
        for (_, c) in clusters {
            if c.2 >= 20 {
                effects.explosion(at: c.0, size: 1.05, tint: c.1, debris: 8, gravity: 320)
                effects.screenFlash = glow(c.1, 0.35)
            } else if c.2 >= 8 {
                effects.explosion(at: c.0, size: 0.52, tint: c.1, debris: 4, gravity: 280)
            } else {
                effects.sparks(at: c.0, normal: SIMD2(0, 1), count: max(4, c.2), tint: c.1, speed: 185)
            }
        }
    }

    private func watchPhase() {
        let key: String
        switch engine.phase {
        case .title: key = "title"
        case .levelIntro: key = "intro-\(engine.level)"
        case .playing: key = "playing-\(engine.level)"
        case .playerHit: key = "hit"
        case .levelClear: key = "clear-\(engine.level)"
        case .highScoreEntry: key = "entry"
        case .gameOver: key = "over"
        }
        guard key != lastPhaseKey else { return }

        switch engine.phase {
        case .levelIntro:
            banner = Banner(title: "LEVEL \(engine.level)",
                            subtitle: palette.name.uppercased(),
                            time: 0, duration: 1.8, tint: palette.hudAccent.tint)
        case .levelClear:
            banner = Banner(title: "SECTOR CLEARED",
                            subtitle: "OXYGEN BONUS",
                            time: 0, duration: 2.0, tint: color(0.45, 0.96, 1.0))
        case .highScoreEntry, .gameOver:
            if !lastPhaseKey.hasPrefix("over") && !lastPhaseKey.hasPrefix("entry") {
                audio.startSong(Song.gameOver, loop: false)
                audio.trappedOn = false
            }
        default:
            break
        }
        lastPhaseKey = key
    }

    private func handleSounds(_ events: [GameSoundEvent]) {
        for e in events {
            switch e {
            case .footstep: audio.footstep()
            case .ladderStep: audio.ladderStep()
            case let .digTick(x): audio.digTick(pan: Double(x))
            case let .holeOpened(x): audio.holeOpened(pan: Double(x))
            case let .fillTick(x): audio.fillTick(pan: Double(x))
            case let .monsterTrapped(x): audio.monsterTrapped(pan: Double(x))
            case let .monsterFall(floors, x): audio.monsterFall(floors: floors, pan: Double(x))
            case let .monsterKilled(pts, x):
                audio.monsterKilled(points: pts, pan: Double(x))
                effects.shake = max(effects.shake, 7)
            case let .monsterStunned(x): audio.monsterStunned(pan: Double(x))
            case .lowOxygenBeep: audio.lowOxygenBeep()
            case let .playerDeath(x):
                audio.playerDeath(pan: Double(x))
                effects.explosion(at: w(engine.player.pos) + SIMD2(0, 18), size: 1.15, tint: color(1, 0.35, 0.2), debris: 10, gravity: 320)
                effects.screenFlash = color(1, 0.2, 0.1) * 0.45
            case .levelStart: audio.levelStart()
            case let .oxygenTick(step): audio.oxygenTick(step: step)
            case .extraLife:
                audio.extraLife()
                banner = Banner(title: "1UP  EXTRA MINER", subtitle: "", time: 0, duration: 2.0, tint: color(0.5, 1, 0.65))
            }
        }
    }

    private func handleHaptics(_ events: [HapticEvent]) {
        for e in events {
            switch e {
            case .dig: input.rumble(intensity: 0.24, sharpness: 0.72)
            case .fill: input.rumble(intensity: 0.34, sharpness: 0.55)
            case let .kill(heavy): input.rumble(intensity: heavy ? 0.85 : 0.65, sharpness: 0.5, duration: heavy ? 0.22 : 0.14)
            case .playerDeath: input.rumble(intensity: 1.0, sharpness: 0.25, duration: 0.45)
            case .extraLife: input.rumble(intensity: 0.85, sharpness: 0.85, duration: 0.22)
            }
        }
    }

    // MARK: - Frame Building

    func buildFrame(_ frame: FrameData) {
        frame.reset()
        let aspect = Float(viewPoints.width / max(1, viewPoints.height))
        let viewH = effectiveViewWorldHeight, viewW = viewH * aspect
        var shakeOff = SIMD2<Float>(0, 0)
        let shake = max(effects.shake, Float(engine.screenShake) * 0.6)
        if shake > 0 { shakeOff = SIMD2(effects.r(-1, 1), effects.r(-1, 1)) * shake * 0.6 }
        let c = cam + shakeOff
        frame.worldXform = SIMD4(c.x, c.y, 2 / viewW, 2 / viewH)
        let W = Float(viewPoints.width), H = Float(viewPoints.height)
        frame.hudXform = SIMD4(W / 2, H / 2, 2 / W, 2 / H)
        frame.terrain = backdropUniforms(cam: c, viewW: viewW, viewH: viewH)

        var world = SpriteBatch(atlas: atlas)
        var hud = SpriteBatch(atlas: atlas)
        drawField(into: &world)
        effects.draw(into: &world)
        drawFloatingScores(into: &world)

        if isTitle {
            drawTitle(into: &hud, W: W, H: H)
        } else if isEntry {
            drawHUD(into: &hud, W: W, H: H)
            drawInitials(into: &hud, W: W, H: H)
        } else {
            drawHUD(into: &hud, W: W, H: H)
            if overlay == .paused { drawMenuPanel(title: "PAUSED", items: pauseItems(), into: &hud, W: W, H: H) }
        }
        if input.lastDevice == .mouse, let m = input.mousePoint, isTitle || overlay == .paused {
            hud.sprite("reticle", x: Float(m.x), y: Float(m.y), w: 22, h: 22, color: glow(color(0.45, 0.95, 1.0), 0.9))
        }
        frame.world = world.items
        frame.hud = hud.items
        let bloomAmt: Float = displayMode == .micro ? 0.0 : (displayMode == .crt ? 0.28 : 0.48)
        frame.composite.a = SIMD4(Float(displayMode.rawValue), bloomAmt, Float(time), fade)
        frame.composite.flash = effects.screenFlash
    }

    private func backdropUniforms(cam c: SIMD2<Float>, viewW: Float, viewH: Float) -> TerrainUniforms {
        let pal = palette
        var u = TerrainUniforms()
        u.cam = SIMD4(c.x, c.y, viewW, viewH)
        let isRetro: Float = displayMode == .modern ? 0 : 1
        u.params = SIMD4(Float(time), isRetro, viewH / max(1, pixelHeight), Float(engine.level) * 1.9)
        let danger: Float = (engine.isLowOxygen && !isTitle) ? 1 : 0
        u.level = SIMD4(Float(ArenaSpec.width), Float(ArenaSpec.height), Float(engine.level), danger)

        u.skyTop = pal.sky.tint
        u.skyBottom = lerp(pal.sky.tint, pal.girderMain.tint, 0.22)
        u.rockA = lerp(color(0.08, 0.11, 0.20), pal.girderMain.tint, 0.20)
        u.rockB = lerp(color(0.18, 0.24, 0.36), pal.girderHighlight.tint, 0.32)
        u.rockC = color(1.0, 0.45, 0.14)
        u.edge = pal.hudAccent.tint
        u.cave = color(0.022, 0.026, 0.040)
        u.planet = lerp(color(0.28, 0.46, 0.72), pal.girderHighlight.tint, 0.35)

        var lights: [(SIMD4<Float>, SIMD4<Float>)] = []
        if !isTitle {
            let hp = w(engine.player.pos) + SIMD2(0, 22)
            let isWorking: Bool
            if case .none = engine.player.action { isWorking = false } else { isWorking = true }
            lights.append((SIMD4(hp.x, hp.y, isWorking ? 200 : 165, isWorking ? 1.4 : 0.85),
                           isWorking ? color(1.0, 0.78, 0.25) : color(0.55, 0.88, 1.0)))
        }
        // Molten glow from dug holes
        for f in 0..<(ArenaSpec.floors - 1) {
            let gy = Float(ArenaSpec.height - ArenaSpec.floorY(f)) - 7
            for col in 0..<ArenaSpec.cols where engine.girders[f][col].digProgress > 0.15 {
                let gx = Float(ArenaSpec.colCenterX(col))
                lights.append((SIMD4(gx, gy, 110, 0.8), color(1.0, 0.52, 0.14)))
            }
        }
        for m in engine.monsters.prefix(2) {
            let mp = w(m.pos) + SIMD2(0, 14)
            let mc: RGBA = m.kind == .red ? color(1, 0.3, 0.25) : (m.kind == .green ? color(0.3, 1, 0.5) : color(0.35, 0.75, 1))
            lights.append((SIMD4(mp.x, mp.y, 95, 0.55), mc))
        }
        for l in effects.lights {
            let k = l.life / l.maxLife
            lights.append((SIMD4(l.p.x, l.p.y, l.radius, l.intensity * k * k), l.color))
        }
        for (i, l) in lights.prefix(6).enumerated() { u.setLight(i, pos: l.0, col: l.1) }
        return u
    }

    // MARK: - Field Rendering

    private func drawField(into b: inout SpriteBatch) {
        let pal = palette
        let t = Float(time)
        let retro = displayMode != .modern
        let colW = Float(ArenaSpec.colWidth)
        let girderTint = retro ? pal.girderMain.tint : lerp(pal.girderMain.tint, pal.girderHighlight.tint, 0.25)

        // 1. Girders (6 floors x 18 cols)
        for floor in 0..<ArenaSpec.floors {
            let topY = Float(ArenaSpec.height - ArenaSpec.floorY(floor))
            let centerY = topY - 7.5
            let isBedrock = floor == ArenaSpec.floors - 1

            for col in 0..<ArenaSpec.cols {
                let cx = Float(ArenaSpec.colCenterX(col))
                let tile = engine.girders[floor][col]
                if isBedrock {
                    b.sprite(retro ? "retroBedrockTile" : "bedrockTile", x: cx, y: centerY, w: colW, h: 15)
                } else if tile.isOpen {
                    b.sprite("cutGlow", x: cx, y: centerY, w: colW, h: 20, color: glow(color(1, 0.56, 0.14), retro ? 0.55 : 0.85))
                } else if tile.digProgress > 0.04 {
                    let cutHalf = Float(tile.digProgress) * (colW * 0.5)
                    let remW = max(1, colW * 0.5 - cutHalf)
                    b.sprite(retro ? "retroGirderCutL" : "girderCutL", x: cx - colW * 0.5 + remW * 0.5, y: centerY, w: remW, h: 15, color: girderTint)
                    b.sprite(retro ? "retroGirderCutR" : "girderCutR", x: cx + colW * 0.5 - remW * 0.5, y: centerY, w: remW, h: 15, color: girderTint)
                    b.sprite("cutGlow", x: cx, y: centerY, w: colW * 0.9, h: 22, color: glow(color(1, 0.65, 0.2), retro ? 0.6 : 1.0))
                } else {
                    b.sprite(retro ? "retroGirderTile" : "girderTile", x: cx, y: centerY, w: colW, h: 15, color: girderTint)
                }
            }
        }

        // 2. Metallic Ladders between floors
        let ladTint = retro ? pal.ladderColor.tint : lerp(pal.ladderColor.tint, pal.ladderRung.tint, 0.3)
        for gap in 0..<(ArenaSpec.floors - 1) {
            let topY = Float(ArenaSpec.height - ArenaSpec.floorY(gap))
            let botY = Float(ArenaSpec.height - ArenaSpec.floorY(gap + 1))
            for col in engine.levelConfig.ladders[gap] {
                let x = Float(ArenaSpec.colCenterX(col))
                let segH: Float = 26
                var y = botY
                while y < topY - 1 {
                    let h = min(segH, topY - y)
                    b.sprite(retro ? "retroLadderSeg" : "ladderSeg", x: x, y: y + h * 0.5, w: 26, h: h, color: ladTint)
                    y += h
                }
            }
        }

        // 3. Alien Monsters (Red, Green Boss, Blue Super Boss)
        for m in engine.monsters {
            let tag: String
            let retroTag: String
            switch m.kind {
            case .red: tag = "red"; retroTag = "retroRed"
            case .green: tag = "green"; retroTag = "retroGreen"
            case .blue: tag = "blue"; retroTag = "retroBlue"
            }
            let mp = w(m.pos)
            let flip: Float = m.dirX < 0 ? -1 : 1
            let spriteName: String
            var drawY = mp.y + (retro ? 16.0 : 19.0)
            var drawX = mp.x
            var rot: Float = 0

            switch m.state {
            case .patrolling, .climbing:
                let f = abs(Int(m.animPhase * 0.6)) % 2
                spriteName = retro ? "\(retroTag)\(f)" : "\(tag)\(f)"
            case let .trapped(_, _, rem):
                spriteName = retro ? "\(retroTag)Trapped" : "\(tag)Trapped"
                drawY = mp.y + (retro ? 6.5 : 8.5)
                drawX += sinf(t * (rem < 1.5 ? 45 : 22)) * (rem < 1.5 ? 2.5 : 1.2)
            case .falling:
                spriteName = retro ? "\(retroTag)Fall" : "\(tag)Fall"
                rot = sinf(t * 14) * 0.18
            case .stunned:
                spriteName = retro ? "\(retroTag)Stun" : "\(tag)Stun"
            }

            let mw: Float = retro ? 40 : 44
            let mh: Float = retro ? 37 : 42
            b.sprite(spriteName, x: drawX, y: drawY, w: mw * flip, h: mh, rotation: rot)
            if case .stunned = m.state {
                b.sprite(retro ? "retroStunStars" : "stunStars", x: drawX, y: drawY + 24 + sinf(t * 8) * 2, w: 30, h: 15)
            }
        }

        // 4. EVA Space Miner (Player)
        if !isTitle {
            let hp = w(engine.player.pos)
            let blinkHidden = engine.player.invulnTimer > 0 && Int(engine.player.invulnTimer * 18) % 2 == 1
            if !blinkHidden {
                let facing: Float = engine.player.facing < 0 ? -1 : 1
                let standW: Float = retro ? 40 : 44
                let standH: Float = retro ? 46 : 52
                let standY: Float = hp.y + (retro ? 20 : 24)
                let workW: Float = retro ? 50 : 58
                let workShift: Float = retro ? 10 : 13

                if case .playerHit = engine.phase {
                    b.sprite(retro ? "retroHeroHit" : "heroHit", x: hp.x, y: standY, w: standW * facing, h: standH)
                } else {
                    switch engine.player.action {
                    case let .digging(floor, col):
                        let f = Int(t * 8) % 2
                        b.sprite(retro ? "retroHeroDig\(f)" : "heroDig\(f)", x: hp.x + facing * workShift, y: standY, w: workW * facing, h: standH)
                        let cutX = Float(ArenaSpec.colCenterX(col))
                        let cutY = Float(ArenaSpec.height - ArenaSpec.floorY(floor)) - 4
                        b.sprite("dot", x: cutX, y: cutY, w: 28, h: 28, color: glow(color(1.0, 0.62, 0.12), retro ? 0.65 : 1.25))
                    case let .filling(floor, col):
                        let f = Int(t * 8) % 2
                        b.sprite(retro ? "retroHeroFill\(f)" : "heroFill\(f)", x: hp.x + facing * workShift, y: standY, w: workW * facing, h: standH)
                        let cutX = Float(ArenaSpec.colCenterX(col))
                        let cutY = Float(ArenaSpec.height - ArenaSpec.floorY(floor)) - 4
                        b.sprite("dot", x: cutX, y: cutY, w: 28, h: 28, color: glow(color(0.32, 0.94, 1.0), retro ? 0.65 : 1.25))
                    case .none:
                        if engine.player.onLadder {
                            let cf = abs(Int(engine.player.animPhase * 0.45)) % 2
                            b.sprite(retro ? "retroHeroClimb\(cf)" : "heroClimb\(cf)", x: hp.x, y: standY, w: standW, h: standH)
                        } else if heroMovedXThisFrame {
                            let wf = abs(Int(engine.player.animPhase * 0.45)) % 2
                            b.sprite(retro ? "retroHeroWalk\(wf)" : "heroWalk\(wf)", x: hp.x, y: standY, w: standW * facing, h: standH)
                        } else {
                            b.sprite(retro ? "retroHeroIdle" : "heroIdle", x: hp.x, y: standY, w: standW * facing, h: standH)
                        }
                    }
                }
            }
        }
    }

    private func drawFloatingScores(into b: inout SpriteBatch) {
        for f in engine.floatingScores {
            let p = w(f.pos)
            let a = Float(max(0, 1 - f.age / f.lifetime))
            b.text(f.text, x: p.x, y: p.y + 18, size: 15, style: .display, align: .center, color: f.color.tint * a)
        }
    }

    // MARK: - HUD & Overlays

    private func drawHUD(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = max(0.60, min(1.6, H / effectiveViewWorldHeight))
        let a = arenaRect
        let sideW = max(1, Float(a.minX))
        let sideS = min(s, (sideW - 14) / 225)
        let leftX = Float(a.minX) / 2, rightX = (Float(a.maxX) + W) / 2
        let pal = palette
        let retro = displayMode != .modern
        let label = color(0.78, 0.82, 0.90)
        let bright = color(0.98, 0.98, 0.95)

        h.text("SCORE", x: leftX, y: H - 76 * sideS, size: 15 * sideS, style: .body, align: .center, color: label, tracking: 3 * sideS)
        h.glowText(String(format: "%06d", engine.score), x: leftX, y: H - 114 * sideS, size: 34 * sideS, style: .mono, color: bright, glowStrength: 0.35)
        h.text("HIGH SCORE", x: leftX, y: H - 176 * sideS, size: 15 * sideS, style: .body, align: .center, color: pal.hudPrimary.tint, tracking: 3 * sideS)
        h.glowText(String(format: "%06d", engine.highScore), x: leftX, y: H - 212 * sideS, size: 28 * sideS, style: .mono, color: bright * 0.88, glowStrength: 0.2)

        // Oxygen Gauge
        let o2Val = Int(max(0, ceil(engine.oxygen)))
        let lowO2 = engine.isLowOxygen
        let o2Col = lowO2 ? color(1, 0.24, 0.22) : color(0.32, 0.94, 1.0)
        h.text("OXYGEN", x: leftX, y: H - 282 * sideS, size: 15 * sideS, style: .body, align: .center, color: label, tracking: 3 * sideS)
        h.glowText("\(o2Val)", x: leftX, y: H - 322 * sideS, size: 36 * sideS, style: .display, color: o2Col, glowStrength: lowO2 ? 0.85 : 0.45)
        let barW: Float = 170 * sideS
        let frac = Float(engine.oxygenRatio)
        h.rect(x: leftX - barW / 2, y: H - 344 * sideS, w: barW, h: 6 * sideS, color: color(0.14, 0.18, 0.26))
        h.rect(x: leftX - barW / 2, y: H - 344 * sideS, w: barW * frac, h: 6 * sideS, color: o2Col)

        // Right panel: Sector Level, Palette, Lives, Controls
        h.text("SECTOR", x: rightX, y: H - 76 * sideS, size: 15 * sideS, style: .body, align: .center, color: label, tracking: 3 * sideS)
        h.glowText("\(engine.level)", x: rightX, y: H - 122 * sideS, size: 42 * sideS, style: .display, color: pal.hudAccent.tint, glowStrength: 0.55)
        h.text(pal.name.uppercased(), x: rightX, y: H - 152 * sideS, size: 13 * sideS, style: .body, align: .center, color: pal.girderHighlight.tint, tracking: 2 * sideS)

        h.text("MINERS", x: rightX, y: H - 214 * sideS, size: 15 * sideS, style: .body, align: .center, color: label, tracking: 3 * sideS)
        let n = min(engine.lives, 6)
        let minerSpr = retro ? "retroHeroIdle" : "heroIdle"
        for i in 0..<n {
            h.sprite(minerSpr, x: rightX + (Float(i) - Float(n - 1) / 2) * 32 * sideS, y: H - 250 * sideS, w: 28 * sideS, h: 32 * sideS)
        }

        h.text("HOSTILES", x: rightX, y: H - 318 * sideS, size: 14 * sideS, style: .body, align: .center, color: label, tracking: 2 * sideS)
        h.glowText("\(engine.monsters.count)", x: rightX, y: H - 354 * sideS, size: 30 * sideS, style: .mono,
                   color: color(1, 0.42, 0.38), glowStrength: 0.4)

        drawControls(into: &h, x: rightX, y: 215 * sideS, s: sideS)
        h.text("M mute   G \(displayMode.title.lowercased())   Esc pause", x: W / 2, y: 12 * s, size: 12 * s, style: .body,
               align: .center, color: color(0.60, 0.66, 0.74), tracking: 1 * s)

        if let bn = banner { drawBanner(bn, into: &h, W: W, H: H, s: s) }
        if case .gameOver = engine.phase {
            h.glowText("GAME OVER", x: W / 2, y: H / 2, size: min(64 * s, Float(a.width) * 0.13), style: .display,
                       color: pal.hudPrimary.tint, glowStrength: 0.85, tracking: 8 * s)
        }
    }

    private func drawBanner(_ bn: Banner, into h: inout SpriteBatch, W: Float, H: Float, s: Float) {
        let inT = Float(min(1, bn.time * 4)), outT = Float(min(1, (bn.duration - bn.time) * 3))
        let a = min(inT, outT)
        let y = H * 0.54
        h.glowText(bn.title, x: W / 2, y: y, size: 36 * s, style: .display, color: bn.tint * a, glowStrength: 0.55, tracking: 5 * s)
        if !bn.subtitle.isEmpty {
            h.text(bn.subtitle, x: W / 2, y: y - 36 * s, size: 17 * s, style: .body, align: .center,
                   color: color(0.92, 0.95, 1.0) * a, tracking: 2.5 * s)
        }
    }

    // MARK: - Title & Menus

    private func drawMenuPanel(title: String, items: [String], into h: inout SpriteBatch, W: Float, H: Float) {
        let s = max(0.65, min(1.6, H / 900))
        h.rect(x: 0, y: 0, w: W, h: H, color: RGBA(0, 0, 0, 0.58))
        h.glowText(title, x: W / 2, y: H * 0.63, size: 56 * s, style: .display, color: color(0.42, 0.94, 1.0), glowStrength: 0.55, tracking: 10 * s)
        drawMenuItems(items, into: &h, W: W, topY: H * 0.50, s: s)
    }

    private func drawMenuItems(_ items: [String], into h: inout SpriteBatch, W: Float, topY: Float, s: Float) {
        menuRects = []
        for (i, item) in items.enumerated() {
            let y = topY - Float(i) * 44 * s
            let sel = i == menuIndex
            let tw = h.textWidth(item, size: 23 * s, style: .display, tracking: 3 * s)
            menuRects.append(CGRect(x: CGFloat(W / 2 - tw / 2 - 30 * s), y: CGFloat(y - 12 * s),
                                    width: CGFloat(tw + 60 * s), height: CGFloat(38 * s)))
            if sel {
                let pulse = 0.75 + 0.25 * sinf(Float(time) * 6)
                h.segment("vignetteBar", from: SIMD2(W / 2 - tw / 2 - 60 * s, y + 9 * s), to: SIMD2(W / 2 + tw / 2 + 60 * s, y + 9 * s),
                          thickness: 32 * s, color: glow(color(0.22, 0.82, 1.0), 0.42 * pulse))
                h.text("›", x: W / 2 - tw / 2 - 24 * s, y: y, size: 23 * s, style: .display, align: .center, color: color(0.45, 0.96, 1.0))
            }
            h.text(item, x: W / 2, y: y, size: 23 * s, style: .display, align: .center,
                   color: sel ? color(1, 1, 1) : color(0.65, 0.70, 0.78), tracking: 3 * s)
        }
    }

    private func drawTitle(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = max(0.60, min(1.6, H / effectiveViewWorldHeight))
        let a = arenaRect
        let sideW = max(1, Float(a.minX))
        let sideS = min(s, (sideW - 14) / 235)
        let menuS = min(s, Float(a.width) / 680)
        h.rect(x: Float(a.minX), y: Float(a.minY), w: Float(a.width), h: Float(a.height), color: RGBA(0, 0, 0, 0.44))

        let logoW = min(Float(a.width) * 0.88, 720 * s), logoH = logoW * 280 / 1200
        let ly = Float(a.maxY) - Float(a.height) * 0.16
        h.sprite("dot", x: W / 2, y: ly, w: logoW * 1.35, h: logoH * 1.5, color: glow(color(0.25, 0.88, 1.0), 0.22))
        h.sprite("logo", x: W / 2, y: ly, w: logoW, h: logoH)
        h.text("DIG THE TRAPS.  DROP THE HORDE.", x: W / 2, y: ly - logoH * 0.56, size: 16 * menuS, style: .body, align: .center,
               color: color(0.76, 0.94, 1.0), tracking: 5.5 * menuS)
        drawMenuItems(titleItems(), into: &h, W: W, topY: H * 0.50, s: menuS)

        // Left side panel: Monster Tiers & Rules (scaled strictly within sidebars)
        let leftX = Float(a.minX) / 2, rightX = (Float(a.maxX) + W) / 2
        let retro = displayMode != .modern
        h.text("MONSTER TIERS", x: leftX, y: H * 0.73, size: 17 * sideS, style: .display, align: .center, color: color(0.45, 0.95, 1.0), tracking: 4 * sideS)
        let rows: [(String, Float, String)] = [
            (retro ? "retroRed0" : "red0", 36, "Red   1-Floor   100"),
            (retro ? "retroGreen0" : "green0", 38, "Green   2-Floor   400"),
            (retro ? "retroBlue0" : "blue0", 40, "Blue   3-Floor   900"),
            ("cutGlow", 32, "Crush Chain   +200")
        ]
        for (i, r) in rows.enumerated() {
            let y = H * 0.73 - 56 * sideS - Float(i) * 56 * sideS
            h.sprite(r.0, x: leftX - 96 * sideS, y: y + 7 * sideS, w: r.1 * sideS, h: r.1 * sideS)
            h.text(r.2, x: leftX - 66 * sideS, y: y, size: 15.5 * sideS, style: .body, color: color(0.92, 0.95, 0.98))
        }
        h.text("Dig floor traps beside monsters,", x: leftX, y: H * 0.73 - 310 * sideS, size: 13 * sideS, style: .body,
               align: .center, color: color(0.76, 0.82, 0.90))
        h.text("then fill the breach to drop them!", x: leftX, y: H * 0.73 - 330 * sideS, size: 13 * sideS, style: .body,
               align: .center, color: color(0.76, 0.82, 0.90))
        h.text("Extra Miner at \(MonstersScoring.firstExtraLifeScore) pts.", x: leftX, y: H * 0.73 - 360 * sideS, size: 13 * sideS, style: .body,
               align: .center, color: color(0.55, 0.95, 0.72))

        if Int(time / 8) % 2 == 1 {
            h.text("HIGH SCORES", x: rightX, y: H * 0.73, size: 17 * sideS, style: .display, align: .center,
                   color: color(1, 0.82, 0.35), tracking: 4 * sideS)
            for (i, e) in engine.highScoreStore.entries.prefix(8).enumerated() {
                let y = H * 0.73 - 38 * sideS - Float(i) * 27 * sideS
                h.text("\(i + 1). \(e.initials)", x: rightX - 98 * sideS, y: y, size: 16 * sideS, style: .mono, color: color(0.88, 0.92, 0.96))
                h.text("\(e.score)", x: rightX + 98 * sideS, y: y, size: 16 * sideS, style: .mono, align: .right, color: color(0.45, 0.95, 1.0))
            }
        } else {
            drawControls(into: &h, x: rightX, y: H * 0.73, s: sideS)
        }
        h.text("M mute   G display   F full screen   Esc pause", x: W / 2, y: 12 * s, size: 13 * s, style: .body,
               align: .center, color: color(0.60, 0.66, 0.74), tracking: 1 * s)
    }

    private func drawControls(into h: inout SpriteBatch, x: Float, y: Float, s: Float) {
        let rows: [(String, String)]
        let heading: String
        switch input.lastDevice {
        case .playstation:
            heading = "DUALSENSE"
            rows = [("Walk / Climb", "Stick / D-pad"), ("Smart Dig / Fill", "✕   □ Dig   ○ Fill"), ("Pause", "Options")]
        case .xbox:
            heading = "XBOX"
            rows = [("Walk / Climb", "Stick / D-pad"), ("Smart Dig / Fill", "A   X Dig   B Fill"), ("Pause", "Menu")]
        case .gamepad:
            heading = "CONTROLLER"
            rows = [("Walk / Climb", "Left stick / D-pad"), ("Dig / Fill", "A Smart  X Dig  B Fill"), ("Pause", "Menu")]
        case .mouse:
            heading = "MOUSE / TRACKPAD"
            rows = [("Walk / Climb", "Follows cursor"), ("Dig / Fill", "L-Click Smart  R-Click Fill"), ("Pause", "Esc / P")]
        case .keyboard:
            heading = "KEYBOARD"
            rows = [("Walk / Climb", "Arrows or WASD"), ("Dig / Fill", "Space Smart  J Dig  K Fill"), ("Pause", "Esc / P")]
        }
        h.text(heading, x: x, y: y, size: 17 * s, style: .display, align: .center, color: color(0.45, 0.92, 1.0), tracking: 4 * s)
        for (i, r) in rows.enumerated() {
            let yy = y - 34 * s - Float(i) * 46 * s
            h.text(r.0.uppercased(), x: x, y: yy, size: 13 * s, style: .body, align: .center, color: color(0.74, 0.80, 0.88), tracking: 2 * s)
            h.text(r.1, x: x, y: yy - 20 * s, size: 15 * s, style: .body, align: .center, color: color(0.95, 0.97, 1.0))
        }
    }

    private func drawInitials(into h: inout SpriteBatch, W: Float, H: Float) {
        guard case let .highScoreEntry(state) = engine.phase else { return }
        let s = max(0.65, min(1.6, H / 900))
        h.rect(x: 0, y: 0, w: W, h: H, color: RGBA(0, 0, 0, 0.55))
        h.glowText("NEW HIGH SCORE", x: W / 2, y: H * 0.68, size: 50 * s, style: .display, color: color(0.45, 0.95, 1.0),
                   glowStrength: 0.65, tracking: 8 * s)
        h.text("\(state.score)", x: W / 2, y: H * 0.60, size: 34 * s, style: .mono, align: .center, color: color(1, 1, 1))
        let letters = Array(state.initialsString)
        for i in 0..<3 {
            let x = W / 2 + Float(i - 1) * 80 * s
            let sel = i == state.activeSlot
            let pulse: Float = sel ? 0.7 + 0.3 * sinf(Float(time) * 8) : 0.4
            h.rect(x: x - 30 * s, y: H * 0.42 - 14 * s, w: 60 * s, h: 4 * s, color: glow(color(0.45, 0.95, 1.0), 1.5 * pulse))
            h.glowText(String(letters[i]), x: x, y: H * 0.42, size: 64 * s, style: .display,
                       color: sel ? color(1, 1, 1) : color(0.75, 0.80, 0.88), glowStrength: sel ? 0.5 : 0.1)
        }
        h.text("Type your initials, or use ↑ ↓ ← →.  Return to advance.", x: W / 2, y: H * 0.30, size: 18 * s, style: .body,
               align: .center, color: color(0.82, 0.88, 0.94))
    }

    // MARK: - Screenshot / Debug Harness

    func debugPump(input pi: MonstersCore.PlayerInput, seconds: Double) {
        var t = 0.0
        while t < seconds {
            stepEngine(fixedStep, pi)
            effects.update(dt: Float(fixedStep))
            time += fixedStep
            t += fixedStep
        }
        fade = 1
    }

    func debugSetView(_ size: CGSize, pixelHeight: CGFloat) {
        viewPoints = size
        self.pixelHeight = Float(pixelHeight)
    }

    func debugAdvanceTitle(_ seconds: Double) {
        var t = 0.0
        while t < seconds {
            update(dt: 1.0 / 60, viewPoints: viewPoints, pixelHeight: CGFloat(pixelHeight))
            t += 1.0 / 60
        }
    }

    func debugPause() { pauseIfPlaying() }
}
