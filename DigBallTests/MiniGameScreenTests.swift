import XCTest
@testable import DigBall

final class MiniGameScreenTests: XCTestCase {
    private typealias Shade = MiniGameScreen.Shade

    /// The rule that matters most: whatever is going on, the very next frame shows that something
    /// was pressed. Otherwise an onlooker would wonder what the buttons are for.
    func testEveryPressIsSeenInTheNextFrame() {
        let situations: [(name: String, prepare: (inout MiniGame) -> Void)] = [
            ("nothing special", { _ in }),
            ("just moved", { $0.press(.left) }),
            ("at the side", { for _ in 0..<4 { $0.press(.right) } }),
            ("in the air", { $0.press(.jump) }),
            ("shielded", { $0.press(.shield) }),
            ("ball on its way", { $0.press(.ball) }),
            ("level text", { $0.enemies = [] }),
            ("blinking after a hit", { self.hit(&$0) }),
            ("game over", { game in
                for _ in 0..<3 {
                    self.play(&game, frames: 51)
                    self.hit(&game)
                }
            }),
        ]
        for rows in [56, 78, 98] {
            for (name, prepare) in situations {
                var game = MiniGame(seed: 1, height: Double(rows))
                play(&game, frames: 20)
                prepare(&game)
                play(&game, frames: 4)  // no finger is faster than that
                for _ in 0..<5 {
                    var other = game
                    play(&other, frames: 1)
                    let without = MiniGameScreen(other, columns: 131, rows: rows).pixels
                    for action in MiniGame.Action.allCases {
                        var pressed = game
                        pressed.press(action)
                        play(&pressed, frames: 1)
                        let with = MiniGameScreen(pressed, columns: 131, rows: rows).pixels
                        let changed = with.indices.reduce(0) { with[$1] == without[$1] ? $0 : $0 + 1 }
                        let expected = action == .left || action == .right ? 60 : 15
                        XCTAssertGreaterThanOrEqual(changed, expected, "\(action), \(name), \(rows) rows")
                    }
                    play(&game, frames: 5)
                }
            }
        }
    }

    func testRunsCoverThePictureExactly() {
        let screen = MiniGameScreen(.scene(height: 98), columns: 131, rows: 98)
        var pixels = [Shade](repeating: .black, count: 131 * 98)
        var runs = 0
        screen.forEachRun { shade, column, row, length in
            XCTAssertNotEqual(shade, .black)
            for i in 0..<length {
                XCTAssertEqual(pixels[row * 131 + column + i], .black, "covered twice")
                pixels[row * 131 + column + i] = shade
            }
            runs += 1
        }
        XCTAssertEqual(pixels, screen.pixels)
        XCTAssertLessThan(runs, 800, "cheap to draw")
    }

    func testScoreIsLegible() {
        var game = MiniGame(seed: 1, height: 98)
        game.score = 123_789
        XCTAssertEqual(drawing(of: game, columns: 7..<30, rows: 5..<10), """
            .#..###.###.###.###.###
            ##....#...#...#.#.#.#.#
            .#..###.###..#..###.###
            .#..#.....#..#..#.#...#
            ###.###.###..#..###.###
            """)
        game.score = 40_560
        XCTAssertEqual(drawing(of: game, columns: 7..<30, rows: 5..<10), """
            ###.#.#.###.###.###.###
            #.#.#.#.#.#.#...#...#.#
            #.#.###.#.#.###.###.#.#
            #.#...#.#.#...#.#.#.#.#
            ###...#.###.###.###.###
            """)
        // One heart per life, at the right edge.
        XCTAssertEqual(drawing(of: game, columns: 98..<124, rows: 5..<10), """
            ........#.#....#.#....#.#.
            .......#####..#####..#####
            .......#####..#####..#####
            ........###....###....###.
            .........#......#......#..
            """)
        hit(&game)
        game.advance(by: MiniGame.step)
        XCTAssertEqual(drawing(of: game, columns: 98..<124, rows: 6..<7), "..............#####..#####")
    }

    func testLevelTextIsShownInBigLetters() {
        var game = MiniGame(seed: 1, height: 98)
        XCTAssertFalse(hasBigText(game))
        game.enemies = []
        game.advance(by: MiniGame.step)
        XCTAssertGreaterThan(game.banner, 0)
        XCTAssertTrue(hasBigText(game))
        for _ in 0..<60 { game.advance(by: 1.0 / 30) }
        XCTAssertFalse(hasBigText(game))
    }

