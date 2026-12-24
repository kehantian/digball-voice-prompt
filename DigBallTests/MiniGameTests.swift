import XCTest
@testable import DigBall

final class MiniGameTests: XCTestCase {
    private typealias Action = MiniGame.Action
    private let frame = 1.0 / 30

    // MARK: Input

    func testEveryCueHasAnActionOfItsOwn() {
        XCTAssertEqual(Cue.allCases.map { Action($0) }, [.left, .right, .jump, .shield, .ball])
        XCTAssertEqual(Cue.allCases.count, Action.allCases.count)
    }

    func testLeftAndRightMoveTheShipByOneLane() {
        for (action, direction) in [(Action.left, -1.0), (.right, 1)] {
            var game = makeGame()
            game.press(action)
            game.advance(by: frame)
            XCTAssertGreaterThan(game.ship.x * direction, MiniGame.lane / 2, "half of the way in the next frame")
            play(&game, for: 0.5)
            XCTAssertEqual(game.ship.x, direction * MiniGame.lane, accuracy: 0.001)
            XCTAssertEqual(game.ship.slide, 0)
            XCTAssertEqual(game.ship.y, MiniGame.Ship.restingY)
        }
    }

    func testPressesInQuickSuccessionAllCount() {
        var game = makeGame()
        for action in [Action.right, .right, .left, .right] { game.press(action) }
        play(&game, for: 0.6)
        XCTAssertEqual(game.ship.x, 2 * MiniGame.lane, accuracy: 0.001)
    }

    /// Whoever presses "left" ten times in a row must not end up at a wall.
    func testTheWorldScrollsWhereOtherGamesHaveAWall() {
        for (action, direction) in [(Action.left, -1.0), (.right, 1)] {
            var game = makeGame()
            for _ in 0..<2 {
                game.press(action)
                play(&game, for: 0.3)
            }
            XCTAssertEqual(game.ship.x, direction * MiniGame.reach, accuracy: 0.001)

            game.enemies.append(diver(x: -20 * direction, y: 90))  // holds no place in the formation
            var idle = game
            game.press(action)
            game.advance(by: frame)
            XCTAssertGreaterThan(game.ship.x * direction, MiniGame.reach + 4, "still moves at once")
            idle.advance(by: frame)
            play(&game, for: 0.5)
            play(&idle, for: 0.5)

            // The ship is back, and everything else has moved the other way, distant stars less.
            XCTAssertEqual(game.ship.x, direction * MiniGame.reach, accuracy: 0.1)
            for (star, before) in zip(game.stars, idle.stars) {
                let way = MiniGame.wrapped(star.x - before.x)
                XCTAssertEqual(way, -direction * MiniGame.lane * star.depth, accuracy: 0.1)
            }
            var enemies = 0
            for enemy in game.enemies {
                guard let before = idle.enemies.first(where: {
                    isSamePlace($0, enemy) && $0.isDiving == enemy.isDiving
                }) else { continue }
                let way = MiniGame.wrapped(enemy.x - before.x)
                // The formation comes to the ship on top of that.
                XCTAssertEqual(way, -direction * MiniGame.lane, accuracy: enemy.isDiving ? 0.1 : 6)
                enemies += 1
            }
            XCTAssertGreaterThan(enemies, 15)
            XCTAssertTrue(game.enemies.contains { $0.isDiving })
        }
    }

    func testTheShipStaysOnTheScreenHoweverFastThePressesCome() {
        for action in [Action.left, .right] {
            var game = makeGame()
            for _ in 0..<150 {
                game.press(action)
                game.advance(by: frame)
                XCTAssertLessThanOrEqual(abs(game.ship.x), 48)  // the narrowest screen shows 58 on each side
            }
        }
    }

