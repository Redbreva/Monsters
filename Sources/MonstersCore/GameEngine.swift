import Foundation

public struct PlayerInput: Equatable, Sendable {
    public var moveX: Double
    public var moveY: Double
    public var digHeld: Bool
    public var fillHeld: Bool
    public var smartActionHeld: Bool

    public init(
        moveX: Double = 0,
        moveY: Double = 0,
        digHeld: Bool = false,
        fillHeld: Bool = false,
        smartActionHeld: Bool = false
    ) {
        self.moveX = moveX
        self.moveY = moveY
        self.digHeld = digHeld
        self.fillHeld = fillHeld
        self.smartActionHeld = smartActionHeld
    }
}

public enum MonstersScoring {
    public static let crushBonus = 200
    public static let oxygenTickStep = 20
    public static let firstExtraLifeScore = 5_000
    public static let extraLifeInterval = 15_000
    public static let maxReserveLives = 5
}

public final class GameEngine {
    public private(set) var phase: GamePhase = .title
    public private(set) var level: Int = 1
    public private(set) var levelConfig: LevelConfig = LevelConfig.config(forLevel: 1)
    public private(set) var score: Int = 0
    public private(set) var highScore: Int = 0
    public private(set) var lives: Int = 3
    public private(set) var oxygen: Double = 2200.0
    public private(set) var nextExtraLifeScore: Int = MonstersScoring.firstExtraLifeScore

    public private(set) var girders: [[GirderTile]]
    public private(set) var player: Player
    public private(set) var monsters: [Monster] = []
    public private(set) var floatingScores: [FloatingScore] = []
    public private(set) var sparks: [SparkParticle] = []

    public private(set) var screenShake: Double = 0
    public private(set) var extraLifeFlashTimer: Double = 0
    public var isPaused: Bool = false

    public let highScoreStore: HighScoreStore

    private enum SmartActionLatch {
        case none
        case digging
        case filling
    }

    private var nextMonsterId: Int = 1
    private var stepSoundTimer: Double = 0
    /// Time spent on the current shovelful (digging or filling one stage), and the tile it is for.
    private var shovelClock: Double = 0
    private var previousAction: PlayerAction = .none
    private var actionHeldLastFrame = false
    private var lowOxygenBeepTimer: Double = 0
    private var oxygenTickCount: Int = 0
    private var smartActionLatch: SmartActionLatch = .none
    private var pendingSoundEvents: [GameSoundEvent] = []
    private var pendingHapticEvents: [HapticEvent] = []

    public var hasTrappedMonster: Bool {
        monsters.contains(where: {
            if case .trapped = $0.state { return true }
            return false
        })
    }

    public var isLowOxygen: Bool {
        oxygen > 0 && oxygen < 420
    }

    public var oxygenRatio: Double {
        min(1.0, max(0.0, oxygen / Double(max(1, levelConfig.startingOxygen))))
    }

    public init(highScoreStore: HighScoreStore = HighScoreStore()) {
        self.highScoreStore = highScoreStore
        self.highScore = highScoreStore.topScore
        self.girders = Array(repeating: Array(repeating: GirderTile(), count: ArenaSpec.cols), count: ArenaSpec.floors)
        self.player = Player(pos: Vec2(ArenaSpec.colCenterX(ArenaSpec.cols / 2), ArenaSpec.floorY(5)), floor: 5)
        setupLevel(1, enterPlaying: false)
    }

    public func drainSoundEvents() -> [GameSoundEvent] {
        let events = pendingSoundEvents
        pendingSoundEvents.removeAll(keepingCapacity: true)
        return events
    }

    public func drainHapticEvents() -> [HapticEvent] {
        let events = pendingHapticEvents
        pendingHapticEvents.removeAll(keepingCapacity: true)
        return events
    }

    public func startNewGame() {
        level = 1
        score = 0
        lives = 3
        nextExtraLifeScore = MonstersScoring.firstExtraLifeScore
        isPaused = false
        screenShake = 0
        extraLifeFlashTimer = 0
        smartActionLatch = .none
        setupLevel(1, enterPlaying: true)
        phase = .levelIntro(timer: 1.5)
        pendingSoundEvents.append(.levelStart)
    }

    public func returnToTitle() {
        isPaused = false
        setupLevel(1, enterPlaying: false)
        phase = .title
    }

    /// Ends the game early for the high-score table (F11 on a score that makes it): straight to the initials.
    public func beginHighScoreEntry() {
        isPaused = false
        phase = .highScoreEntry(HighScoreEntryState(score: score, level: level))
    }

    /// How long one shovelful takes when digging, and when filling.
    public static let digStrokeTime = 0.135
    public static let fillStrokeTime = 0.11

    public func togglePause() {
        switch phase {
        case .playing, .levelIntro, .playerHit, .levelClear:
            isPaused.toggle()
        default:
            break
        }
    }

