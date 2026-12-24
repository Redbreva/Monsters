import AppKit
import BBCController
import BBCFrame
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
    /// The title page's extra pages, on F5, F6 and F7.
    enum Page { case none, scores, controls, scoring }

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

    // The landscape play field (ArenaSpec.width x 768) fills the 4:3 picture between the score line along the top
    // (44 of the picture's 768 points) and a 24-point band along the bottom (spare miners, the level and oxygen):
    // 700 points tall and the picture's full 1024 points wide. `cam` is the picture's centre, which sits above the field's because the top band is 20 points deeper.
    private let viewWorldHeight = Float(ArenaSpec.height) * 768 / 700
    private let cam = SIMD2<Float>(Float(ArenaSpec.width / 2), Float(ArenaSpec.height / 2) + Float(ArenaSpec.height) * 10 / 700)
    private var viewPoints = CGSize(width: 1024, height: 768)
    private var pixelHeight: Float = 1536

    private var banner: Banner?
    private var fade: Float = 0
    private var gameOverTime = 0.0
    private var muted = false
    /// F8: keyboard only (the default) or a joystick as well; kept between runs. No mouse: the game needs too many keys.
    let controllerSession: BBCControllerSession
    private var controlMode: ControlMode { controllerSession.mode }
    private var musicOn = true
    private let musicVolumeOn: Double
    private var page: Page = .none
    private var lastPhaseKey = ""
    private var heroMovedXThisFrame = false
    /// Distance walked since the miner last stood still; it drives the walk cycle so his feet don't skate.
    private var walkDistance = 0.0
    private var standStillTime = 0.0
    /// One full walk cycle (four frames) per this many world units: about 2.2 column widths.
    private let walkCycleLength = ArenaSpec.colWidth * 2.2
    /// Monsters change stride frame every this many world units walked.
    private let monsterStrideLength = ArenaSpec.colWidth * 0.6
    /// The function-key strip's place in the host view (points, y up), the view's size, and the key under the mouse.
    var stripRect: CGRect = .zero
    var hostViewSize: CGSize = .zero
    var stripHover: Int?

    init(renderer: Renderer, audio: AudioEngine, input: InputManager) {
        self.renderer = renderer
        self.atlas = renderer.atlas
        self.audio = audio
        self.input = input
        self.controllerSession = BBCControllerSession(monitor: input.controllerMonitor, allowedModes: [.keys, .joystick])
        input.setDevices(mouse: controllerSession.isMouseActive, controller: controllerSession.isJoystickActive)
        self.engine = GameEngine()
        musicVolumeOn = audio.musicVolume
        renderer.setEmptyField()
        audio.startSong(Song.title, loop: true)
    }

    private var scale: Float { Float(viewPoints.height) / viewWorldHeight }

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
    private var isRetro: Bool { displayMode != .modern }
    /// In a game that can be paused (not on the title, the initials or the game-over screen).
    private var isPausable: Bool {
        switch engine.phase {
        case .playing, .levelIntro, .playerHit, .levelClear: return true
        default: return false
        }
    }

    // MARK: - Commands

    func startGame() {
        controllerSession.clearPauseBanner()
        input.dropStartKeys()
        engine.startNewGame()
        input.clearAll()
        effects.reset()
        fade = 0
        overlay = .none
        page = .none
        audio.startSong(nil, loop: false)
        audio.trappedOn = false
        banner = Banner(title: "LEVEL \(engine.level)",
                        subtitle: palette.name.uppercased(),
                        time: 0, duration: 2.0, tint: palette.hudAccent.tint)
        lastPhaseKey = ""
        heroMovedXThisFrame = false
    }

    private func returnToTitle() {
        controllerSession.clearPauseBanner()
        engine.returnToTitle()
        input.clearAll()
        overlay = .none
        page = .none
        effects.reset()
        banner = nil
        audio.trappedOn = false
        audio.startSong(Song.title, loop: true)
        fade = 0
        heroMovedXThisFrame = false
    }

    func pauseIfPlaying() {
        if isPausable, overlay == .none, !engine.isPaused {
            engine.togglePause()
            overlay = .paused
            audio.trappedOn = false
            input.clearAll()
        }
    }

    private func resume() {
        controllerSession.clearPauseBanner()
        if engine.isPaused { engine.togglePause() }
        if overlay == .paused { input.clearAll() }
        overlay = .none
    }

    /// Leaves the game for the title page, by way of the initials if the score makes the table.
    private func abandonGame() {
        resume()
        if isPausable, engine.highScoreStore.qualifies(score: engine.score) {
            engine.beginHighScoreEntry()
            audio.trappedOn = false
            input.clearAll()
        } else {
            returnToTitle()
        }
    }

    func toggleMute() {
        muted.toggle()
        audio.masterMuted = muted
    }

    func toggleMusic() {
        musicOn.toggle()
        audio.musicVolume = musicOn ? musicVolumeOn : 0
    }

    /// F12: Hi-Res or the BBC Micro picture.
    func cycleDisplayMode() {
        displayMode = displayMode == .modern ? .micro : .modern
        UserDefaults.standard.set(displayMode.rawValue, forKey: "displayMode")
    }

    /// The display to start in: Classic the first time the game is run, then the one last chosen.
    func restoreDisplayMode() {
        displayMode = (UserDefaults.standard.object(forKey: "displayMode") as? Int).flatMap(RenderDisplayMode.init(rawValue:)) ?? .micro
    }

    // MARK: - Function keys

    /// The twelve keys on the strip, as they stand now.
    func stripKeys() -> [StripKey] {
        let paused = overlay == .paused
        let playing = !isTitle && !isEntry
        let f8Active = (isTitle || paused) && controllerSession.canToggleF8
        let f8State: StripKey.State = f8Active ? (controllerSession.f8IsHighlighted ? .on : .normal) : .dim
        return [
            StripKey(label: "F1", title: isTitle ? "PLAY" : (paused ? "RESUME" : "PLAYING"),
                     state: isTitle || paused ? .normal : (isEntry ? .dim : .on)),
            StripKey(label: "F2", title: "PAUSE", status: paused ? "ON" : "", state: paused ? .on : (isPausable ? .normal : .dim)),
            StripKey(label: "F3", title: "SOUND", status: muted ? "OFF" : "ON"),
            StripKey(label: "F4", title: "MUSIC", status: musicOn ? "ON" : "OFF"),
            StripKey(label: "F5", title: "HI-SCORES", state: isTitle ? (page == .scores ? .on : .normal) : .dim),
            StripKey(label: "F6", title: "CONTROLS", state: isTitle ? (page == .controls ? .on : .normal) : .dim),
            StripKey(label: "F7", title: "SCORING", state: isTitle ? (page == .scoring ? .on : .normal) : .dim),
            StripKey(label: "F8", title: "CONTROL", status: controllerSession.mode.title, state: f8State),
            .unused(9),
            StripKey(label: "F10", title: "FULLSCRN"),
            StripKey.endGame(isActiveGame: playing, state: playing ? .normal : .dim),
            StripKey(label: "F12", title: "HI-RES", status: isRetro ? "OFF" : "ON", state: isRetro ? .normal : .on),
        ]
    }

    /// A function key pressed, or its button on the strip clicked (1-12).
    func pressKey(_ f: Int) {
        let keys = stripKeys()
        guard (1 ... 12).contains(f), keys[f - 1].state != .dim else { return }
        switch f {
        case 1:
            if isTitle { audio.menuSelect(); startGame() } else if overlay == .paused { resume() }
        case 2: if overlay == .paused { resume() } else { pauseIfPlaying() }
        case 3: toggleMute()
        case 4: toggleMusic()
        case 5: page = page == .scores ? .none : .scores; audio.menuMove()
        case 6: page = page == .controls ? .none : .controls; audio.menuMove()
        case 7: page = page == .scoring ? .none : .scoring; audio.menuMove()
        case 8:
            controllerSession.cycleMode()
            input.setDevices(mouse: controllerSession.isMouseActive, controller: controllerSession.isJoystickActive)
            audio.menuMove()
        case 10: host?.toggleFullscreen()
        case 11: abandonGame()
        case 12: cycleDisplayMode()
        default: break
        }
    }

    // MARK: - Update

    func update(dt rawDt: Double, viewPoints: CGSize, pixelHeight: CGFloat) {
        let dt = min(rawDt, 0.1)
        self.viewPoints = viewPoints
        self.pixelHeight = Float(pixelHeight)
        time += dt
        fade = min(1, fade + Float(dt) * 1.8)

        let isPausedState = (overlay == .paused)
        let ctrlTick = controllerSession.tick(
            dt: dt,
            isPlaying: isPausable && !isPausedState,
            isPaused: isPausedState,
            allowBatteryPopup: !isTitle && !isEntry
        )
        if ctrlTick.shouldAutoPause { pauseIfPlaying() }
        input.setDevices(mouse: controllerSession.isMouseActive, controller: controllerSession.isJoystickActive)
        input.isInGameplay = (!isTitle && !isEntry && overlay == .none)
        for (code, f) in KeyStrip.fKeyCodes where input.wasPressed(code) { pressKey(f) }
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

    private func updateTitle(_ dt: Double) {
        stepEngine(dt, MonstersCore.PlayerInput())
        let m = input.menu()
        if page != .none, m.back { page = .none; audio.menuMove(); return }
        if m.confirm {
            audio.menuSelect()
            startGame()
        }
    }

    private func updatePaused() {
        audio.trappedOn = false
        let m = input.menu()
        if m.pause || m.back || input.consumeControllerPauseEdge() { resume() }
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
        if heroMovedXThisFrame {
            walkDistance += abs(engine.player.pos.x - prevX)
            standStillTime = 0
        } else {
            standStillTime += dt
            if standStillTime > 0.1 { walkDistance = 0 }   // back to the first stride when he next sets off
        }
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
            case let .actionRefused(x): audio.actionRefused(pan: Double(x))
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
        let viewH = viewWorldHeight, viewW = viewH * aspect
        var shakeOff = SIMD2<Float>(0, 0)
        let shake = max(effects.shake, Float(engine.screenShake) * 0.6)
        if shake > 0 { shakeOff = SIMD2(effects.r(-1, 1), effects.r(-1, 1)) * shake * 0.6 }
        let c = cam + shakeOff
        frame.worldXform = SIMD4(c.x, c.y, 2 / viewW, 2 / viewH)
        let W = Float(viewPoints.width), H = Float(viewPoints.height)
        frame.hudXform = SIMD4(W / 2, H / 2, 2 / W, 2 / H)
        frame.soft = isTitle && !isRetro
        frame.terrain = backdropUniforms(cam: c, viewW: viewW, viewH: viewH)

        var world = SpriteBatch(atlas: atlas)
        var hud = SpriteBatch(atlas: atlas)
        drawField(into: &world)
        effects.draw(into: &world)
        drawFloatingScores(into: &world)

        if isTitle {
            drawTitle(into: &hud, W: W, H: H)
        } else if isEntry {
            drawInitials(into: &hud, W: W, H: H)
        } else {
            drawHUD(into: &hud, W: W, H: H)
            if overlay == .paused { drawPaused(into: &hud, W: W, H: H) }
        }
        if controllerSession.showLowBatteryBanner {
            BBCOverlay.drawLowBatteryBanner(
                percent: controllerSession.lowBatteryToastPercent,
                time: time,
                viewWidth: W,
                viewHeight: H,
                into: &hud
            )
        }
        frame.world = world.items
        frame.hud = hud.items
        if stripRect.width > 0, hostViewSize.width > 0 {
            var strip = SpriteBatch(atlas: atlas)
            KeyStrip.draw(stripKeys(), into: &strip, strip: stripRect, hover: stripHover)
            frame.overlay = strip.items
            let vw = Float(hostViewSize.width), vh = Float(hostViewSize.height)
            frame.overlayXform = SIMD4(vw / 2, vh / 2, 2 / vw, 2 / vh)
        }
        let bloomAmt: Float = displayMode == .micro ? 0.0 : 0.48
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

        // 1. Girders (6 floors x 30 cols)
        for floor in 0..<ArenaSpec.floors {
            let topY = Float(ArenaSpec.height - ArenaSpec.floorY(floor))
            let centerY = topY - 7.5
            let isBedrock = floor == ArenaSpec.floors - 1

            for col in 0..<ArenaSpec.cols {
                let cx = Float(ArenaSpec.colCenterX(col))
                let tile = engine.girders[floor][col]
                if isBedrock {
                    b.sprite(retro ? "retroBedrockTile" : "bedrockTile", x: cx, y: centerY, w: colW, h: 15)
                } else if tile.depth > 0 {
                    // A hole is one fixed width (about a monster wide) from the first shovelful; each shovelful cuts it
                    // a stage deeper, so what is left of the girder under the cut shows how deep it is.
                    let holeW = colW * 0.8, lipW = (colW - holeW) * 0.5
                    b.sprite(retro ? "retroGirderCutL" : "girderCutL", x: cx - colW * 0.5 + lipW * 0.5, y: centerY, w: lipW, h: 15, color: girderTint)
                    b.sprite(retro ? "retroGirderCutR" : "girderCutR", x: cx + colW * 0.5 - lipW * 0.5, y: centerY, w: lipW, h: 15, color: girderTint)
                    if tile.isOpen {
                        b.sprite("cutGlow", x: cx, y: centerY, w: holeW, h: 20, color: glow(color(1, 0.56, 0.14), retro ? 0.55 : 0.85))
                    } else {
                        // Each stage cuts a clear notch (stage 1 is over a third of the girder, about 5 points on
                        // screen), so every shovelful shows.
                        let cutDepths: [Float] = [0, 5.5, 9, 12]
                        let slabH = 15 - cutDepths[min(tile.depth, cutDepths.count - 1)], bottom = centerY - 7.5
                        // The dug-out part is dark, so the cut stands out against the girder either side.
                        b.sprite("white", x: cx, y: bottom + slabH + (15 - slabH) * 0.5, w: holeW, h: 15 - slabH, color: color(0.01, 0.01, 0.03))
                        b.sprite(retro ? "retroGirderTile" : "girderTile", x: cx, y: bottom + slabH * 0.5, w: holeW, h: slabH, color: girderTint)
                        // The bright floor of the cut, so its depth reads at a glance.
                        b.sprite("white", x: cx, y: bottom + slabH, w: holeW, h: retro ? 2 : 1.6,
                                 color: retro ? color(1, 0.62, 0.15) : glow(color(1, 0.7, 0.25), 1.4))
                        if !retro {
                            b.sprite("cutGlow", x: cx, y: bottom + slabH + 3, w: holeW, h: 10, color: glow(color(1, 0.6, 0.2), 0.7))
                        }
                    }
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
            var flip: Float = m.dirX < 0 ? -1 : 1
            let mw: Float = retro ? 40 : 44
            var mh: Float = retro ? 37 : 42
            let spriteName: String
            var drawY = mp.y + (retro ? 16.0 : 19.0)
            var drawX = mp.x
            var rot: Float = 0

            switch m.state {
            case .patrolling:
                // Stride frames follow the distance walked, so the feet don't skate.
                let f = abs(Int(floor(m.pos.x / monsterStrideLength))) % 2
                let step = monsterFrame("walk", m.pos.x * Double(m.dirX) / MonsterFrames.walkCycle)
                spriteName = retro ? "\(retroTag)\(f)" : "\(tag).\(step)"
            case .climbing:
                // Drive climbing monsters by Y position so they animate up/down ladders instead of freezing.
                let f = abs(Int(floor(m.pos.y / 14.0))) % 2
                spriteName = retro ? "\(retroTag)\(f)" : "\(tag).\(monsterFrame("climb", -m.pos.y / 28))"
                if !retro { (mh, drawY, flip) = (61, mp.y + 21, 1) } // seen from behind
            case let .trapped(_, _, rem):
                // His legs hang below the hole and kick, faster when he is about to get out.
                let kick = time * (rem < 1.5 ? 3.2 : 1.7)
                spriteName = retro ? "\(retroTag)Trapped\(Int(kick * 2) % 2)" : "\(tag).\(monsterFrame("trap", kick))"
                drawY = mp.y + (retro ? 6.5 : -1)
                if !retro { mh = 61 }
                drawX += sinf(t * (rem < 1.5 ? 45 : 22)) * (rem < 1.5 ? 2.5 : 1.2)
            case let .falling(startFloor, _, _, _):
                spriteName = retro ? "\(retroTag)Fall" : "\(tag)Fall"
                // Tumble as it drops: about a third of a turn per floor fallen.
                let fallen = Float(m.pos.y - ArenaSpec.floorY(startFloor))
                rot = retro ? sinf(t * 14) * 0.18 : -flip * fallen * 0.018
            case .stunned:
                spriteName = retro ? "\(retroTag)Stun" : "\(tag).stun.0"
            }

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
                            if retro {
                                let cf = abs(Int(engine.player.animPhase * 0.45)) % 2
                                b.sprite("retroHeroClimb\(cf)", x: hp.x, y: standY, w: standW, h: standH)
                            } else {
                                let cf = abs(Int(floor(engine.player.pos.y / 11.0))) % 4
                                b.sprite("heroClimb\(cf)", x: hp.x, y: standY, w: standW, h: standH)
                            }
                        } else if heroMovedXThisFrame || (standStillTime < 0.1 && walkDistance > 0) {
                            let wf = Int(walkDistance / walkCycleLength * 4) % 4
                            b.sprite(retro ? "retroHeroWalk\(wf)" : "heroWalk\(wf)", x: hp.x, y: standY, w: standW * facing, h: standH)
                        } else {
                            b.sprite(retro ? "retroHeroIdle" : "heroIdle", x: hp.x, y: standY, w: standW * facing, h: standH)
                        }
                    }
                }
            }
        }
    }

    /// The frame of a Hi-Res monster animation after this many cycles, as "row.frame".
    private func monsterFrame(_ row: String, _ cycles: Double) -> String {
        let n = MonsterFrames.rows.first { $0.name == row }?.count ?? 1
        return "\(row).\(min(n - 1, Int((cycles - floor(cycles)) * Double(n))))"
    }

    private func drawFloatingScores(into b: inout SpriteBatch) {
        for f in engine.floatingScores {
            let p = w(f.pos)
            let a = Float(max(0, 1 - f.age / f.lifetime))
            b.text(f.text, x: p.x, y: p.y + 18, size: 15, style: .display, align: .center, color: f.color.tint * a)
        }
    }

    // MARK: - HUD & Overlays

    private let black = RGBA(0, 0, 0, 1)
    private let labelBlue = color(0.37, 0.82, 1.0)
    private let gold = color(1, 0.85, 0.45)
    private let grey = color(0.56, 0.64, 0.75)
    private let ink = color(0.88, 0.94, 1)

    /// The score line along the top of the picture, as on the BBC: SCORE, HIGH and LEVEL, on its own black band.
    private func drawScoreLine(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        let style: FontStyle = isRetro ? .mono : .display
        let size = (isRetro ? 19 : 24) * s, track = (isRetro ? 1 : 3) * s
        let y = H - 32 * s
        let value = color(0.97, 0.98, 1.0)
        h.rect(x: 0, y: H - 44 * s, w: W, h: 44 * s, color: black)
        func pair(_ label: String, _ v: String, _ x: Float, _ align: TextAlign, _ lc: RGBA) {
            let lw = h.textWidth(label + "  ", size: size, style: style, tracking: track)
            let total = lw + h.textWidth(v, size: size, style: style, tracking: track)
            let x0 = align == .left ? x : (align == .center ? x - total / 2 : x - total)
            h.text(label, x: x0, y: y, size: size, style: style, color: lc, tracking: track)
            h.text(v, x: x0 + lw, y: y, size: size, style: style, color: value, tracking: track)
        }
        pair("SCORE", String(format: "%07d", engine.score), 32 * s, .left, labelBlue)
        pair("HIGH", String(format: "%07d", max(engine.score, engine.highScore)), W / 2, .center, color(1.0, 0.85, 0.43))
        pair("LEVEL", "\(engine.level)", W - 32 * s, .right, labelBlue)
    }

    /// The band along the bottom of the picture, under the play field.
    private func drawBottomBand(into h: inout SpriteBatch, W: Float, H: Float) {
        h.rect(x: 0, y: 0, w: W, h: 24 * H / 768, color: black)
    }

    private func drawHUD(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        let pal = palette
        drawScoreLine(into: &h, W: W, H: H)
        drawBottomBand(into: &h, W: W, H: H)

        // Spare miners along the bottom left.
        let n = min(max(0, engine.lives - 1), 6)
        for i in 0..<n {
            h.sprite(isRetro ? "retroHeroIdle" : "heroIdle", x: (44 + Float(i) * 28) * s, y: 12 * s, w: 19 * s, h: 22 * s)
        }

        // The level's name and the monsters still loose, in the middle.
        let size = 13 * s, track = 2 * s
        let name = pal.name.uppercased() + "   ·   HOSTILES  "
        let count = "\(engine.monsters.count)"
        let nw = h.textWidth(name, size: size, style: .body, tracking: track)
        let x0 = W / 2 - (nw + h.textWidth(count, size: size, style: .mono, tracking: track)) / 2
        h.text(name, x: x0, y: 6 * s, size: size, style: .body, color: grey, tracking: track)
        h.text(count, x: x0 + nw, y: 6 * s, size: size, style: .mono, color: color(1, 0.42, 0.38), tracking: track)

        // Oxygen along the bottom right.
        let o2 = Int(max(0, ceil(engine.oxygen)))
        let frac = Float(engine.oxygenRatio)
        let low = engine.isLowOxygen
        let o2Col = low ? color(1, 0.24, 0.22) : color(0.32, 0.94, 1.0)
        let blink: Float = low ? (Int(time * 4) % 2 == 0 ? 1 : 0.35) : 1
        let gw = 180 * s, gh = 8 * s
        let gx = W - 32 * s - gw, gy = 8 * s
        h.rect(x: gx, y: gy, w: gw, h: gh, color: color(0.12, 0.14, 0.18, 1))
        h.rect(x: gx, y: gy, w: gw * frac, h: gh, color: isRetro ? o2Col * blink : glow(o2Col, 1.4 * blink))
        for k in 1..<10 { h.rect(x: gx + gw * Float(k) / 10 - 0.5 * s, y: gy, w: 1 * s, h: gh, color: RGBA(0, 0, 0, 0.5)) }
        h.text("OXYGEN", x: gx - 58 * s, y: 6 * s, size: 13 * s, style: .body, align: .right, color: grey, tracking: 2 * s)
        h.text("\(o2)", x: gx - 8 * s, y: 6 * s, size: 13 * s, style: .mono, align: .right, color: o2Col * blink)

        if let bn = banner { drawBanner(bn, into: &h, W: W, H: H, s: s) }
        if case .gameOver = engine.phase {
            h.glowText("GAME OVER", x: W / 2, y: H / 2, size: 64 * s, style: .display,
                       color: pal.hudPrimary.tint, glowStrength: isRetro ? 0 : 0.85, tracking: 8 * s)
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

    /// The pause screen: no menu, the keys are on the strip.
    private func drawPaused(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        h.rect(x: 0, y: 24 * s, w: W, h: H - 68 * s, color: RGBA(0, 0, 0, 0.6))
        h.glowText("PAUSED", x: W / 2, y: H * 0.56, size: 56 * s, style: .display, color: color(0.42, 0.94, 1.0),
                   glowStrength: isRetro ? 0 : 0.5, tracking: 10 * s)
        switch controllerSession.pauseBanner {
        case .disconnected:
            h.text("CONTROLLER DISCONNECTED", x: W / 2, y: H * 0.49, size: 18 * s, style: .mono, align: .center, color: color(1.0, 0.38, 0.24))
            h.text("RECONNECT OR PRESS SPACE / F1 FOR KEYS", x: W / 2, y: H * 0.44, size: 14 * s, style: .body, align: .center, color: color(0.92, 0.96, 1))
        case .reconnected:
            h.text("CONTROLLER RECONNECTED", x: W / 2, y: H * 0.49, size: 18 * s, style: .mono, align: .center, color: color(0.45, 0.96, 0.44))
            h.text("F1, F2, ESC OR OPTIONS TO RESUME", x: W / 2, y: H * 0.44, size: 14 * s, style: .body, align: .center, color: color(0.92, 0.96, 1))
        case .none:
            h.text("F2 OR ESC TO CARRY ON", x: W / 2, y: H * 0.46, size: 15 * s, style: .body, align: .center,
                   color: color(0.84, 0.84, 0.92), tracking: 1.5 * s)
        }
        h.text("F11 TO END GAME (RETURN TO TITLE)", x: W / 2, y: H * 0.39, size: 14 * s, style: .mono, align: .center, color: color(1, 0.85, 0.45))
        h.text("F8: \(controllerSession.statusText(showNoController: false))", x: W / 2, y: H * 0.34, size: 14 * s, style: .mono, align: .center, color: labelBlue)
    }

    // MARK: - Title page

    private func drawTitle(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        // The F5-F7 pages have a solid background of their own, so the girders don't show through.
        h.rect(x: 0, y: 24 * s, w: W, h: H - 68 * s, color: page == .none ? RGBA(0, 0, 0, isRetro ? 0.55 : TitleBackdrop.linearFade) : color(0.02, 0.022, 0.035))
        drawScoreLine(into: &h, W: W, H: H)
        drawBottomBand(into: &h, W: W, H: H)
        switch page {
        case .scores: drawScoresPage(into: &h, W: W, H: H); return
        case .controls: drawControlsPage(into: &h, W: W, H: H); return
        case .scoring: drawScoringPage(into: &h, W: W, H: H); return
        case .none: break
        }

        let textStyle: FontStyle = isRetro ? .mono : .body
        let logoW = min(W * 0.62, 620 * s), logoH = logoW * 280 / 1200
        // Hi-Res: the logo sits in the gap under the top floor. BBC Micro: its blocky title is taller than a gap, so
        // it stands across the second floor on its black backing.
        let ly = H * (isRetro ? 0.68 : 0.746)
        if isRetro {
            let g = BBCTitle.green, c = BBCTitle.cyan
            // The block letters on their own black, as the BBC drew them, so the girders behind don't show between them.
            TitlePanel.bbcTitle("MONSTERS", into: &h, cx: W / 2, cy: ly, width: logoW, maxPixel: 13 * s, scale: s)
            BBCTitle.draw("MONSTERS", into: &h, cx: W / 2, cy: ly, width: logoW, maxPixel: 13 * s, rows: [g, g, g, g, c, c, c, c])
        } else {
            h.sprite("dot", x: W / 2, y: ly, w: logoW * 1.35, h: logoH * 1.5, color: glow(color(0.25, 0.88, 1.0), 0.22))
            h.sprite("logo", x: W / 2, y: ly, w: logoW, h: logoH)
        }
        // Each line of text on its own translucent black, so girders and ladders don't run through it.
        let tag = "DIG THE TRAPS.  DROP THE HORDE.", tagY = ly - logoH * 0.62, tagTracking = (isRetro ? 3 : 5.5) * s
        TitlePanel.line(into: &h, cx: W / 2, y: tagY, width: h.textWidth(tag, size: 17 * s, style: textStyle, tracking: tagTracking), size: 17 * s, scale: s, style: panel)
        h.text(tag, x: W / 2, y: tagY, size: 17 * s, style: textStyle, align: .center, color: color(0.76, 0.94, 1.0), tracking: tagTracking)

        let blink: Float = Int(time * 2) % 2 == 0 ? 1 : 0.55
        // The prompt and the top three sit in the gaps between the girders behind them.
        let press = "PRESS SPACE OR F1 TO PLAY", pressStyle: FontStyle = isRetro ? .mono : .display
        TitlePanel.line(into: &h, cx: W / 2, y: H * 0.329, width: h.textWidth(press, size: 25 * s, style: pressStyle, tracking: 3 * s), size: 25 * s, scale: s, style: panel)
        h.glowText(press, x: W / 2, y: H * 0.329, size: 25 * s, style: pressStyle, color: gold * blink,
                   glowStrength: isRetro ? 0 : 0.3, tracking: 3 * s)
        let shown = min(engine.highScoreStore.entries.count, 3)
        if shown > 0 { TitlePanel.rows(into: &h, cx: W / 2, first: H * 0.219, last: H * 0.219 - Float(shown - 1) * 24 * s, width: 268 * s, scale: s, style: panel) }
        for (i, e) in engine.highScoreStore.entries.prefix(3).enumerated() {
            let y = H * 0.219 - Float(i) * 24 * s
            h.text("\(i + 1).", x: W / 2 - 110 * s, y: y, size: 18 * s, style: .mono, color: labelBlue)
            h.text(e.initials, x: W / 2 - 70 * s, y: y, size: 18 * s, style: .mono, color: ink)
            h.text("\(e.score)", x: W / 2 + 110 * s, y: y, size: 18 * s, style: .mono, align: .right, color: ink)
        }
        let hint = "F5 HIGH SCORES   ·   F6 CONTROLS   ·   F7 SCORING"
        TitlePanel.line(into: &h, cx: W / 2, y: H * 0.07, width: h.textWidth(hint, size: 14 * s, style: textStyle, tracking: 1 * s), size: 14 * s, scale: s, style: panel)
        h.text(hint, x: W / 2, y: H * 0.07, size: 14 * s, style: textStyle, align: .center,
               color: grey, tracking: 1 * s)
    }

    /// Behind title text: 70% black in Hi-Res; solid black in the BBC Micro picture, whose field is already
    /// black, so girders and ladders stop cleanly at the panel's edge.
    private var panel: TitlePanel.Style { .standard(bbc: isRetro) }

    private func pageHeading(_ title: String, into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        h.glowText(title, x: W / 2, y: H * 0.80, size: 40 * s, style: .display, color: gold, glowStrength: isRetro ? 0 : 0.4,
                   tracking: 6 * s)
    }

    private func pageFooter(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        h.text("ESC TO CLOSE   ·   SPACE TO PLAY", x: W / 2, y: H * 0.07, size: 14 * s, style: .body, align: .center,
               color: grey, tracking: 1 * s)
    }

    /// F5: the whole high-score table.
    private func drawScoresPage(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        pageHeading("HIGH SCORES", into: &h, W: W, H: H)
        let top = H * 0.70
        h.text("NAME", x: W / 2 - 150 * s, y: top, size: 14 * s, style: .body, color: grey, tracking: 2 * s)
        h.text("SCORE", x: W / 2 + 70 * s, y: top, size: 14 * s, style: .body, align: .right, color: grey, tracking: 2 * s)
        h.text("LEVEL", x: W / 2 + 190 * s, y: top, size: 14 * s, style: .body, align: .right, color: grey, tracking: 2 * s)
        for (i, e) in engine.highScoreStore.entries.prefix(8).enumerated() {
            let y = top - 44 * s - Float(i) * 40 * s
            h.text("\(i + 1).", x: W / 2 - 200 * s, y: y, size: 22 * s, style: .mono, color: labelBlue)
            h.text(e.initials, x: W / 2 - 150 * s, y: y, size: 22 * s, style: .mono, color: ink)
            h.text("\(e.score)", x: W / 2 + 70 * s, y: y, size: 22 * s, style: .mono, align: .right, color: ink)
            h.text("\(e.level)", x: W / 2 + 190 * s, y: y, size: 22 * s, style: .mono, align: .right, color: grey)
        }
        pageFooter(into: &h, W: W, H: H)
    }

    /// F6: the keyboard and the controller.
    private func drawControlsPage(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        pageHeading("CONTROLS", into: &h, W: W, H: H)
        let groups: [(String, [(String, String)])] = [
            ("KEYBOARD", [("Walk / climb", "← → ↑ ↓  or  W A S D"), ("Dig or fill", "Space  Return  (does what is needed)"),
                          ("Dig", "J  Q  1"), ("Fill", "K  E  2"), ("Pause", "F2  Esc  P")]),
            ("CONTROLLER", [("Walk / climb", "Left stick or D-pad"), ("Dig or fill", "A / ✕"),
                            ("Dig", "X / □, LB / L1 or LT / L2"), ("Fill", "B / ○, RB / R1 or RT / R2"), ("Pause", "Menu / Options"),
                            ("", "Set F8 to JOYSTICK to use a controller")]),
        ]
        var y = H * 0.70
        for (heading, rows) in groups {
            h.text(heading, x: W / 2, y: y, size: 16 * s, style: .display, align: .center, color: labelBlue, tracking: 3 * s)
            y -= 28 * s
            for r in rows {
                h.text(r.0.uppercased(), x: W / 2 - 20 * s, y: y, size: 14 * s, style: .body, align: .right, color: color(0.62, 0.72, 0.82),
                       tracking: 2 * s)
                h.text(r.1, x: W / 2, y: y, size: 16 * s, style: .body, color: color(0.92, 0.96, 1))
                y -= 24 * s
            }
            y -= 18 * s
        }
        h.text("The bottom floor is solid - dig on the girders above", x: W / 2, y: H * 0.155, size: 16 * s, style: .body,
               align: .center, color: color(0.55, 0.95, 0.72))
        h.text("F8 CHOOSES KEYS OR JOYSTICK   ·   NOW: \(controllerSession.statusText(showNoController: true))", x: W / 2, y: H * 0.105, size: 15 * s, style: .body,
               align: .center, color: color(1, 0.85, 0.45), tracking: 1.5 * s)
        pageFooter(into: &h, W: W, H: H)
    }

    /// F7: how the monsters are dropped, and what each is worth.
    private func drawScoringPage(into h: inout SpriteBatch, W: Float, H: Float) {
        let s = H / 768
        pageHeading("SCORING", into: &h, W: W, H: H)
        let lines = [
            "Dig a hole in a girder, let a monster fall in, then fill the hole to drop it through.",
            "Each monster must fall far enough to die: it scores its value for every floor it falls.",
            "Oxygen runs out as you work; what is left when the level is clear is a bonus.",
        ]
        for (i, l) in lines.enumerated() {
            h.text(l, x: W / 2, y: H * 0.71 - Float(i) * 24 * s, size: 16 * s, style: .body, align: .center, color: color(0.86, 0.88, 0.95))
        }
        h.text("MUST FALL", x: W / 2 + 60 * s, y: H * 0.56, size: 14 * s, style: .body, align: .right, color: grey, tracking: 2 * s)
        h.text("POINTS", x: W / 2 + 230 * s, y: H * 0.56, size: 14 * s, style: .body, align: .right, color: grey, tracking: 2 * s)
        let rows: [(String, String, String, String)] = [
            ("red0", "Red monster", "1 FLOOR", "100 A FLOOR"),
            ("green0", "Green boss", "2 FLOORS", "200 A FLOOR"),
            ("blue0", "Blue super boss", "3 FLOORS", "300 A FLOOR"),
            ("cutGlow", "Crush chain", "", "+\(MonstersScoring.crushBonus)"),
        ]
        for (i, r) in rows.enumerated() {
            let y = H * 0.49 - Float(i) * 54 * s
            let sprite = isRetro && r.0 != "cutGlow" ? "retro" + r.0.prefix(1).uppercased() + r.0.dropFirst() : r.0
            h.sprite(sprite, x: W / 2 - 250 * s, y: y + 7 * s, w: 40 * s, h: 38 * s)
            h.text(r.1, x: W / 2 - 210 * s, y: y, size: 20 * s, style: .body, color: color(0.90, 0.95, 1))
            h.text(r.2, x: W / 2 + 60 * s, y: y, size: 18 * s, style: .mono, align: .right, color: ink)
            h.text(r.3, x: W / 2 + 230 * s, y: y, size: 18 * s, style: .mono, align: .right, color: gold)
        }
        h.text("An extra miner at \(MonstersScoring.firstExtraLifeScore.formatted()) points, then every \(MonstersScoring.extraLifeInterval.formatted()).",
               x: W / 2, y: H * 0.14, size: 16 * s, style: .body, align: .center, color: color(0.55, 0.95, 0.72))
        pageFooter(into: &h, W: W, H: H)
    }

    private func drawInitials(into h: inout SpriteBatch, W: Float, H: Float) {
        guard case let .highScoreEntry(state) = engine.phase else { return }
        let s = H / 768
        h.rect(x: 0, y: 24 * s, w: W, h: H - 68 * s, color: RGBA(0, 0, 0, 0.55))
        drawScoreLine(into: &h, W: W, H: H)
        drawBottomBand(into: &h, W: W, H: H)
        h.glowText("NEW HIGH SCORE", x: W / 2, y: H * 0.68, size: 50 * s, style: .display, color: color(0.45, 0.95, 1.0),
                   glowStrength: isRetro ? 0 : 0.65, tracking: 8 * s)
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
    func debugResume() { resume() }
    func debugBeginInitials() { engine.beginHighScoreEntry() }
}
