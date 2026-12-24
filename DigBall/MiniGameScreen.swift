/// One picture of a `MiniGame`, the way an old handheld would show it: big square pixels in four
/// shades from black to white. There is no way to put a colour in here. Pure Swift, so the
/// pictures can be tested; `MiniGameView` only copies the pixels to the screen.
struct MiniGameScreen: Equatable {
    enum Shade: UInt8, CaseIterable { case black, dark, light, white }

    let columns: Int
    let rows: Int
    /// Row by row from the top left.
    private(set) var pixels: [Shade]

    init(_ game: MiniGame, columns: Int, rows: Int) {
        self.columns = max(columns, 0)
        self.rows = max(rows, 0)
        pixels = Array(repeating: .black, count: self.columns * self.rows)

        drawStars(game)
        // Behind everything that moves: a press has to be seen during a banner, too.
        if game.banner > 0 { drawBanner(game.isOver ? "GAME OVER" : "LEVEL \(game.level)") }
        for spark in game.sparks {
            dot(column(spark.x), row(spark.y), spark.life > 0.3 ? .white : spark.life > 0.15 ? .light : .dark)
        }
        for enemy in game.enemies { drawEnemy(enemy, isEven: game.steps / 20 % 2 == 0) }
        for shot in game.shots { drawShot(shot) }
        for ring in game.rings {
            circle(ring.x, ring.y, radius: ring.radius, ring.radius < ring.limit * 0.6 ? .white : .light)
        }
        if !game.isOver { drawShip(game) }
        drawScores(game)
    }

    /// Goes through all pixels that are not black, in stretches of one shade within a row.
    func forEachRun(_ body: (_ shade: Shade, _ column: Int, _ row: Int, _ length: Int) -> Void) {
        for row in 0..<rows {
            var column = 0
            while column < columns {
                let shade = pixels[row * columns + column]
                let start = column
                repeat { column += 1 } while column < columns && pixels[row * columns + column] == shade
                if shade != .black { body(shade, start, row, column - start) }
            }
        }
    }

    // MARK: Things

    private mutating func drawStars(_ game: MiniGame) {
        for star in game.stars {
            let isNear = star.depth > 0.5
            // At full thrust they turn into streaks.
            for length in 0..<(game.ship.thrust > 0 ? (isNear ? 7 : 4) : 1) {
                dot(column(star.x), row(star.y) - length, isNear ? .light : .dark)
            }
        }
    }

    private mutating func drawEnemy(_ enemy: MiniGame.Enemy, isEven: Bool) {
        let sprite: Sprite
        switch enemy.row {
        case 0: sprite = enemy.strength > 1 ? .captain : .hurtCaptain
        case 1: sprite = isEven ? .moth1 : .moth2
        default: sprite = isEven ? .bug1 : .bug2
        }
        draw(sprite, column(enemy.x), row(enemy.y))
    }

    private mutating func drawShot(_ shot: MiniGame.Shot) {
        let x = column(shot.x)
        let y = row(shot.y)
        if shot.isBall {
            draw(.ball, x, y)
            for (distance, shade) in [(5, Shade.light), (7, .light), (9, .dark), (12, .dark)] {
                dot(x, y + distance, shade)
            }
        } else {
            for length in 0..<3 { dot(x, y + length, .white) }
        }
    }

    private mutating func drawShip(_ game: MiniGame) {
        let ship = game.ship
        let x = column(ship.x)
        let y = row(ship.y)
        // Blinks after a hit, but never disappears.
        let shade: Shade? = ship.recovery > 0 && game.steps / 4 % 2 != 0 ? .dark : nil

        let isBoosting = ship.thrust > 0
        let flame = (isBoosting ? 9 : 2) + game.steps / 3 % 2  // flickers
        for length in 0..<flame {
            let width = length < (isBoosting ? 5 : 1) ? 1 : 0
            for side in -width...width { dot(x + side, y + 5 + length, length < 4 ? .white : .light) }
        }
        if abs(ship.slide) < 2 {
            draw(.ship, x, y, all: shade)
        } else {
            let sprite: Sprite = ship.slide < 0 ? .shipToTheLeft : .shipToTheRight
            draw(sprite, column(ship.x - ship.slide * 0.8), y, all: .dark)  // after-image
            draw(sprite, x, y, all: shade)
        }
        // The bubble flickers when it is about to go.
        if ship.shield > 0.5 || (ship.shield > 0 && game.steps / 5 % 2 == 0) {
            circle(ship.x, ship.y, radius: 9, .light)
        }
    }