    // MARK: - Ladder & Girder Queries

    public func hasLadderUp(floor: Int, col: Int) -> Bool {
        guard floor > 0 && floor < ArenaSpec.floors else { return false }
        return levelConfig.ladders[floor - 1].contains(col)
    }

    public func hasLadderDown(floor: Int, col: Int) -> Bool {
        guard floor >= 0 && floor < ArenaSpec.floors - 1 else { return false }
        return levelConfig.ladders[floor].contains(col)
    }

    public func canDig(floor: Int, col: Int) -> Bool {
        // Bottom bedrock floor (floor 5) cannot be dug; ladder junctions cannot be dug.
        guard floor >= 0 && floor < ArenaSpec.floors - 1 else { return false }
        guard col >= 0 && col < ArenaSpec.cols else { return false }
        if hasLadderUp(floor: floor, col: col) || hasLadderDown(floor: floor, col: col) {
            return false
        }
        return true
    }

    // MARK: - High Score Entry Navigation

    public func highScoreMoveChar(delta: Int) {
        guard case .highScoreEntry(var state) = phase else { return }
        let count = HighScoreEntryState.alphabet.count
        let cur = state.letters[state.activeSlot]
        state.letters[state.activeSlot] = ((cur + delta) % count + count) % count
        phase = .highScoreEntry(state)
    }

    public func highScoreNextSlot() {
        guard case .highScoreEntry(var state) = phase else { return }
        if state.activeSlot < 2 {
            state.activeSlot += 1
            phase = .highScoreEntry(state)
        } else {
            highScoreCommit()
        }
    }

    public func highScorePrevSlot() {
        guard case .highScoreEntry(var state) = phase else { return }
        if state.activeSlot > 0 {
            state.activeSlot -= 1
            phase = .highScoreEntry(state)
        }
    }

    public func highScoreTypeChar(_ char: Character) {
        guard case .highScoreEntry(var state) = phase else { return }
        let upper = Character(String(char).uppercased())
        if let idx = HighScoreEntryState.alphabet.firstIndex(of: upper) {
            state.letters[state.activeSlot] = idx
            if state.activeSlot < 2 {
                state.activeSlot += 1
            }
            phase = .highScoreEntry(state)
        }
    }

    public func highScoreBackspace() {
        guard case .highScoreEntry(var state) = phase else { return }
        if state.activeSlot > 0 {
            state.activeSlot -= 1
        }
        state.letters[state.activeSlot] = 0
        phase = .highScoreEntry(state)
    }

    public func highScoreCommit() {
        guard case .highScoreEntry(let state) = phase else { return }
        highScoreStore.record(initials: state.initialsString, score: state.score, level: state.level)
        highScore = max(highScore, highScoreStore.topScore)
        phase = .gameOver
    }

    // MARK: - Simulation Step

    public func update(dt rawDt: Double, input: PlayerInput = PlayerInput()) {
        let dt = min(0.05, max(0.0, rawDt))
        if isPaused { return }

        screenShake = max(0, screenShake - dt * 26.0)
        extraLifeFlashTimer = max(0, extraLifeFlashTimer - dt)
        updateFloatingScores(dt: dt)
        updateSparks(dt: dt)

        switch phase {
        case .title:
            updateMonsters(dt: dt, isAttract: true)

        case .levelIntro(var timer):
            timer -= dt
            if timer <= 0 {
                phase = .playing
            } else {
                phase = .levelIntro(timer: timer)
            }

        case .playing:
            player.invulnTimer = max(0, player.invulnTimer - dt)
            updateOxygen(dt: dt)
            guard case .playing = phase else { return }

            updatePlayer(dt: dt, input: input)
            updateMonsters(dt: dt, isAttract: false)
            checkPlayerMonsterCollisions()

            if case .playing = phase, monsters.isEmpty {
                oxygenTickCount = 0
                phase = .levelClear(OxygenBonusState(remainingOxygen: Int(max(0, oxygen))))
            }

        case .playerHit(var timer):
            timer -= dt
            if timer <= 0 {
                lives -= 1
                if lives > 0 {
                    respawnAfterDeath()
                } else {
                    if highScoreStore.qualifies(score: score) {
                        phase = .highScoreEntry(HighScoreEntryState(score: score, level: level))
                    } else {
                        phase = .gameOver
                    }
                }
            } else {
                phase = .playerHit(timer: timer)
            }

        case .levelClear(var bonus):
            bonus.stepTimer -= dt
            if bonus.stepTimer <= 0 {
                if bonus.remainingOxygen > 0 {
                    let chunk = min(bonus.remainingOxygen, 40)
                    bonus.remainingOxygen -= chunk
                    let pts = chunk / 2
                    bonus.pointsAdded += pts
                    addPoints(pts)
                    oxygen = Double(bonus.remainingOxygen)
                    oxygenTickCount += 1
                    pendingSoundEvents.append(.oxygenTick(step: oxygenTickCount))
                    bonus.stepTimer = 0.032
                    phase = .levelClear(bonus)
                } else {
                    level += 1
                    setupLevel(level, enterPlaying: true)
                    phase = .levelIntro(timer: 1.4)
                    pendingSoundEvents.append(.levelStart)
                }
            } else {
                phase = .levelClear(bonus)
            }

        case .highScoreEntry, .gameOver:
            break
        }
    }