    func testNothingShinesThroughTheScores() {
        let game = MiniGame(seed: 1, height: 98)
        var crowded = game
        for x in stride(from: -65.0, to: 66, by: 1) {
            for y in 85...110 { crowded.sparks.append(MiniGame.Spark(x: x, y: Double(y), dx: 0, dy: 0, life: 1)) }
        }
        let score = MiniGameScreen(game, columns: 131, rows: 98).pixels.prefix(131 * 11)
        XCTAssertEqual(MiniGameScreen(crowded, columns: 131, rows: 98).pixels.prefix(131 * 11), score)
    }

    /// The whole ship, wings and all, wherever it can get to, on the narrowest screen there is.
    func testTheShipIsAlwaysCompletelyVisible() {
        for x in [-48.0, 0, 48] {
            for y in [MiniGame.Ship.restingY, 40] {
                var game = MiniGame(seed: 1, height: 98)
                game.enemies = []
                game.ship.x = x
                game.ship.y = y
                let screen = MiniGameScreen(game, columns: 116, rows: 98)
                let ship = Int(98 - 1 - y)
                let middle = 116 / 2 + Int(x)
                XCTAssertEqual(screen.pixels[(ship + 3) * 116 + middle - 5], .white, "left wing at \(x), \(y)")
                XCTAssertEqual(screen.pixels[(ship + 3) * 116 + middle + 5], .white, "right wing at \(x), \(y)")
                XCTAssertEqual(screen.pixels[(ship - 4) * 116 + middle], .white, "nose at \(x), \(y)")
                XCTAssertEqual(screen.pixels[(ship + 6) * 116 + middle], .white, "flame at \(x), \(y)")
            }
        }
    }

    func testAnySizeCanBeDrawn() {
        for columns in [-1, 0, 1, 60, 131, 250] {
            for rows in [-1, 0, 1, 30, 98, 160] {
                let screen = MiniGameScreen(.scene(height: Double(rows)), columns: columns, rows: rows)
                XCTAssertEqual(screen.pixels.count, max(columns, 0) * max(rows, 0))
                screen.forEachRun { _, column, row, length in
                    XCTAssertTrue(column >= 0 && column + length <= columns && row >= 0 && row < rows)
                }
            }
        }
    }

    // MARK: Pixel grid

    /// All widths the game can have on an iPhone (that of the screen - 48, also with Display Zoom),
    /// each with the heights from the largest text to all the room it wants.
    func testBigPixelsAreSharpAndFillTheView() {
        let sizes: [(width: Double, lowest: Double)] = [
            (272, 112), (327, 175), (342, 240), (345, 240), (354, 250),
            (366, 260), (372, 260), (380, 270), (382, 270), (392, 280),
        ]
        for scale: Double in [2, 3] {
            for (width, lowest) in sizes {
                for height in stride(from: lowest, through: width * 0.75, by: 1 / scale) {
                    let grid = PixelGrid(width: width, height: height, displayScale: scale)
                    let context = "\(width) x \(height) @\(scale)"
                    for value in [grid.unit, grid.x, grid.y] {
                        XCTAssertEqual(value * scale, (value * scale).rounded(), accuracy: 1e-6, context)
                    }
                    XCTAssertTrue((116...144).contains(grid.columns), "\(grid.columns) columns, " + context)
                    XCTAssertLessThan(Double(grid.columns) + 12, MiniGame.circumference, "nobody sees the seam")
                    XCTAssertTrue((56...104).contains(grid.rows), "\(grid.rows) rows, " + context)
                    XCTAssertLessThanOrEqual(grid.x, 0, context)
                    XCTAssertGreaterThanOrEqual(grid.x + Double(grid.columns) * grid.unit, width - 1e-6, context)
                    XCTAssertLessThanOrEqual(grid.y, 0, context)
                    let bottom = grid.y + Double(grid.rows) * grid.unit
                    XCTAssertEqual(bottom, height, accuracy: 1e-6, "lowest row, " + context)
                }
            }
        }
    }

    /// Decoration must never be able to bring the app down.
    func testNoSizeIsTooStrange() {
        for size: Double in [0, -5, 0.1, 1e300, .infinity, -.infinity, .nan] {
            for scale: Double in [0, 2, .infinity, .nan] {
                let grid = PixelGrid(width: size, height: size, displayScale: scale)
                XCTAssertTrue((0...8000).contains(grid.columns), "\(size) @\(scale)")
                XCTAssertTrue((0...8000).contains(grid.rows), "\(size) @\(scale)")
                XCTAssertTrue(grid.unit.isFinite && grid.unit > 0 && grid.x.isFinite && grid.y.isFinite)
            }
        }
        XCTAssertEqual(PixelGrid(width: .nan, height: .nan, displayScale: .nan).columns, 0)
    }

    // MARK: Helpers

    private func play(_ game: inout MiniGame, frames: Int) {
        for _ in 0..<frames { game.advance(by: 1.0 / 30) }
    }

