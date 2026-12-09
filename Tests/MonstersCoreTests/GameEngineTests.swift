import XCTest
@testable import MonstersCore

final class GameEngineTests: XCTestCase {

    private func makeTempStore() -> (HighScoreStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MonstersTests-\(UUID().uuidString)", isDirectory: true)
        return (HighScoreStore(fileURL: dir.appendingPathComponent("highscores.json")), dir)
    }

    func testDiggingOpensHoleBlocksLadderJunctionsAndFillingClosesHole() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        // Layout 1 ladders[0] has col 3; col 4 on floor 0 is diggable
        XCTAssertFalse(engine.canDig(floor: 0, col: 3))
        XCTAssertTrue(engine.canDig(floor: 0, col: 4))
        // Bottom bedrock floor 5 cannot be dug
        XCTAssertFalse(engine.canDig(floor: 5, col: 4))

        // Stand at col 4 facing right (+1) -> digs tile in front (col 5), not under boots (col 4)
        engine.spawnTestMonster(kind: .red, floor: 3, col: 10, dirX: 1, speed: 0)
        engine.setPlayerForTesting(floor: 0, col: 4, facing: 1)

        // Dig until open (four shovelfuls, ~0.55s)
        for _ in 0..<45 {
            engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        }
        XCTAssertFalse(engine.girders[0][4].isOpen)
        XCTAssertTrue(engine.girders[0][5].isOpen)