    // MARK: - Testing Helpers

    public func clearForTesting(level: Int = 1) {
        self.level = level
        self.levelConfig = LevelConfig.config(forLevel: level)
        self.girders = Array(repeating: Array(repeating: GirderTile(), count: ArenaSpec.cols), count: ArenaSpec.floors)
        self.monsters.removeAll()
        self.floatingScores.removeAll()
        self.sparks.removeAll()
        self.score = 0
        self.lives = 3
        self.oxygen = Double(levelConfig.startingOxygen)
        self.nextExtraLifeScore = MonstersScoring.firstExtraLifeScore
        self.player = Player(pos: Vec2(ArenaSpec.colCenterX(ArenaSpec.cols / 2), ArenaSpec.floorY(5)), floor: 5)
        self.phase = .playing
    }

    public func setHoleForTesting(floor: Int, col: Int, progress: Double = 1.0) {
        guard floor >= 0 && floor < ArenaSpec.floors && col >= 0 && col < ArenaSpec.cols else { return }
        girders[floor][col].digProgress = progress
    }

    @discardableResult
    public func spawnTestMonster(kind: MonsterKind, floor: Int, col: Int, dirX: Int = 1, speed: Double = 70.0) -> Int {
        let m = Monster(
            id: allocateMonsterId(),
            kind: kind,
            pos: Vec2(ArenaSpec.colCenterX(col), ArenaSpec.floorY(floor)),
            floor: floor,
            dirX: dirX,
            speed: speed
        )
        monsters.append(m)
        return m.id
    }

    public func setPlayerForTesting(floor: Int, col: Int, facing: Int = 1) {
        player.floor = floor
        player.onLadder = false
        player.facing = facing >= 0 ? 1 : -1
        player.pos = Vec2(ArenaSpec.colCenterX(col), ArenaSpec.floorY(floor))
        player.action = .none
    }

    public func setOxygenForTesting(_ value: Double) {
        oxygen = max(0, value)
    }

    public func addPointsForTesting(_ pts: Int) {
        addPoints(pts)
    }

    public func setLivesForTesting(_ count: Int) {
        lives = max(0, count)
    }

    // MARK: - Private Setup

    private func allocateMonsterId() -> Int {
        defer { nextMonsterId += 1 }
        return nextMonsterId
    }

    private func setupLevel(_ lv: Int, enterPlaying: Bool) {
        levelConfig = LevelConfig.config(forLevel: lv)
        girders = Array(repeating: Array(repeating: GirderTile(), count: ArenaSpec.cols), count: ArenaSpec.floors)
        monsters.removeAll()
        floatingScores.removeAll()
        sparks.removeAll()
        oxygen = Double(levelConfig.startingOxygen)
        lowOxygenBeepTimer = 0
        smartActionLatch = .none

        // Spawn explorer at bottom center
        player = Player(pos: Vec2(ArenaSpec.colCenterX(ArenaSpec.cols / 2), ArenaSpec.floorY(5)), floor: 5)
        player.invulnTimer = enterPlaying ? 1.0 : 0

        // Spawn monsters staggered across upper floors 0...3
        for (idx, kind) in levelConfig.monsters.enumerated() {
            let floor = idx % 4
            let col = ((idx * 5) + 2) % ArenaSpec.cols
            let dir = (idx % 2 == 0) ? 1 : -1
            let speed = levelConfig.monsterSpeed * (kind == .blue ? 1.15 : (kind == .green ? 1.06 : 1.0))
            monsters.append(
                Monster(
                    id: allocateMonsterId(),
                    kind: kind,
                    pos: Vec2(ArenaSpec.colCenterX(col), ArenaSpec.floorY(floor)),
                    floor: floor,
                    dirX: dir,
                    speed: speed
                )
            )
        }
    }

    private func respawnAfterDeath() {
        girders = Array(repeating: Array(repeating: GirderTile(), count: ArenaSpec.cols), count: ArenaSpec.floors)
        oxygen = Double(levelConfig.startingOxygen)
        smartActionLatch = .none
        player = Player(pos: Vec2(ArenaSpec.colCenterX(ArenaSpec.cols / 2), ArenaSpec.floorY(5)), floor: 5)
        player.invulnTimer = 2.0

        // Reset any trapped/falling monsters cleanly to upper patrol floors away from spawn
        for idx in monsters.indices {
            let f = idx % 3
            let c = (idx * 5 + 1) % ArenaSpec.cols
            monsters[idx].floor = f
            monsters[idx].pos = Vec2(ArenaSpec.colCenterX(c), ArenaSpec.floorY(f))
            monsters[idx].state = .patrolling
        }
        phase = .playing
    }