    func testJumpLeapsUpComesDownAndFiresASalvo() {
        var game = makeGame()
        game.press(.jump)
        XCTAssertEqual(game.shots.count, 3)
        XCTAssertEqual(game.shots.map { $0.dx }.sorted(), [-40, 0, 40])
        XCTAssertGreaterThan(game.ship.thrust, 0)
        game.advance(by: frame)
        XCTAssertGreaterThan(game.ship.y, MiniGame.Ship.restingY + 4)
        play(&game, for: 0.17)
        XCTAssertGreaterThan(game.ship.y, MiniGame.Ship.restingY + 15)
        play(&game, for: 0.4)
        XCTAssertEqual(game.ship.y, MiniGame.Ship.restingY)
        XCTAssertEqual(game.ship.thrust, 0)
        XCTAssertEqual(game.ship.x, 0)
    }

    func testJumpsInTheAirGoHigherButNeverIntoTheEnemies() {
        for height in [56.0, 78, 98] {
            var game = makeGame(height: height)
            let lowest = game.enemies.map { $0.y }.min() ?? 0
            var highest = 0.0
            for i in 0..<90 {
                if i % 5 == 0 { game.press(.jump) }
                game.advance(by: frame)
                highest = max(highest, game.ship.y)
            }
            XCTAssertLessThanOrEqual(highest, lowest - 8, "height \(height)")
            XCTAssertGreaterThan(highest, MiniGame.Ship.restingY + (height > 90 ? 30 : 11), "height \(height)")
        }
    }

    func testShieldSweepsAwayWhatIsNear() {
        var game = makeGame()
        let far = game.enemies.filter { $0.row < 2 }
        let near = [diver(x: 20, y: 20), diver(x: -25, y: 12)]
        game.enemies += near
        game.press(.shield)
        XCTAssertEqual(game.rings.count, 1)
        play(&game, for: 0.45)
        XCTAssertFalse(game.enemies.contains { $0.isDiving })
        XCTAssertEqual(game.enemies.filter { $0.row < 2 }.count, far.count)
        XCTAssertGreaterThanOrEqual(game.score, near.reduce(0) { $0 + $1.points })
        XCTAssertTrue(game.rings.isEmpty)
    }

    func testShieldProtectsForAMoment() {
        var game = makeGame()
        game.press(.shield)
        play(&game, for: 0.5)  // the ring is gone, the shield still there
        crash(&game)
        XCTAssertEqual(game.lives, 3)
        XCTAssertFalse(game.enemies.contains { $0.isDiving }, "the enemy has had it")
        play(&game, for: 1.5)
        crash(&game)
        XCTAssertEqual(game.lives, 2)
    }

    func testBallBurstsAmongTheEnemies() {
        var game = makeGame()
        let before = game.enemies.count
        game.press(.ball)
        XCTAssertEqual(game.shots.filter { $0.isBall }.count, 1)
        play(&game, for: 0.3)
        XCTAssertEqual(game.enemies.count, before, "still on its way")
        play(&game, for: 0.3)
        XCTAssertLessThanOrEqual(game.enemies.count, before - 5)
        XCTAssertFalse(game.shots.contains { $0.isBall })
        play(&game, for: 0.2)
        XCTAssertTrue(game.rings.isEmpty)
    }

    func testBallThatHitsNothingLeavesTheScreen() {
        var game = makeGame()
        game.enemies.removeAll { abs($0.x) < 40 }
        game.press(.ball)
        play(&game, for: 1)
        XCTAssertFalse(game.shots.contains { $0.isBall })
    }

    // MARK: Hits and scores

    func testPointsAndStrengthDependOnTheRow() {
        for (row, points, hits) in [(0, 150, 3), (1, 100, 1), (2, 50, 1), (3, 50, 1)] {
            var game = makeGame()
            guard let target = game.enemies.first(where: { $0.row == row }) else { return XCTFail("row \(row)") }
            for hit in 1...hits {
                XCTAssertTrue(game.enemies.contains { isSamePlace($0, target) }, "row \(row), hit \(hit)")
                XCTAssertEqual(game.score, 0)
                game.shots = [MiniGame.Shot(x: target.x, y: target.y)]
                game.advance(by: MiniGame.step)
                XCTAssertTrue(game.shots.isEmpty, "a shot hits only once")
            }
            XCTAssertFalse(game.enemies.contains { isSamePlace($0, target) }, "row \(row)")
            XCTAssertEqual(game.score, points)
            XCTAssertFalse(game.sparks.isEmpty)
        }
    }

