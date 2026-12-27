import AppleShims
import MonstersCore

/// What the page and the tests ask of this game (see BBCGameKit/Web/Sources/Game/WebMain.swift).
extension WebGame {
    /// True while initials are being typed, when the number keys are letters of a name and not function keys.
    var isTyping: Bool { if case .highScoreEntry = scene.engine.phase { return true }; return false }

    /// 1 digs and 2 fills. Paused, they are F1 and F2 again, so that either carries on.
    var numberKeysInPlay: Int { testState(4) == 1 && !scene.engine.isPaused ? 2 : 0 }

    func testState(_ which: Int32) -> Double {
        let e = scene.engine
        let dug = e.girders.joined().reduce(0) { $0 + $1.digProgress }
        switch which {
        case 0: return Double(e.score)
        case 1: return Double(e.lives)
        case 2: return Double(e.level)
        case 3: return Double(e.monsters.count)
        case 4:
            switch e.phase {
            case .title: return 0
            case .highScoreEntry: return 2
            case .gameOver: return 3
            default: return 1
            }
        case 6: return e.isPaused ? 1 : 0
        case 8: return 0 - dug      // goes down when something is dug
        case 9: return dug          // and this when something is filled
        default: return e.player.pos.x
        }
    }

    /// 0 adds points, 1 leaves that much oxygen on the last life, 2 traps a red monster beside the miner, 3 finishes that level,
    /// 4 puts a hole with a blue monster in it above two more holes, 5 leaves the miner on a middle floor of that level, far from its one monster.
    func testSet(_ which: Int32, _ value: Int) {
        let e = scene.engine
        let col = (8..<20).first { c in (1...3).allSatisfy { e.canDig(floor: $0, col: c + 1) } && !e.hasLadderDown(floor: 3, col: c) } ?? 8
        switch which {
        case 0: e.addPointsForTesting(value)
        case 1: e.setLivesForTesting(1); e.setOxygenForTesting(max(0.1, Double(value)))
        case 2, 4:
            let floor = which == 2 ? 3 : 1
            e.setPlayerForTesting(floor: floor, col: col)
            for f in floor...3 { e.setHoleForTesting(floor: f, col: col + 1) }
            e.spawnTestMonster(kind: which == 2 ? .red : .blue, floor: floor, col: col + 1)
        case 3: e.clearForTesting(level: value)
        default:
            e.clearForTesting(level: value)
            e.spawnTestMonster(kind: .green, floor: 0, col: 28)
            e.setPlayerForTesting(floor: 3, col: col)
        }
    }
}

/// The page reports Shift and Ctrl, which this game does not use.
extension InputManager {
    func flagsChanged(_ flags: NSEvent.ModifierFlags) {}
}