    // MARK: - Oxygen

    private func updateOxygen(dt: Double) {
        oxygen = max(0, oxygen - 24.0 * dt)
        if oxygen <= 0 {
            triggerPlayerDeath()
            return
        }
        if isLowOxygen {
            lowOxygenBeepTimer -= dt
            if lowOxygenBeepTimer <= 0 {
                lowOxygenBeepTimer = 0.85
                pendingSoundEvents.append(.lowOxygenBeep)
            }
        }
    }

    // MARK: - Player Movement, Climbing, Digging & Filling

    private func updatePlayer(dt: Double, input: PlayerInput) {
        previousAction = player.action
        player.action = .none
        if !input.smartActionHeld {
            smartActionLatch = .none
        }
        let actionHeld = input.smartActionHeld || input.digHeld || input.fillHeld
        let actionPressed = actionHeld && !actionHeldLastFrame
        actionHeldLastFrame = actionHeld

        // A press that finds nothing to dig or fill still answers, with a clunk and a puff at the shovel.
        if actionPressed && player.onLadder {
            refuseAction()
        }

        // 1. Handle Dig / Fill / Smart Action when standing on a girder
        if !player.onLadder && actionHeld {
            defer { if actionPressed && player.action == .none { refuseAction() } }
            if input.smartActionHeld {
                if hasTrappedMonsterWithinReach() {
                    smartActionLatch = .filling
                    if performFillIfAvailable(dt: dt) {
                        return
                    }
                } else if smartActionLatch == .none {
                    smartActionLatch = hasOpenHoleWithinReach() ? .filling : .digging
                }

                switch smartActionLatch {
                case .filling:
                    if performFillIfAvailable(dt: dt) {
                        return
                    }
                case .digging:
                    if performDigIfAvailable(dt: dt) {
                        return
                    }
                case .none:
                    break
                }
            } else if input.fillHeld {
                if performFillIfAvailable(dt: dt) {
                    return
                }
            } else if input.digHeld {
                if performDigIfAvailable(dt: dt) {
                    return
                }
            }
        }

        // 2. Ladder climbing or entry
        let climbSpeed = 160.0
        let walkSpeed = 185.0

        if player.onLadder {
            if abs(input.moveY) > 0.15 {
                let dirY = input.moveY < 0 ? -1.0 : 1.0
                player.pos.y += dirY * climbSpeed * dt
                player.animPhase += dt * 11.0
                stepSoundTimer -= dt
                if stepSoundTimer <= 0 {
                    stepSoundTimer = 0.14
                    pendingSoundEvents.append(.ladderStep)
                }

                // Check bounds of current ladder segment
                let topFloor = max(0, player.floor - (hasLadderUp(floor: player.floor, col: player.ladderCol) ? 1 : 0))
                let botFloor = min(ArenaSpec.floors - 1, player.floor + (hasLadderDown(floor: player.floor, col: player.ladderCol) ? 1 : 0))
                let minY = ArenaSpec.floorY(topFloor)
                let maxY = ArenaSpec.floorY(botFloor)

                if player.pos.y <= minY + 2.0 {
                    player.pos.y = minY
                    player.floor = topFloor
                    if input.moveY < -0.15 && hasLadderUp(floor: player.floor, col: player.ladderCol) {
                        // Continue climbing onto next ladder segment
                    } else {
                        player.onLadder = false
                    }
                } else if player.pos.y >= maxY - 2.0 {
                    player.pos.y = maxY
                    player.floor = botFloor
                    if input.moveY > 0.15 && hasLadderDown(floor: player.floor, col: player.ladderCol) {
                        // Continue climbing down
                    } else {
                        player.onLadder = false
                    }
                }
            } else if abs(input.moveX) > 0.25 {
                // Allow stepping off ladder onto nearest floor if within 16 px
                for f in 0..<ArenaSpec.floors {
                    if abs(player.pos.y - ArenaSpec.floorY(f)) < 18.0 {
                        player.pos.y = ArenaSpec.floorY(f)
                        player.floor = f
                        player.onLadder = false
                        break
                    }
                }
            }
            return
        }

        // 3. Standing on girder: check ladder entry
        if abs(input.moveY) > 0.25 {
            let wantUp = input.moveY < 0
            if let snapCol = findNearestLadderColumn(floor: player.floor, x: player.pos.x, up: wantUp) {
                player.onLadder = true
                player.ladderCol = snapCol
                player.pos.x = ArenaSpec.colCenterX(snapCol)
                player.pos.y += (wantUp ? -1.0 : 1.0) * climbSpeed * dt
                return
            }
        }

        // 4. Horizontal walk along girder
        if abs(input.moveX) > 0.1 {
            let dir = input.moveX >= 0 ? 1 : -1
            player.facing = dir
            player.pos.x = min(ArenaSpec.maxX, max(ArenaSpec.minX, player.pos.x + input.moveX * walkSpeed * dt))
            player.animPhase += dt * 14.0 * abs(input.moveX)
            stepSoundTimer -= dt
            if stepSoundTimer <= 0 {
                stepSoundTimer = 0.16
                pendingSoundEvents.append(.footstep)
            }
        }
    }