    func testBestFollowsTheScoreAndTheCounterRollsOver() {
        var game = makeGame()
        XCTAssertEqual(game.best, 5000)
        game.score = 5000
        destroyOne(&game)
        XCTAssertGreaterThan(game.score, 5000)
        XCTAssertEqual(game.best, game.score)
        game.score = 999_990
        destroyOne(&game)
        XCTAssertLessThan(game.score, 1000)
    }

    func testTheShipFiresByItself() {
        var game = makeGame()
        play(&game, for: 5)
        XCTAssertGreaterThan(game.score, 0)
    }

    func testAShotFollowsEveryMoveAtOnce() {
        var game = makeGame()
        play(&game, for: 0.5)  // has just fired, the next one is due in about a second
        game.shots = []
        game.press(.right)
        play(&game, for: 0.15)
        XCTAssertEqual(game.shots.count, 1)
        XCTAssertEqual(game.shots.first?.x ?? 0, MiniGame.lane, accuracy: 3, "from the new lane")
    }

    func testACollisionCostsOneLifeAndThenNothingForAMoment() {
        var game = makeGame()
        crash(&game)
        XCTAssertEqual(game.lives, 2)
        XCTAssertGreaterThan(game.ship.recovery, 1)
        play(&game, for: 1)
        crash(&game)
        XCTAssertEqual(game.lives, 2, "has not recovered yet")
        play(&game, for: 1)
        crash(&game)
        XCTAssertEqual(game.lives, 1)
        XCTAssertFalse(game.isOver)
    }

    func testOnlyADivingEnemyHitsTheShip() {
        var game = makeGame()
        game.enemies.append(MiniGame.Enemy(column: 0, row: 3, x: 0, y: MiniGame.Ship.restingY, strength: 1))
        play(&game, for: 1)
        XCTAssertEqual(game.lives, 3)
        XCTAssertTrue(game.enemies.contains { $0.column == 0 && $0.row == 3 && $0.y > 40 }, "flies to its place")
    }

    // MARK: Scenes

    func testGameOverIsOverAfterAMoment() {
        var game = gameOver()
        let best = game.best
        XCTAssertGreaterThan(best, 5000)
        XCTAssertGreaterThan(game.banner, 1)
        play(&game, for: 1.5)
        XCTAssertTrue(game.isOver)
        play(&game, for: 0.2)
        assertNewGame(game, best: best)
    }

    func testEveryPressEndsAGameOverAndIsCarriedOut() {
        for action in Action.allCases {
            var game = gameOver()
            let best = game.best
            game.press(action)
            assertNewGame(game, best: best)
            game.advance(by: frame)
            let ship = game.ship
            switch action {
            case .left: XCTAssertLessThan(ship.x, -5)
            case .right: XCTAssertGreaterThan(ship.x, 5)
            case .jump: XCTAssertGreaterThan(ship.y, MiniGame.Ship.restingY + 4)
            case .shield: XCTAssertEqual(game.rings.count, 1)
            case .ball: XCTAssertTrue(game.shots.contains { $0.isBall })
            }
        }
    }

    func testTheNextLevelBeginsBeforeTheScreenIsEmpty() {
        var game = makeGame()
        crash(&game)
        game.enemies.removeLast(game.enemies.count - MiniGame.fewEnemies - 1)
        game.advance(by: MiniGame.step)
        XCTAssertEqual(game.level, 1)

        game.enemies.removeLast()
        let left = game.enemies
        game.advance(by: MiniGame.step)
        XCTAssertEqual(game.level, 2)
        XCTAssertEqual(game.lives, 3, "a life back")
        XCTAssertGreaterThan(game.banner, 1)
        XCTAssertGreaterThan(game.enemies.count, 10)
        for enemy in game.enemies where !left.contains(where: { isSamePlace($0, enemy) }) {
            XCTAssertGreaterThan(enemy.y, game.height, "comes from above")
        }
        play(&game, for: 1.5)
        XCTAssertEqual(game.banner, 0)
        XCTAssertEqual(game.level, 2)
        XCTAssertTrue(game.enemies.allSatisfy { $0.y < game.height })
    }