        // Fill until closed
        for _ in 0..<45 {
            engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        }
        XCTAssertEqual(engine.girders[0][5].digProgress, 0.0)
    }

    func testHoleDeepensOneStagePerShovelfulAtFixedWidthAndFillingReversesIt() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 3, col: 10, dirX: 1, speed: 0)
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)

        // The first shovelful lands on the first frame of the dig.
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        XCTAssertEqual(engine.girders[0][7].depth, 1)
        XCTAssertTrue(engine.drainSoundEvents().contains(.digTick(x: Float((ArenaSpec.colCenterX(7) / ArenaSpec.width) * 2.0 - 1.0))))

        // Then each shovelful (one per digStrokeTime) takes it a stage deeper; neighbouring tiles are never touched.
        var depths: [Int] = [1]
        for _ in 1..<GirderTile.depthStages {
            let frames = Int((GameEngine.digStrokeTime * 60).rounded(.up))
            for _ in 0..<frames { engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true)) }
            depths.append(engine.girders[0][7].depth)
            XCTAssertEqual(engine.girders[0][6].digProgress, 0.0)
            XCTAssertEqual(engine.girders[0][8].digProgress, 0.0)
        }
        XCTAssertEqual(depths, Array(1...GirderTile.depthStages))
        XCTAssertTrue(engine.girders[0][7].isOpen)

        // A part-dug hole is not deep enough to trap a monster.
        engine.setHoleForTesting(floor: 0, col: 12, progress: 0.75)
        let redId = engine.spawnTestMonster(kind: .red, floor: 0, col: 11, dirX: 1, speed: 120.0)
        for _ in 0..<30 { engine.update(dt: 1.0 / 60.0) }
        if let m = engine.monsters.first(where: { $0.id == redId }), case .trapped = m.state {
            XCTFail("A monster fell into a hole that was only three-quarters dug")
        }

        // Filling takes it back up a stage per shovelful, the first one at once.
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        XCTAssertEqual(engine.girders[0][7].depth, GirderTile.depthStages - 1)
        XCTAssertFalse(engine.girders[0][7].isOpen)
        let fillFrames = Int((GameEngine.fillStrokeTime * 60).rounded(.up))
        for _ in 0..<fillFrames { engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true)) }
        XCTAssertEqual(engine.girders[0][7].depth, GirderTile.depthStages - 2)
    }

    func testDigFallsBackToTheOtherSideWhenTheTileInFrontIsALadderJunction() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 3, col: 10, dirX: 1, speed: 0)
        // Layout 1: col 13 on floor 0 is the top of a ladder. Facing it from col 12 digs col 11 instead.
        XCTAssertFalse(engine.canDig(floor: 0, col: 13))
        engine.setPlayerForTesting(floor: 0, col: 12, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        XCTAssertEqual(engine.girders[0][11].depth, 1)
        XCTAssertEqual(engine.girders[0][13].digProgress, 0.0)
        XCTAssertEqual(engine.player.facing, -1)
    }

    func testPressingDigWithNothingToDigPlaysARefusalClunkOncePerPress() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 0, col: 1, dirX: 1, speed: 0)
        // The bottom floor is solid.
        engine.setPlayerForTesting(floor: 5, col: 10, facing: 1)
        _ = engine.drainSoundEvents()
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        XCTAssertTrue(engine.drainSoundEvents().contains(where: { if case .actionRefused = $0 { return true }; return false }))
        XCTAssertFalse(engine.sparks.isEmpty)
        // Holding the key does not repeat the clunk; a fresh press of fill or smart action does.
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        XCTAssertFalse(engine.drainSoundEvents().contains(where: { if case .actionRefused = $0 { return true }; return false }))
        engine.update(dt: 1.0 / 60.0, input: PlayerInput())
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(smartActionHeld: true))
        XCTAssertTrue(engine.drainSoundEvents().contains(where: { if case .actionRefused = $0 { return true }; return false }))
        XCTAssertEqual(engine.girders[5][11].digProgress, 0.0)
    }

    func testEveryLayoutReachesEveryFloorOnTheWideField() {
        for (i, template) in LevelConfig.ladderTemplates.enumerated() {
            XCTAssertEqual(template.count, ArenaSpec.floors - 1, "layout \(i + 1)")
            for gap in template {
                XCTAssertGreaterThanOrEqual(gap.count, 2, "layout \(i + 1)")
                XCTAssertTrue(gap.allSatisfy { (0..<ArenaSpec.cols).contains($0) }, "layout \(i + 1)")
                let sorted = gap.sorted()
                XCTAssertTrue(zip(sorted, sorted.dropFirst()).allSatisfy { $1 - $0 >= 3 }, "layout \(i + 1)")
            }
        }
        // The field is landscape and the girders span it.
        XCTAssertGreaterThan(ArenaSpec.width, ArenaSpec.height)
        XCTAssertGreaterThanOrEqual(ArenaSpec.marginX, 0)
    }

    func testDiggingOpensTileInFrontOfShovelNotUnderFeet() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 3, col: 10, dirX: 1, speed: 0)

        // Facing right at col 6 -> opens col 7, leaves col 6 intact
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        for _ in 0..<45 {
            engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        }
        XCTAssertTrue(engine.girders[0][7].isOpen)
        XCTAssertEqual(engine.girders[0][6].digProgress, 0.0)

        // Facing left at col 12 -> opens col 11, leaves col 12 intact
        engine.setPlayerForTesting(floor: 0, col: 12, facing: -1)
        for _ in 0..<45 {
            engine.update(dt: 1.0 / 60.0, input: PlayerInput(digHeld: true))
        }
        XCTAssertTrue(engine.girders[0][11].isOpen)
        XCTAssertEqual(engine.girders[0][12].digProgress, 0.0)
    }

    func testSmartActionDigsHoleToOpenStaysOpenWhileHeldAndFillsOnNextPress() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 3, col: 10, dirX: 1, speed: 0)
        engine.setPlayerForTesting(floor: 0, col: 4, facing: 1)

        // Hold Space / Left Click / Cross / A continuously -> opens col 5 in front of shovel and keeps it open while held
        for _ in 0..<60 {
            engine.update(dt: 1.0 / 60.0, input: PlayerInput(smartActionHeld: true))
        }
        XCTAssertTrue(engine.girders[0][5].isOpen)
        XCTAssertEqual(engine.girders[0][4].digProgress, 0.0)

        // Release for a frame, then hold Smart Action again -> fills the empty open hole
        engine.update(dt: 1.0 / 60.0, input: PlayerInput())
        for _ in 0..<45 {
            engine.update(dt: 1.0 / 60.0, input: PlayerInput(smartActionHeld: true))
        }
        XCTAssertEqual(engine.girders[0][5].digProgress, 0.0)

        // Holding Smart Action beside an open hole with a trapped monster drops it immediately
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)
        let redId = engine.spawnTestMonster(kind: .red, floor: 0, col: 5, dirX: 1, speed: 120.0)
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == redId }), case .trapped = m.state { break }
        }
        engine.setPlayerForTesting(floor: 0, col: 5, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(smartActionHeld: true))
        for _ in 0..<60 {
            engine.update(dt: 1.0 / 60.0)
            if !engine.monsters.contains(where: { $0.id == redId }) { break }
        }
        XCTAssertFalse(engine.monsters.contains(where: { $0.id == redId }))
        XCTAssertEqual(engine.score, 100)
    }

    func testRedMonsterTrappedAndDroppedOneFloorDiesFor100Points() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        // Keep an extra monster so level doesn't clear immediately
        engine.spawnTestMonster(kind: .red, floor: 5, col: 0, dirX: 1, speed: 0)
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)
        let redId = engine.spawnTestMonster(kind: .red, floor: 0, col: 5, dirX: 1, speed: 120.0)

        // Walk Red monster into open hole at col 6
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == redId }),
               case .trapped = m.state {
                break
            }
        }
        guard let trapped = engine.monsters.first(where: { $0.id == redId }),
              case .trapped = trapped.state else {
            XCTFail("Expected Red monster to be trapped in open hole")
            return
        }

        // Player fills the hole -> drops Red monster 1 floor to floor 1 -> killed for 100 pts!
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        XCTAssertFalse(engine.girders[0][6].isOpen)

        for _ in 0..<60 {
            engine.update(dt: 1.0 / 60.0)
            if !engine.monsters.contains(where: { $0.id == redId }) { break }
        }
        XCTAssertFalse(engine.monsters.contains(where: { $0.id == redId }))
        XCTAssertEqual(engine.score, 100)
    }

    func testGreenBossSurvivesOneFloorDropAndDiesOnTwoFloorCascade() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 2)
        engine.spawnTestMonster(kind: .red, floor: 5, col: 0, dirX: 1, speed: 0)

        // 1-floor drop: hole on floor 0 col 6 only -> lands stunned on floor 1
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)
        let greenId = engine.spawnTestMonster(kind: .green, floor: 0, col: 5, dirX: 1, speed: 120.0)
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == greenId }), case .trapped = m.state { break }
        }
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        for _ in 0..<60 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == greenId }), case .stunned = m.state { break }
        }
        guard let survived = engine.monsters.first(where: { $0.id == greenId }),
              case .stunned = survived.state else {
            XCTFail("Expected Green Boss to survive 1-floor drop in .stunned state")
            return
        }
        XCTAssertEqual(engine.score, 0)

        // 2-floor aligned cascade: holes at floor 1 col 10 AND floor 2 col 10 -> dies at floor 3 for 400 pts
        engine.setHoleForTesting(floor: 1, col: 10, progress: 1.0)
        engine.setHoleForTesting(floor: 2, col: 10, progress: 1.0)
        let green2Id = engine.spawnTestMonster(kind: .green, floor: 1, col: 9, dirX: 1, speed: 120.0)
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == green2Id }), case .trapped = m.state { break }
        }
        engine.setPlayerForTesting(floor: 1, col: 10, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        for _ in 0..<90 {
            engine.update(dt: 1.0 / 60.0)
            if !engine.monsters.contains(where: { $0.id == green2Id }) { break }
        }
        XCTAssertFalse(engine.monsters.contains(where: { $0.id == green2Id }))
        XCTAssertEqual(engine.score, 400)
    }

    func testBlueSuperBossSurvivesTwoFloorDropAndDiesOnThreeFloorCascade() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 4)
        engine.spawnTestMonster(kind: .red, floor: 5, col: 0, dirX: 1, speed: 0)

        // 2-floor drop -> survives stunned
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)
        engine.setHoleForTesting(floor: 1, col: 6, progress: 1.0)
        let blue1 = engine.spawnTestMonster(kind: .blue, floor: 0, col: 5, dirX: 1, speed: 120.0)
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == blue1 }), case .trapped = m.state { break }
        }
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        for _ in 0..<90 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == blue1 }), case .stunned = m.state { break }
        }
        XCTAssertTrue(engine.monsters.contains(where: { $0.id == blue1 }))
        XCTAssertEqual(engine.score, 0)

        // 3-floor drop (holes on floors 0, 1, 2 at col 10 -> lands floor 3) -> 300 * 3 = 900 pts
        engine.setHoleForTesting(floor: 0, col: 10, progress: 1.0)
        engine.setHoleForTesting(floor: 1, col: 10, progress: 1.0)
        engine.setHoleForTesting(floor: 2, col: 10, progress: 1.0)
        let blue2 = engine.spawnTestMonster(kind: .blue, floor: 0, col: 9, dirX: 1, speed: 120.0)
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == blue2 }), case .trapped = m.state { break }
        }
        engine.setPlayerForTesting(floor: 0, col: 10, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))
        for _ in 0..<120 {
            engine.update(dt: 1.0 / 60.0)
            if !engine.monsters.contains(where: { $0.id == blue2 }) { break }
        }
        XCTAssertFalse(engine.monsters.contains(where: { $0.id == blue2 }))
        XCTAssertEqual(engine.score, 900)
    }

    func testTrappedMonsterEscapesAndRefillsHoleAfterTimer() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)
        let redId = engine.spawnTestMonster(kind: .red, floor: 0, col: 5, dirX: 1, speed: 120.0)

        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == redId }), case .trapped = m.state { break }
        }
        // Wait ~5.5 seconds for escape
        for _ in 0..<340 {
            engine.update(dt: 1.0 / 60.0)
        }

        let escaped = engine.monsters.first(where: { $0.id == redId })!
        XCTAssertEqual(escaped.state, .patrolling)
        XCTAssertFalse(engine.girders[0][6].isOpen)
    }

    func testFallingMonsterCrushesMonsterBelowForChainBonus() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 5, col: 0, dirX: 1, speed: 0) // keep level active
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)

        let victimId = engine.spawnTestMonster(kind: .red, floor: 1, col: 6, dirX: 1, speed: 0)
        let dropperId = engine.spawnTestMonster(kind: .red, floor: 0, col: 5, dirX: 1, speed: 120.0)

        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == dropperId }), case .trapped = m.state { break }
        }
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))

        for _ in 0..<60 {
            engine.update(dt: 1.0 / 60.0)
            if !engine.monsters.contains(where: { $0.id == dropperId }) { break }
        }

        XCTAssertFalse(engine.monsters.contains(where: { $0.id == dropperId }))
        XCTAssertFalse(engine.monsters.contains(where: { $0.id == victimId }))
        // 100 (drop kill) + 200 (crush bonus) = 300
        XCTAssertEqual(engine.score, 300)
    }

    func testLevelClearAwardsOxygenBonusAndAdvancesToLevel2() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.setHoleForTesting(floor: 0, col: 6, progress: 1.0)
        let redId = engine.spawnTestMonster(kind: .red, floor: 0, col: 5, dirX: 1, speed: 120.0)
        for _ in 0..<30 {
            engine.update(dt: 1.0 / 60.0)
            if let m = engine.monsters.first(where: { $0.id == redId }), case .trapped = m.state { break }
        }
        engine.setOxygenForTesting(400)
        engine.setPlayerForTesting(floor: 0, col: 6, facing: 1)
        engine.update(dt: 1.0 / 60.0, input: PlayerInput(fillHeld: true))

        for _ in 0..<180 {
            engine.update(dt: 1.0 / 60.0)
            if engine.level == 2 { break }
        }

        XCTAssertEqual(engine.level, 2)
        XCTAssertGreaterThan(engine.score, 100)
        XCTAssertEqual(engine.monsters.count, 5)
    }

    func testOxygenZeroAndFinalLifeEndGame() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        engine.spawnTestMonster(kind: .red, floor: 0, col: 1, dirX: 1, speed: 0)
        engine.setLivesForTesting(1)
        engine.setOxygenForTesting(5)

        for _ in 0..<180 {
            engine.update(dt: 1.0 / 60.0)
            if case .gameOver = engine.phase { break }
        }
        XCTAssertEqual(engine.phase, .gameOver)
    }

    func testExtraLifeAwardedAt5000Points() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = GameEngine(highScoreStore: store)
        engine.clearForTesting(level: 1)
        XCTAssertEqual(engine.lives, 3)

        engine.addPointsForTesting(5_050)
        XCTAssertEqual(engine.lives, 4)
        XCTAssertTrue(engine.drainSoundEvents().contains(.extraLife))
    }

    func testHighScoreStorePersistsSortsAndCapsAtEight() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        store.record(initials: "AAA", score: 18_000, level: 8)
        store.record(initials: "BBB", score: 24_500, level: 10)
        store.record(initials: "LOW", score: 300, level: 1)

        XCTAssertEqual(store.entries.count, HighScoreStore.maxEntries)
        XCTAssertEqual(store.entries[0].initials, "BBB")
        XCTAssertEqual(store.entries[0].score, 24_500)

        let reloaded = HighScoreStore(fileURL: store.fileURL)
        XCTAssertEqual(reloaded.entries.count, HighScoreStore.maxEntries)
        XCTAssertEqual(reloaded.entries[0].initials, "BBB")
        XCTAssertEqual(reloaded.topScore, 24_500)
    }
}