    private func findNearestLadderColumn(floor: Int, x: Double, up: Bool) -> Int? {
        let gapIndex = up ? (floor - 1) : floor
        guard gapIndex >= 0 && gapIndex < levelConfig.ladders.count else { return nil }
        for col in levelConfig.ladders[gapIndex] {
            if abs(x - ArenaSpec.colCenterX(col)) <= 16.0 {
                return col
            }
        }
        return nil
    }

    private func candidateActionColumns() -> [Int] {
        let curCol = ArenaSpec.colForX(player.pos.x)
        return [curCol + player.facing, curCol - player.facing, curCol]
    }

    private func digCandidateColumns() -> [Int] {
        let curCol = ArenaSpec.colForX(player.pos.x)
        // Dig into the deck tile directly in front of the explorer. If that is a ladder junction (or off the
        // field), dig the tile on the other side instead and turn to face it.
        let front = curCol + player.facing
        let frontBlocked = front < 0 || front >= ArenaSpec.cols ||
            hasLadderUp(floor: player.floor, col: front) || hasLadderDown(floor: player.floor, col: front)
        return frontBlocked ? [front, curCol - player.facing] : [front]
    }

    private func refuseAction() {
        let shovel = Vec2(player.pos.x + Double(player.facing) * 20, ArenaSpec.floorY(player.floor) - 4)
        let pan = Float((shovel.x / ArenaSpec.width) * 2.0 - 1.0)
        pendingSoundEvents.append(.actionRefused(x: pan))
        emitSparks(at: shovel, count: 7, color: ColorRGBA(hex: 0x9AA4B4))
    }

    private func hasTrappedMonsterWithinReach() -> Bool {
        for col in candidateActionColumns() where col >= 0 && col < ArenaSpec.cols {
            guard abs(player.pos.x - ArenaSpec.colCenterX(col)) <= 52.0 else { continue }
            if monsters.contains(where: {
                if case let .trapped(tFloor, tCol, _) = $0.state {
                    return tFloor == player.floor && tCol == col
                }
                return false
            }) {
                return true
            }
        }
        return false
    }

    private func hasOpenHoleWithinReach() -> Bool {
        candidateActionColumns().contains(where: {
            $0 >= 0 && $0 < ArenaSpec.cols &&
            girders[player.floor][$0].isOpen &&
            abs(player.pos.x - ArenaSpec.colCenterX($0)) <= 52.0
        })
    }

    private func performDigIfAvailable(dt: Double) -> Bool {
        let curCol = ArenaSpec.colForX(player.pos.x)
        let candidateCols = digCandidateColumns()
        guard let targetCol = candidateCols.first(where: {
            $0 >= 0 && $0 < ArenaSpec.cols &&
            canDig(floor: player.floor, col: $0) &&
            !girders[player.floor][$0].isOpen &&
            abs(player.pos.x - ArenaSpec.colCenterX($0)) <= 52.0
        }) else {
            return false
        }

        if targetCol > curCol {
            player.facing = 1
        } else if targetCol < curCol {
            player.facing = -1
        }
        player.action = .digging(floor: player.floor, col: targetCol)
        player.animPhase += dt * 18.0
        // Each shovelful takes the hole one stage deeper; the first lands at once, then one per digStrokeTime.
        if previousAction != player.action { shovelClock = Self.digStrokeTime }
        shovelClock += dt
        guard shovelClock >= Self.digStrokeTime else { return true }
        shovelClock = min(shovelClock - Self.digStrokeTime, Self.digStrokeTime)
        let wasOpen = girders[player.floor][targetCol].isOpen
        girders[player.floor][targetCol].digProgress = min(1.0, girders[player.floor][targetCol].digProgress + 1.0 / Double(GirderTile.depthStages))
        let pan = Float((ArenaSpec.colCenterX(targetCol) / ArenaSpec.width) * 2.0 - 1.0)

        pendingSoundEvents.append(.digTick(x: pan))
        pendingHapticEvents.append(.dig)
        emitSparks(
            at: Vec2(ArenaSpec.colCenterX(targetCol), ArenaSpec.floorY(player.floor) + 6),
            count: 4,
            color: levelConfig.palette.girderHighlight
        )

        if !wasOpen && girders[player.floor][targetCol].isOpen {
            pendingSoundEvents.append(.holeOpened(x: pan))
            emitSparks(
                at: Vec2(ArenaSpec.colCenterX(targetCol), ArenaSpec.floorY(player.floor) + 8),
                count: 10,
                color: ColorRGBA.white
            )
        }
        return true
    }