    func testEveryFormationFitsOnEveryScreen() {
        for height in stride(from: 50.0, through: 110, by: 4) {
            var game = makeGame(height: height)
            for level in 1...6 {
                let context = "height \(height), level \(level)"
                XCTAssertEqual(game.level, level, context)
                XCTAssertGreaterThan(game.enemies.count, MiniGame.fewEnemies, context)
                XCTAssertEqual(Set(game.enemies.map { $0.row * 7 + $0.column }).count, game.enemies.count, context)
                play(&game, for: 1)
                for enemy in game.enemies where !enemy.isDiving {
                    XCTAssertLessThanOrEqual(enemy.y, height - 17, "below the scores, " + context)
                    XCTAssertGreaterThan(enemy.y, MiniGame.Ship.restingY + 12, "above the ship, " + context)
                }
                game.enemies = []
                game.advance(by: MiniGame.step)
            }
        }
    }

    func testANewHeightOnlyMovesTheEnemies() {
        var game = makeGame(height: 98)
        play(&game, for: 0.1)
        let count = game.enemies.count
        game.height = 78
        play(&game, for: 0.4)  // no shot has got anywhere yet
        XCTAssertEqual(game.enemies.count, count)
        XCTAssertEqual(game.enemies.map { $0.y }.max() ?? 0, 78 - 17, accuracy: 0.001)
        XCTAssertEqual(game.level, 1)
    }

    /// Enemies in a dive go past a ship that keeps still, and come back from above.
    func testDiversPassByAndComeBack() {
        var game = makeGame()
        var divers = 0, returned = 0
        for _ in 0..<(30 * 30) {
            let before = game.enemies
            game.advance(by: frame)
            for enemy in game.enemies {
                guard let old = before.first(where: { isSamePlace($0, enemy) }) else { continue }
                if enemy.isDiving && !old.isDiving {
                    divers += 1
                    XCTAssertGreaterThanOrEqual(abs(enemy.x - game.ship.x), MiniGame.lane - 1)
                }
                if !enemy.isDiving && old.isDiving && enemy.y > game.height { returned += 1 }
            }
        }
        XCTAssertGreaterThan(divers, 5)
        XCTAssertGreaterThan(returned, 3)
        XCTAssertEqual(game.lives, 3)
    }

    // MARK: Time

    func testNoTimeNoChange() {
        let game = busyGame()
        for seconds: Double in [0, -1, -.infinity, .nan] {
            var other = game
            other.advance(by: seconds)
            XCTAssertEqual(other, game, "\(seconds) s")
        }
    }

    /// Back from the background the game goes on where it was, instead of rushing through
    /// everything that has been missed.
    func testABreakIsNotCaughtUpWith() {
        var expected = busyGame()
        expected.advance(by: MiniGame.longestFrame)
        for seconds: Double in [0.5, 3600, 1e9, .infinity] {
            var game = busyGame()
            game.advance(by: seconds)
            XCTAssertEqual(game, expected, "\(seconds) s")
        }
        XCTAssertLessThanOrEqual(expected.steps - busyGame().steps, 7)
    }

    func testTheFrameRateMakesNoDifference() {
        func picture(framesPerSecond: Int) -> MiniGameScreen {
            var game = makeGame()
            for tenth in 0..<80 {
                if tenth % 4 == 0 { game.press(Action.allCases[tenth / 4 % 5]) }
                for _ in 0..<framesPerSecond / 10 { game.advance(by: 1 / Double(framesPerSecond)) }
            }
            XCTAssertEqual(game.steps, 480)
            return MiniGameScreen(game, columns: 131, rows: 98)
        }
        let expected = picture(framesPerSecond: 30)
        XCTAssertEqual(picture(framesPerSecond: 60), expected)
        XCTAssertEqual(picture(framesPerSecond: 120), expected)
    }