    /// Takes effect with the next step.
    private func hit(_ game: inout MiniGame) {
        let ship = game.ship
        game.enemies.append(MiniGame.Enemy(column: 3, row: 3, x: ship.x, y: ship.y, strength: 1, isDiving: true))
    }

    /// As text: `#` white, `+` light, `-` dark, `.` black.
    private func drawing(of game: MiniGame, columns: Range<Int>, rows: Range<Int>) -> String {
        let screen = MiniGameScreen(game, columns: 131, rows: 98)
        return rows.map { row in
            columns.map { column in [".", "-", "+", "#"][Int(screen.pixels[row * 131 + column].rawValue)] }.joined()
        }.joined(separator: "\n")
    }

    /// Whether the place of the level text is full of strokes that are two pixels wide.
    private func hasBigText(_ game: MiniGame) -> Bool {
        let art = drawing(of: game, columns: 30..<100, rows: 56..<66)
        return art.components(separatedBy: "##").count > 80
    }
}

@MainActor
final class MiniGameModelTests: XCTestCase {
    func testTheGameStartsOnceTheSizeIsKnown() {
        let model = MiniGameModel()
        _ = model.screen(at: 100, columns: 0, rows: 0)  // the layout may take more than one try
        _ = model.screen(at: 100, columns: 131, rows: 58)
        let few = model.game.enemies.count
        _ = model.screen(at: 100, columns: 131, rows: 98)
        XCTAssertGreaterThan(model.game.enemies.count, few)
        XCTAssertEqual(model.game.height, 98)
        XCTAssertEqual(model.game.steps, 0)

        // From then on a new size is no reason to start again.
        _ = model.screen(at: 101, columns: 131, rows: 98)
        let game = model.game
        _ = model.screen(at: 101, columns: 131, rows: 90)
        XCTAssertEqual(model.game.height, 90)
        XCTAssertEqual(model.game.enemies, game.enemies)
    }

    func testAPressShowsInTheNextFrameAndOnlyThere() {
        let model = MiniGameModel()
        let first = model.screen(at: 0, columns: 131, rows: 98)
        XCTAssertEqual(model.screen(at: 0, columns: 131, rows: 98), first, "asked twice for one moment")
        var frames = 0.0
        for (cue, direction) in [(Cue.left, -1.0), (.right, 1)] {
            let x = model.game.ship.x
            model.press(cue)
            XCTAssertEqual(model.game.ship.x, x)
            frames += 1
            _ = model.screen(at: frames / 30, columns: 131, rows: 98)
            XCTAssertGreaterThan((model.game.ship.x - x) * direction, MiniGame.lane / 2)
            for _ in 0..<20 {
                frames += 1
                _ = model.screen(at: frames / 30, columns: 131, rows: 98)
            }
        }
    }

    func testBreaksAndClockChangesDoNotMatter() {
        let model = MiniGameModel()
        _ = model.screen(at: 1000, columns: 131, rows: 98)
        _ = model.screen(at: 1000 + 1.0 / 30, columns: 131, rows: 98)
        XCTAssertEqual(model.game.steps, 2)
        _ = model.screen(at: 9000, columns: 131, rows: 98)  // back from the background
        XCTAssertLessThanOrEqual(model.game.steps, 9)
        let steps = model.game.steps
        _ = model.screen(at: 5, columns: 131, rows: 98)  // the clock was put back
        XCTAssertEqual(model.game.steps, steps)
        _ = model.screen(at: 5 + 1.0 / 30, columns: 131, rows: 98)
        XCTAssertGreaterThan(model.game.steps, steps)
    }

    /// Screenshots have to be the same every time, and show the game in action.
    func testAStillPictureStaysAsItIs() {
        let model = MiniGameModel(isStill: true)
        _ = model.screen(at: 0, columns: 0, rows: 0)
        let picture = model.screen(at: 0, columns: 131, rows: 98)
        for time in [0, 0.03, 5, 1e6] { XCTAssertEqual(model.screen(at: time, columns: 131, rows: 98), picture) }
        XCTAssertEqual(MiniGameModel(isStill: true).screen(at: 7, columns: 131, rows: 98), picture)
        XCTAssertGreaterThan(model.game.score, 0)
        XCTAssertGreaterThan(model.game.enemies.count, 8)
        XCTAssertTrue(model.game.shots.contains { $0.isBall })
    }

    func testEachGameIsDifferent() {
        let pictures = (0..<3).map { _ in MiniGameModel().screen(at: 0, columns: 131, rows: 98).pixels }
        XCTAssertFalse(pictures[0] == pictures[1] && pictures[1] == pictures[2])
    }
}