    private func performFillIfAvailable(dt: Double) -> Bool {
        let curCol = ArenaSpec.colForX(player.pos.x)
        let candidateCols = candidateActionColumns()

        // 1. Prioritize filling a hole that has a trapped monster
        for col in candidateCols where col >= 0 && col < ArenaSpec.cols {
            guard abs(player.pos.x - ArenaSpec.colCenterX(col)) <= 52.0 else { continue }
            if let mIdx = monsters.firstIndex(where: {
                if case let .trapped(tFloor, tCol, _) = $0.state {
                    return tFloor == player.floor && tCol == col
                }
                return false
            }) {
                if col > curCol {
                    player.facing = 1
                } else if col < curCol {
                    player.facing = -1
                }
                player.action = .filling(floor: player.floor, col: col)
                girders[player.floor][col].digProgress = 0.0
                monsters[mIdx].state = .falling(startFloor: player.floor, col: col, floorsFallen: 0, vy: 120.0)
                monsters[mIdx].pos = Vec2(ArenaSpec.colCenterX(col), ArenaSpec.floorY(player.floor) + 10.0)
                let pan = Float((ArenaSpec.colCenterX(col) / ArenaSpec.width) * 2.0 - 1.0)
                pendingSoundEvents.append(.fillTick(x: pan))
                pendingSoundEvents.append(.monsterFall(floors: 1, x: pan))
                pendingHapticEvents.append(.fill)
                emitSparks(at: monsters[mIdx].pos, count: 10, color: levelConfig.palette.girderHighlight)
                return true
            }
        }

        // 2. Otherwise fill any open or partially dug hole nearby
        guard let targetCol = candidateCols.first(where: {
            $0 >= 0 && $0 < ArenaSpec.cols &&
            girders[player.floor][$0].digProgress > 0.0 &&
            abs(player.pos.x - ArenaSpec.colCenterX($0)) <= 52.0
        }) else {
            return false
        }

        if targetCol > curCol {
            player.facing = 1
        } else if targetCol < curCol {
            player.facing = -1
        }
        player.action = .filling(floor: player.floor, col: targetCol)
        player.animPhase += dt * 18.0
        // Filling puts the hole back a stage at a time; the first shovelful lands at once.
        if previousAction != player.action { shovelClock = Self.fillStrokeTime }
        shovelClock += dt
        guard shovelClock >= Self.fillStrokeTime else { return true }
        shovelClock = min(shovelClock - Self.fillStrokeTime, Self.fillStrokeTime)
        girders[player.floor][targetCol].digProgress = max(0.0, girders[player.floor][targetCol].digProgress - 1.0 / Double(GirderTile.depthStages))

        let pan = Float((ArenaSpec.colCenterX(targetCol) / ArenaSpec.width) * 2.0 - 1.0)
        pendingSoundEvents.append(.fillTick(x: pan))
        pendingHapticEvents.append(.fill)
        emitSparks(
            at: Vec2(ArenaSpec.colCenterX(targetCol), ArenaSpec.floorY(player.floor) + 6),
            count: 4,
            color: levelConfig.palette.girderHighlight
        )
        return true
    }

    // MARK: - Monster AI, Trapping & Multi-Floor Falling