    /// Real frames are a little early or late. Uneven steps would be seen as stuttering.
    func testJitterDoesNotMakeItStumble() {
        var game = makeGame()
        for i in 0..<600 {
            let before = game.steps
            game.advance(by: frame + (i % 2 == 0 ? 0.003 : -0.003))
            XCTAssertEqual(game.steps - before, 2)
        }
    }

    func testSameSeedAndPressesSameGame() {
        XCTAssertEqual(busyGame(seed: 5), busyGame(seed: 5))
        XCTAssertNotEqual(busyGame(seed: 5), busyGame(seed: 6))
        XCTAssertEqual(MiniGame.scene(height: 98), MiniGame.scene(height: 98))
    }

    // MARK: Minutes of it

    func testItPlaysOnWithoutAnyPress() {
        for seed: UInt64 in 1...4 {
            var game = makeGame(seed: seed, height: [56, 78, 98, 98][Int(seed) - 1])
            var score = 0, sinceScore = 0.0
            var level = 1, sinceLevel = 0.0
            for _ in 0..<(120 * 30) {
                game.advance(by: frame)
                sinceScore = game.score == score ? sinceScore + frame : 0
                sinceLevel = game.level == level ? sinceLevel + frame : 0
                (score, level) = (game.score, game.level)
                XCTAssertLessThan(sinceScore, 12, "seed \(seed)")
                XCTAssertLessThan(sinceLevel, 45, "seed \(seed)")
            }
            XCTAssertEqual(game.lives, 3, "a ship that keeps still is safe, seed \(seed)")
            XCTAssertEqual(game.ship.x, 0)
        }
    }

    /// Whatever is pressed, an onlooker sees a game in full swing.
    func testThereIsAlwaysSomethingToHit() {
        let styles: [(name: String, actions: [Action])] = [
            ("everything", Action.allCases), ("sideways", [.left, .right]),
            ("only left", [.left]), ("only up", [.jump]),
        ]
        for (name, actions) in styles {
            var game = makeGame(seed: 3)
            var dice = Dice(state: 4)
            var visible = 0, empty = 0.0, longestEmpty = 0.0
            let frames = 90 * 30
            for _ in 0..<frames {
                if Int.random(in: 0..<20, using: &dice) == 0, let action = actions.randomElement(using: &dice) {
                    game.press(action)
                }
                game.advance(by: frame)
                let count = game.enemies.filter { abs($0.x) < 58 && $0.y < game.height - 11 }.count
                visible += count
                empty = count == 0 ? empty + frame : 0
                longestEmpty = max(longestEmpty, empty)
            }
            XCTAssertGreaterThan(Double(visible) / Double(frames), 5, name)
            XCTAssertLessThan(longestEmpty, 2.5, name)
        }
    }

    /// Random presses, frame times and screen heights: it never gets stuck, grows without limit
    /// or loses anything outside the world.
    func testRandomGamesStaySane() {
        for seed: UInt64 in 1...25 {
            var dice = Dice(state: seed)
            var game = makeGame(seed: seed)
            var over = 0.0
            for i in 0..<1200 {
                if Int.random(in: 0..<4, using: &dice) == 0, let action = Action.allCases.randomElement(using: &dice) {
                    game.press(action)
                }
                if Int.random(in: 0..<200, using: &dice) == 0 {
                    game.height = .random(in: 50...110, using: &dice)
                    game.advance(by: frame)
                }
                let seconds = [frame, frame, frame / 2, frame / 4, 0.07, 5].randomElement(using: &dice) ?? frame
                game.advance(by: seconds)
                over = game.isOver ? over + min(seconds, MiniGame.longestFrame) : 0
                if let trouble = problem(with: game) ?? (over > 1.8 ? "stuck in a game over" : nil) {
                    return XCTFail("\(trouble) (seed \(seed), frame \(i))")
                }
            }
        }
    }

    // MARK: Helpers

    private func makeGame(seed: UInt64 = 1, height: Double = 98) -> MiniGame { MiniGame(seed: seed, height: height) }