    private mutating func drawScores(_ game: MiniGame) {
        let left = 7
        for row in 0..<11 {  // nothing shines through
            for column in 0..<columns { dot(column, row, .black) }
        }
        text(Self.digits(game.score), left, 5, .white)
        for life in 0..<game.lives { draw(.heart, columns - left - 3 - life * 7, 7) }
        let best = "HI " + Self.digits(game.best)
        text(best, (columns - Self.width(of: best)) / 2, 5, .light)
    }

    private mutating func drawBanner(_ string: String) {
        let size = 2
        let width = Self.width(of: string, size: size)
        let x = (columns - width) / 2
        let y = rows * 5 / 8 - 5  // below the enemies, above the ship
        for row in y - 4..<y + 5 * size + 4 {
            for column in x - 5..<x + width + 5 { dot(column, row, .black) }
        }
        text(string, x, y, .white, size: size)
    }

    // MARK: Pixels

    private func column(_ x: Double) -> Int { columns / 2 + Int(x.rounded()) }
    private func row(_ y: Double) -> Int { rows - 1 - Int(y.rounded()) }

    private mutating func dot(_ column: Int, _ row: Int, _ shade: Shade) {
        guard column >= 0, column < columns, row >= 0, row < rows else { return }
        pixels[row * columns + column] = shade
    }

    /// Centred on the given pixel, in its own shades or all in one.
    private mutating func draw(_ sprite: Sprite, _ column: Int, _ row: Int, all shade: Shade? = nil) {
        for pixel in sprite.pixels { dot(column + pixel.dx, row + pixel.dy, shade ?? pixel.shade) }
    }

    private mutating func circle(_ x: Double, _ y: Double, radius: Double, _ shade: Shade) {
        let centre = (column(x), row(y))
        var dx = Int(radius.rounded())
        var dy = 0
        var error = 1 - dx  // midpoint algorithm: one eighth, mirrored
        while dx >= dy {
            for (a, b) in [(dx, dy), (dy, dx)] {
                dot(centre.0 + a, centre.1 + b, shade)
                dot(centre.0 - a, centre.1 + b, shade)
                dot(centre.0 + a, centre.1 - b, shade)
                dot(centre.0 - a, centre.1 - b, shade)
            }
            dy += 1
            if error < 0 {
                error += 2 * dy + 1
            } else {
                dx -= 1
                error += 2 * (dy - dx) + 1
            }
        }
    }

    // MARK: Text

    /// From the top left.
    private mutating func text(_ string: String, _ x: Int, _ y: Int, _ shade: Shade, size: Int = 1) {
        for (index, character) in string.enumerated() {
            guard let glyph = Self.font[character] else { continue }
            for (row, bits) in glyph.enumerated() {
                for column in 0..<3 where bits & (4 >> column) != 0 {
                    for i in 0..<size * size {
                        dot(x + (index * 4 + column) * size + i % size, y + row * size + i / size, shade)
                    }
                }
            }
        }
    }

    private static func width(of string: String, size: Int = 1) -> Int { (string.count * 4 - 1) * size }

    private static func digits(_ number: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(0, 6 - digits.count)) + digits
    }

    /// 3 x 5 pixels, one number per row. Only what is needed.
    private static let font: [Character: [Int]] = [
        "0": [7, 5, 5, 5, 7], "1": [2, 6, 2, 2, 7], "2": [7, 1, 7, 4, 7], "3": [7, 1, 7, 1, 7],
        "4": [5, 5, 7, 1, 1], "5": [7, 4, 7, 1, 7], "6": [7, 4, 7, 5, 7], "7": [7, 1, 2, 2, 2],
        "8": [7, 5, 7, 5, 7], "9": [7, 5, 7, 1, 7],
        "A": [2, 5, 7, 5, 5], "E": [7, 4, 6, 4, 7], "G": [7, 4, 5, 5, 7], "H": [5, 5, 7, 5, 5],
        "I": [7, 2, 2, 2, 7], "L": [4, 4, 4, 4, 7], "M": [5, 7, 7, 5, 5], "O": [7, 5, 5, 5, 7],
        "R": [6, 5, 6, 5, 5], "V": [5, 5, 5, 5, 2],
    ]
}