    private func updateMonsters(dt: Double, isAttract: Bool) {
        var killedIds: Set<Int> = []

        for idx in monsters.indices {
            if killedIds.contains(monsters[idx].id) { continue }
            monsters[idx].animPhase += dt * 10.0

            switch monsters[idx].state {
            case .patrolling:
                monsters[idx].pos.x += Double(monsters[idx].dirX) * monsters[idx].speed * dt
                monsters[idx].pos.y = ArenaSpec.floorY(monsters[idx].floor)

                if monsters[idx].pos.x <= ArenaSpec.minX {
                    monsters[idx].pos.x = ArenaSpec.minX
                    monsters[idx].dirX = 1
                } else if monsters[idx].pos.x >= ArenaSpec.maxX {
                    monsters[idx].pos.x = ArenaSpec.maxX
                    monsters[idx].dirX = -1
                }

                let col = ArenaSpec.colForX(monsters[idx].pos.x)
                let colCenter = ArenaSpec.colCenterX(col)

                // Fall into open hole!
                if !isAttract && girders[monsters[idx].floor][col].isOpen && abs(monsters[idx].pos.x - colCenter) < 12.0 {
                    let alreadyOccupied = monsters.contains(where: {
                        if case let .trapped(tf, tc, _) = $0.state {
                            return tf == monsters[idx].floor && tc == col
                        }
                        return false
                    })
                    if !alreadyOccupied {
                        let trapTime = max(3.4, 5.2 - Double(level - 1) * 0.25)
                        monsters[idx].state = .trapped(floor: monsters[idx].floor, col: col, timer: trapTime)
                        monsters[idx].pos = Vec2(colCenter, ArenaSpec.floorY(monsters[idx].floor) + 8.0)
                        let pan = Float((colCenter / ArenaSpec.width) * 2.0 - 1.0)
                        pendingSoundEvents.append(.monsterTrapped(x: pan))
                        continue
                    }
                }

                // Occasionally climb a ladder toward player's floor (or randomly in attract)
                monsters[idx].decisionCooldown -= dt
                if monsters[idx].decisionCooldown <= 0 && abs(monsters[idx].pos.x - colCenter) < 8.0 {
                    monsters[idx].decisionCooldown = Double.random(in: 0.7...1.8)
                    let targetIsAbove = isAttract ? Bool.random() : (player.floor < monsters[idx].floor)
                    let targetIsBelow = isAttract ? !targetIsAbove : (player.floor > monsters[idx].floor)
                    if targetIsAbove && hasLadderUp(floor: monsters[idx].floor, col: col) {
                        monsters[idx].state = .climbing(targetFloor: monsters[idx].floor - 1, ladderCol: col)
                        monsters[idx].pos.x = colCenter
                    } else if targetIsBelow && hasLadderDown(floor: monsters[idx].floor, col: col) {
                        monsters[idx].state = .climbing(targetFloor: monsters[idx].floor + 1, ladderCol: col)
                        monsters[idx].pos.x = colCenter
                    }
                }

            case let .climbing(targetFloor, ladderCol):
                let targetY = ArenaSpec.floorY(targetFloor)
                let climbSpeed = monsters[idx].speed * 0.88
                let dy = targetY - monsters[idx].pos.y
                monsters[idx].pos.x = ArenaSpec.colCenterX(ladderCol)
                if abs(dy) <= climbSpeed * dt + 1.5 {
                    monsters[idx].pos.y = targetY
                    monsters[idx].floor = targetFloor
                    monsters[idx].state = .patrolling
                    if !isAttract && abs(player.pos.x - monsters[idx].pos.x) > 8.0 {
                        monsters[idx].dirX = player.pos.x >= monsters[idx].pos.x ? 1 : -1
                    }
                } else {
                    monsters[idx].pos.y += (dy >= 0 ? 1.0 : -1.0) * climbSpeed * dt
                }

            case let .trapped(tFloor, tCol, timer):
                let remaining = timer - dt
                if remaining <= 0 {
                    // Escape and refill the hole
                    girders[tFloor][tCol].digProgress = 0.0
                    monsters[idx].state = .patrolling
                    monsters[idx].pos = Vec2(ArenaSpec.colCenterX(tCol), ArenaSpec.floorY(tFloor))
                } else {
                    monsters[idx].state = .trapped(floor: tFloor, col: tCol, timer: remaining)
                }

            case let .falling(startFloor, col, floorsFallen, vy):
                let nextVy = min(560.0, vy + 780.0 * dt)
                monsters[idx].pos.y += nextVy * dt
                let nextFloor = startFloor + floorsFallen + 1

                if nextFloor < ArenaSpec.floors && monsters[idx].pos.y >= ArenaSpec.floorY(nextFloor) {
                    let updatedFloors = floorsFallen + 1
                    let colX = ArenaSpec.colCenterX(col)

                    // Crush any monsters standing at (nextFloor, col)
                    for otherIdx in monsters.indices where otherIdx != idx && !killedIds.contains(monsters[otherIdx].id) {
                        if monsters[otherIdx].floor == nextFloor && abs(monsters[otherIdx].pos.x - colX) < 24.0 {
                            let crushPos = monsters[otherIdx].pos
                            killedIds.insert(monsters[otherIdx].id)
                            addPoints(MonstersScoring.crushBonus)
                            floatingScores.append(FloatingScore(pos: crushPos, text: "\(MonstersScoring.crushBonus)", color: ColorRGBA(hex: 0xFFE63B)))
                            emitSparks(at: crushPos, count: 16, color: ColorRGBA(hex: 0xFFE63B))
                            let pan = Float((crushPos.x / ArenaSpec.width) * 2.0 - 1.0)
                            pendingSoundEvents.append(.monsterKilled(points: MonstersScoring.crushBonus, x: pan))
                            pendingHapticEvents.append(.kill(heavy: true))
                        }
                    }

                    // Check if this girder also has an open hole -> cascade straight through!
                    if nextFloor < ArenaSpec.floors - 1 && girders[nextFloor][col].isOpen {
                        monsters[idx].floor = nextFloor
                        monsters[idx].state = .falling(startFloor: startFloor, col: col, floorsFallen: updatedFloors, vy: nextVy)
                        let pan = Float((colX / ArenaSpec.width) * 2.0 - 1.0)
                        pendingSoundEvents.append(.monsterFall(floors: updatedFloors + 1, x: pan))
                    } else {
                        // Impact on girder!
                        monsters[idx].floor = nextFloor
                        monsters[idx].pos = Vec2(colX, ArenaSpec.floorY(nextFloor))
                        let pan = Float((colX / ArenaSpec.width) * 2.0 - 1.0)

                        if updatedFloors >= monsters[idx].kind.requiredFloors {
                            let pts = monsters[idx].kind.basePoints * updatedFloors
                            killedIds.insert(monsters[idx].id)
                            addPoints(pts)
                            floatingScores.append(FloatingScore(pos: monsters[idx].pos, text: "\(pts)", color: monsterColor(monsters[idx].kind)))
                            emitSparks(at: monsters[idx].pos, count: 22, color: monsterColor(monsters[idx].kind))
                            pendingSoundEvents.append(.monsterKilled(points: pts, x: pan))
                            pendingHapticEvents.append(.kill(heavy: true))
                        } else {
                            monsters[idx].state = .stunned(timer: 0.95)
                            let req = monsters[idx].kind.requiredFloors
                            floatingScores.append(FloatingScore(pos: monsters[idx].pos - Vec2(0, 14), text: "\(req) FLOORS!", color: ColorRGBA.white))
                            pendingSoundEvents.append(.monsterStunned(x: pan))
                        }
                    }
                } else {
                    monsters[idx].state = .falling(startFloor: startFloor, col: col, floorsFallen: floorsFallen, vy: nextVy)
                }

            case let .stunned(timer):
                let remaining = timer - dt
                if remaining <= 0 {
                    monsters[idx].state = .patrolling
                } else {
                    monsters[idx].state = .stunned(timer: remaining)
                }
            }
        }

        if !killedIds.isEmpty {
            monsters.removeAll(where: { killedIds.contains($0.id) })
        }
    }