    private func play(_ game: inout MiniGame, for seconds: Double) {
        for _ in 0..<Int((seconds / frame).rounded()) { game.advance(by: frame) }
    }

    /// Something of everything in flight.
    private func busyGame(seed: UInt64 = 2) -> MiniGame {
        var game = makeGame(seed: seed)
        for action in Action.allCases + [.shield, .jump] {
            game.press(action)
            play(&game, for: 0.4)
        }
        game.press(.ball)
        play(&game, for: 0.1)
        return game
    }

    private func diver(x: Double, y: Double) -> MiniGame.Enemy {
        MiniGame.Enemy(column: 3, row: 3, x: x, y: y, strength: 1, isDiving: true)
    }

    private func crash(_ game: inout MiniGame) {
        game.enemies.append(diver(x: game.ship.x, y: game.ship.y))
        game.advance(by: MiniGame.step)
    }

    private func destroyOne(_ game: inout MiniGame) {
        guard let target = game.enemies.first(where: { $0.row > 0 && !$0.isDiving }) else {
            return XCTFail("none left")
        }
        game.shots = [MiniGame.Shot(x: target.x, y: target.y)]
        game.advance(by: MiniGame.step)
    }

    private func gameOver() -> MiniGame {
        var game = makeGame()
        game.score = 6000
        for _ in 0..<3 {
            play(&game, for: 1.7)
            crash(&game)
        }
        XCTAssertTrue(game.isOver)
        return game
    }

    private func assertNewGame(_ game: MiniGame, best: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(game.isOver, file: file, line: line)
        XCTAssertEqual(game.lives, 3, file: file, line: line)
        XCTAssertEqual(game.score, 0, file: file, line: line)
        XCTAssertEqual(game.level, 1, file: file, line: line)
        XCTAssertEqual(game.banner, 0, file: file, line: line)
        XCTAssertEqual(game.best, best, "is kept", file: file, line: line)
        XCTAssertGreaterThan(game.enemies.count, 10, file: file, line: line)
    }

    private func isSamePlace(_ a: MiniGame.Enemy, _ b: MiniGame.Enemy) -> Bool {
        a.column == b.column && a.row == b.row
    }

    private func problem(with game: MiniGame) -> String? {
        let ship = game.ship
        let enemies = game.enemies
        func isOutside(_ x: Double) -> Bool { abs(x) > MiniGame.circumference / 2 }

        if abs(ship.x) > 48 { return "ship at \(ship.x)" }
        if ship.y < MiniGame.Ship.restingY || ship.y > game.height - 25 { return "ship at height \(ship.y)" }
        if enemies.count <= MiniGame.fewEnemies && !game.isOver { return "\(enemies.count) enemies" }
        if Set(enemies.map { $0.row * 7 + $0.column }).count != enemies.count { return "two in one place" }
        if enemies.contains(where: { isOutside($0.x) || $0.y < -6 || $0.y > 200 }) { return "lost enemy" }
        if enemies.contains(where: { $0.strength < 1 }) { return "enemy that should be gone" }
        if game.shots.contains(where: { isOutside($0.x) || $0.y > 115 }) { return "lost shot" }
        if game.stars.contains(where: { isOutside($0.x) || $0.y < 0 || $0.y > MiniGame.sky }) { return "lost star" }
        if game.sparks.contains(where: { $0.life <= 0 }) { return "spark that does not go out" }
        if game.shots.count > 60 { return "\(game.shots.count) shots" }
        if game.sparks.count > MiniGame.mostSparks { return "\(game.sparks.count) sparks" }
        if game.rings.count > 70 { return "\(game.rings.count) rings" }
        if !(0...MiniGame.mostLives).contains(game.lives) { return "\(game.lives) lives" }
        if !(0..<1_000_000).contains(game.score) || game.best < 5000 { return "score \(game.score)" }
        if !(0...1.6).contains(game.banner) || (game.isOver && game.banner == 0) { return "banner \(game.banner)" }
        return nil
    }
}