/// How the big pixels fit into a view: about 128 of them side by side, each a whole number of
/// device pixels wide, so that every edge is sharp.
struct PixelGrid: Equatable {
    let columns: Int
    let rows: Int
    /// Width of a big pixel, in points.
    let unit: Double
    /// The top left corner, in points. A little outside, because the pixels at the edges are cut
    /// off rather than leaving a gap; all but the lowest row, where the ship is.
    let x: Double
    let y: Double

    init(width: Double, height: Double, displayScale: Double) {
        // In device pixels. Within limits, as the numbers below could not be converted to Int if
        // a layout ever came up with something infinite. In this order NaN becomes the limit.
        let scale = min(4, max(1, displayScale))
        let width = min(2000, max(0, width)) * scale
        let height = min(2000, max(0, height)) * scale
        let unit = max((width / 128).rounded(), 1)
        columns = Int((width / unit).rounded(.up))
        rows = Int((height / unit).rounded(.up))
        x = ((width - Double(columns) * unit) / 2).rounded() / scale
        y = (height - Double(rows) * unit).rounded() / scale
        self.unit = unit / scale
    }
}

/// Pixels around a centre, from a drawing: `#` white, `+` light, `-` dark, `o` black, `.` nothing.
private struct Sprite {
    let pixels: [(dx: Int, dy: Int, shade: MiniGameScreen.Shade)]

    init(_ drawing: String) {
        let lines = drawing.split(separator: "\n")
        let shades: [Character: MiniGameScreen.Shade] = ["#": .white, "+": .light, "-": .dark, "o": .black]
        pixels = lines.enumerated().flatMap { y, line in
            line.enumerated().compactMap { x, character in
                shades[character].map { (x - line.count / 2, y - lines.count / 2, $0) }
            }
        }
    }

    static let ship = Sprite("""
        .....#.....
        .....#.....
        ....###....
        ....#o#....
        #...#+#...#
        #..#####..#
        #+#######+#
        ###########
        ##..###..##
        """)
    static let shipToTheLeft = Sprite("""
        ....#......
        ....#......
        ...###.....
        ...o##.....
        #..+##...#.
        #.#####..#.
        #+######+#.
        ##########.
        ##.###..##.
        """)
    static let shipToTheRight = Sprite("""
        ......#....
        ......#....
        .....###...
        .....##o...
        .#...##+..#
        .#..#####.#
        .#+######+#
        .##########
        .##..###.##
        """)
    static let captain = Sprite("""
        ....+++....
        ..+++++++..
        .++o+++o++.
        +++++++++++
        .++..+..++.
        .+.......+.
        """)
    static let hurtCaptain = Sprite("""
        ....###....
        ..###.###..
        .##o###o##.
        ####..#####
        .##..#..##.
        .#.......#.
        """)
    static let moth1 = Sprite("""
        ##.......##
        ###.....###
        .###.#.###.
        ..#######..
        ...#o#o#...
        ....###....
        """)
    static let moth2 = Sprite("""
        .....#.....
        ..#######..
        .###o#o###.
        ###.###.###
        ##...#...##
        #.........#
        """)
    static let bug1 = Sprite("""
        #.......#
        ##.###.##
        .#######.
        .#oo#oo#.
        .#######.
        #.#...#.#
        """)
    static let bug2 = Sprite("""
        .........
        #..###..#
        #########
        .#oo#oo#.
        .#######.
        .#.#.#.#.
        """)
    static let ball = Sprite("""
        ..###..
        .#####.
        #######
        #######
        #######
        .#####.
        ..###..
        """)
    static let heart = Sprite("""
        .#.#.
        #####
        #####
        .###.
        ..#..
        """)
}