    private func checkPlayerMonsterCollisions() {
        guard player.invulnTimer <= 0 else { return }
        for m in monsters {
            switch m.state {
            case .patrolling, .climbing:
                if m.pos.distance(to: player.pos) < 20.0 {
                    triggerPlayerDeath()
                    return
                }
            case .trapped, .falling, .stunned:
                // Trapped, falling, or stunned monsters do not kill the explorer
                break
            }
        }
    }

    private func triggerPlayerDeath() {
        let pan = Float((player.pos.x / ArenaSpec.width) * 2.0 - 1.0)
        pendingSoundEvents.append(.playerDeath(x: pan))
        pendingHapticEvents.append(.playerDeath)
        emitSparks(at: player.pos, count: 36, color: ColorRGBA.white)
        screenShake = 11.0
        player.action = .none
        phase = .playerHit(timer: 1.25)
    }

    private func monsterColor(_ kind: MonsterKind) -> ColorRGBA {
        switch kind {
        case .red:   return ColorRGBA(hex: 0xFF3144)
        case .green: return ColorRGBA(hex: 0x2BFF6E)
        case .blue:  return ColorRGBA(hex: 0x33D6FF)
        }
    }

    private func addPoints(_ pts: Int) {
        guard pts > 0 else { return }
        score += pts
        if score > highScore {
            highScore = score
        }
        while score >= nextExtraLifeScore {
            if lives <= MonstersScoring.maxReserveLives {
                lives += 1
            }
            nextExtraLifeScore += MonstersScoring.extraLifeInterval
            extraLifeFlashTimer = 2.3
            pendingSoundEvents.append(.extraLife)
            pendingHapticEvents.append(.extraLife)
        }
    }

    private func emitSparks(at pos: Vec2, count: Int, color: ColorRGBA) {
        for _ in 0..<count {
            let angle = Double.random(in: 0...(2.0 * .pi))
            let speed = Double.random(in: 45...210)
            sparks.append(
                SparkParticle(
                    pos: pos,
                    vel: Vec2(cos(angle) * speed, sin(angle) * speed - 35.0),
                    lifetime: Double.random(in: 0.22...0.52),
                    color: color,
                    size: Double.random(in: 2.0...3.6)
                )
            )
        }
    }

    private func updateFloatingScores(dt: Double) {
        for idx in floatingScores.indices.reversed() {
            floatingScores[idx].age += dt
            floatingScores[idx].pos.y -= 22.0 * dt
            if floatingScores[idx].isFinished {
                floatingScores.remove(at: idx)
            }
        }
    }

    private func updateSparks(dt: Double) {
        for idx in sparks.indices.reversed() {
            sparks[idx].age += dt
            if sparks[idx].isFinished {
                sparks.remove(at: idx)
                continue
            }
            sparks[idx].vel.y += 180.0 * dt
            sparks[idx].pos = sparks[idx].pos + sparks[idx].vel * dt
        }
    }
}
