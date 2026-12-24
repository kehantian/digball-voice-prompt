/// A small black-and-white space shooter, as a pure value: no UI, no clock, no sound. The same
/// seed, presses and time steps always give the same game. `MiniGameScreen` draws it.
///
/// It is there so that the phone looks like a game being played. The presses are cues for
/// somebody else and have nothing to do with what happens in here. Hence the rules:
/// - every press does something visible at once, whatever the game is up to;
/// - no press looks wrong: there is no wall to get stuck at, and only an enemy in a dive can
///   hit the ship;
/// - it plays on without any press, and a "game over" is over after a moment.
///
/// One unit is one (big) pixel. x = 0 is the middle of the screen, y = 0 its bottom edge.
struct MiniGame: Equatable {
    /// What a button does; `init(_ cue:)` says which one.
    enum Action: CaseIterable {
        case left, right
        /// Leaps up on a long flame and fires a salvo.
        case jump
        /// A ring spreads from the ship, sweeps away what is near and leaves a shield behind.
        case shield
        /// Fires a big white ball that bursts among the enemies.
        case ball
    }

    struct Ship: Equatable {
        static let restingY = 9.0

        var x = 0.0
        var y = Ship.restingY
        /// The way it still has to go sideways, negative to the left.
        var slide = 0.0
        /// Speed upwards, per second.
        var climb = 0.0
        // Seconds left.
        var thrust = 0.0
        var shield = 0.0
        /// After a hit: blinks and cannot be hit again.
        var recovery = 0.0
    }

    struct Enemy: Equatable {
        /// Its place in the formation. The rows look different, and the top one is tougher.
        let column: Int
        let row: Int
        var x: Double
        var y: Double
        var strength: Int
        var isDiving = false

        var points: Int { row == 0 ? 150 : row == 1 ? 100 : 50 }
    }

    struct Shot: Equatable {
        var x: Double
        var y: Double
        var dx = 0.0  // per second
        var isBall = false
    }

    /// Grows up to its limit and destroys every enemy it reaches.
    struct Ring: Equatable {
        var x: Double
        var y: Double
        var radius = 3.0
        let limit: Double
    }

    struct Spark: Equatable {
        var x: Double
        var y: Double
        let dx: Double
        let dy: Double
        var life: Double  // seconds left
    }

    struct Star: Equatable {
        var x: Double
        var y: Double
        /// 1 moves with the enemies, less is farther away.
        let depth: Double
    }

    /// The world is a ring: what leaves on one side comes back on the other. It is wider than
    /// any screen, so nobody sees that happen.
    static let circumference = 160.0
    /// One press sideways. The enemies fly just as far apart, so there is always one to aim at.
    static let lane = 16.0
    /// How far the ship gets from the middle. Beyond, the world scrolls instead.
    static let reach = 32.0
    static let mostLives = 3
    /// So few are not worth waiting for: the next level begins, the screen never gets empty.
    static let fewEnemies = 3
    static let mostSparks = 120
    static let sky = 128.0  // height of the star field, more than any screen

    /// Time passes in steps of this length, however often the screen is drawn.
    static let step = 1.0 / 60
    /// After a break (Control Center, the background) the game goes on where it was.
    static let longestFrame = 0.1

    /// Seven columns, from the top; a low screen only has room for the first rows.
    private static let formations = [
        [".#####.", "#######", "#######", ".##.##."],
        ["##...##", "###.###", ".#####.", "..###.."],
        ["#.#.#.#", "#######", ".#####.", "#.#.#.#"],
        ["..###..", ".#####.", "#######", "##...##"],
        ["#######", "#..#..#", "#######", "..#.#.."],
    ]

    /// Rows of pixels on the screen. Follows the layout, so it may change at any time.
    var height: Double

    // Open for the tests, which set up scenes of their own.
    var ship = Ship()
    var enemies: [Enemy] = []
    var shots: [Shot] = []
    var rings: [Ring] = []
    var sparks: [Spark] = []
    var score = 0

    private(set) var stars: [Star] = []
    private(set) var best = 5000
    private(set) var lives = MiniGame.mostLives
    private(set) var level = 1
    /// Seconds for which "LEVEL n" stays on the screen or, without a life left, "GAME OVER".
    private(set) var banner = 0.0
    /// Steps since the start: the beat of every animation.
    private(set) var steps = 0

    private var formationX = 0.0
    private var formationSize = 0
    private var reload = 0.4
    private var nextDive = 2.5
    /// Time that does not make a whole step yet. It starts with half a step, so that the jitter
    /// of real frames cannot turn two steps per frame into one here and three there.
    private var unspent = MiniGame.step / 2
    private var dice: Dice

    var isOver: Bool { lives == 0 }

    init(seed: UInt64, height: Double) {
        self.height = height
        dice = Dice(state: seed)
        for index in 0..<28 {
            stars.append(Star(
                x: .random(in: -Self.circumference / 2..<Self.circumference / 2, using: &dice),
                y: .random(in: 0..<Self.sky, using: &dice),
                depth: index % 3 == 0 ? 0.6 : 0.3
            ))
        }
        lineUp(above: 0)  // in the middle of things from the first frame on
    }

    /// A moment from the middle of a game, always the same one: for screenshots.
    static func scene(height: Double) -> MiniGame {
        var game = MiniGame(seed: 1, height: height)
        for (action, steps) in [(Action.left, 40), (.right, 40), (.right, 45), (.jump, 50), (.ball, 22)] {
            game.press(action)
            for _ in 0..<steps { game.tick() }
        }
        return game
    }

    // MARK: Input

    /// On the press path, so nothing but a few numbers.
    mutating func press(_ action: Action) {
        if isOver { restart() }  // no press is lost on a "game over"
        switch action {
        case .left: slide(by: -Self.lane)
        case .right: slide(by: Self.lane)
        case .jump:
            ship.climb = 180  // in the air too: every press gives it a new push
            ship.thrust = 0.3
            for dx in [-40.0, 0, 40] { shoot(Shot(x: ship.x, y: ship.y + 6, dx: dx)) }
        case .shield:
            ship.shield = 1.8
            rings.append(Ring(x: ship.x, y: ship.y, limit: 46))
            if rings.count > 8 { rings.removeFirst() }
        case .ball:
            shoot(Shot(x: ship.x, y: ship.y + 9, isBall: true))
        }
    }

    private mutating func slide(by way: Double) {
        ship.slide += way
        reload = min(reload, 0.12)  // fires as soon as it gets there
        for _ in 0..<4 {  // exhaust on the other side
            spark(x: ship.x, y: ship.y, dx: -way * .random(in: 1...3, using: &dice), dy: 12)
        }
    }

    private mutating func shoot(_ shot: Shot) {
        shots.append(shot)
        if shots.count > 60 { shots.removeFirst() }  // nobody can press that fast
    }

    // MARK: Time

    mutating func advance(by seconds: Double) {
        guard seconds > 0 else { return }  // NaN does not get past this either
        unspent += min(seconds, Self.longestFrame)
        while unspent >= Self.step {
            unspent -= Self.step
            tick()
        }
    }

    private mutating func tick() {
        steps += 1
        moveShip()
        moveStars()
        moveEnemies()
        moveShots()
        moveRings()
        moveSparks()
        crash()
        changeScene()
    }

    private mutating func moveShip() {
        // Half of the way within the first frame: a press has to be seen at once.
        let move = abs(ship.slide) < 0.5 ? ship.slide : min(max(ship.slide * 0.35, -5), 5)
        ship.slide -= move
        ship.x += move

        ship.y += ship.climb * Self.step
        ship.climb -= 900 * Self.step
        if ship.y <= Ship.restingY { (ship.y, ship.climb) = (Ship.restingY, 0) }
        // Not into the enemies.
        let ceiling = max(home(column: 0, row: formationRows - 1).y - 8, Ship.restingY)
        if ship.y > ceiling { (ship.y, ship.climb) = (ceiling, min(ship.climb, 0)) }

        ship.thrust = max(0, ship.thrust - Self.step)
        ship.shield = max(0, ship.shield - Self.step)
        ship.recovery = max(0, ship.recovery - Self.step)

        // Where other games have a wall, this one scrolls.
        let beyond = ship.x - min(max(ship.x, -Self.reach), Self.reach)
        if beyond != 0 { scroll(by: beyond * 0.25) }
    }

    private mutating func scroll(by way: Double) {
        ship.x -= way
        formationX = Self.wrapped(formationX - way)
        for i in enemies.indices { enemies[i].x = Self.wrapped(enemies[i].x - way) }
        for i in shots.indices { shots[i].x = Self.wrapped(shots[i].x - way) }
        for i in rings.indices { rings[i].x = Self.wrapped(rings[i].x - way) }
        for i in sparks.indices { sparks[i].x = Self.wrapped(sparks[i].x - way) }
        for i in stars.indices { stars[i].x = Self.wrapped(stars[i].x - way * stars[i].depth) }
    }

    private mutating func moveStars() {
        let speed = ship.thrust > 0 ? 6.0 : 1
        for i in stars.indices {
            stars[i].y -= (2 + 20 * stars[i].depth) * speed * Self.step
            if stars[i].y < 0 { stars[i].y += Self.sky }
        }
    }

    private mutating func moveEnemies() {
        // They come to the ship, the faster the fewer are left. So there is something to hit
        // whatever is pressed, and every wave comes to an end.
        var nearest = Double.infinity
        for enemy in enemies where !enemy.isDiving {
            let distance = Self.wrapped(enemy.x - ship.x)
            if abs(distance) < abs(nearest) { nearest = distance }
        }
        if abs(nearest) > 4, nearest.isFinite {
            let gone = 1 - Double(enemies.count) / Double(formationSize)
            let way = (8 + 24 * gone) * Self.step
            formationX = Self.wrapped(formationX + (nearest > 0 ? -way : way))
        }

        for i in enemies.indices {
            if enemies[i].isDiving {
                enemies[i].x = Self.wrapped(enemies[i].x + (steps / 24 % 2 == 0 ? 0.3 : -0.3))
                enemies[i].y -= 0.7
                if enemies[i].y < -5 {  // missed: back to the others, from above
                    enemies[i].isDiving = false
                    enemies[i].y = height + 6
                }
            } else {
                let goal = home(column: enemies[i].column, row: enemies[i].row)
                let dx = Self.wrapped(goal.x - enemies[i].x)
                enemies[i].x = Self.wrapped(enemies[i].x + min(max(dx, -2), 2))
                enemies[i].y += min(max(goal.y - enemies[i].y, -1.5), 1.5)
            }
        }

        nextDive -= Self.step
        guard nextDive <= 0, banner == 0 else { return }
        nextDive = .random(in: 1.5...3, using: &dice)
        // Close by, but never right onto the ship, not even in a zigzag: without a press it is safe.
        let divers = enemies.indices.filter {
            !enemies[$0].isDiving && (Self.lane...50).contains(abs(enemies[$0].x - ship.x))
        }
        if let diver = divers.randomElement(using: &dice) { enemies[diver].isDiving = true }
    }

    private mutating func moveShots() {
        reload -= Self.step
        if reload <= 0, !isOver {
            reload = 1
            shoot(Shot(x: ship.x, y: ship.y + 6))
        }
        for i in shots.indices.reversed() {
            let shot = shots[i]
            if let target = enemies.firstIndex(where: { abs($0.x - shot.x) < 7 && abs($0.y - shot.y) < 5 }) {
                shots.remove(at: i)
                if shot.isBall {
                    rings.append(Ring(x: shot.x, y: shot.y, limit: 22))
                    scatter(14, x: shot.x, y: shot.y, speed: 80)
                } else {
                    hit(target)
                }
            } else if shot.y > height - 10 {  // where the scores are
                shots.remove(at: i)
            } else {
                shots[i].x = Self.wrapped(shot.x + shot.dx * Self.step)
                shots[i].y += (shot.isBall ? 100 : 150) * Self.step
            }
        }
    }

    private mutating func moveRings() {
        for i in rings.indices.reversed() {
            rings[i].radius += 110 * Self.step
            let ring = rings[i]
            for j in enemies.indices.reversed() {
                let dx = enemies[j].x - ring.x
                let dy = enemies[j].y - ring.y
                if dx * dx + dy * dy < ring.radius * ring.radius { destroy(j) }
            }
            if ring.radius >= ring.limit { rings.remove(at: i) }
        }
    }

    private mutating func moveSparks() {
        for i in sparks.indices {
            sparks[i].x += sparks[i].dx * Self.step
            sparks[i].y += sparks[i].dy * Self.step
            sparks[i].life -= Self.step
        }
        sparks.removeAll { $0.life <= 0 }
    }

    /// Only a diving enemy comes down far enough to run into the ship.
    private mutating func crash() {
        guard !isOver, let index = enemies.firstIndex(where: {
            $0.isDiving && abs($0.x - ship.x) < 8 && abs($0.y - ship.y) < 7
        }) else { return }
        destroy(index)
        guard ship.shield == 0, ship.recovery == 0 else { return }
        lives -= 1
        ship.recovery = 1.6
        scatter(18, x: ship.x, y: ship.y, speed: 70)
        if isOver { banner = 1.6 }
    }

    // MARK: Hits

    private mutating func hit(_ index: Int) {
        enemies[index].strength -= 1
        if enemies[index].strength > 0 {
            scatter(3, x: enemies[index].x, y: enemies[index].y, speed: 40)
        } else {
            destroy(index)
        }
    }

    private mutating func destroy(_ index: Int) {
        let enemy = enemies.remove(at: index)
        score = (score + enemy.points) % 1_000_000  // rolls over, like the real ones
        best = max(best, score)
        scatter(9, x: enemy.x, y: enemy.y, speed: 45)
    }

    private mutating func scatter(_ count: Int, x: Double, y: Double, speed: Double) {
        for _ in 0..<count {
            spark(
                x: x, y: y,
                dx: .random(in: -speed...speed, using: &dice), dy: .random(in: -speed...speed, using: &dice)
            )
        }
    }

    private mutating func spark(x: Double, y: Double, dx: Double, dy: Double) {
        sparks.append(Spark(x: x, y: y, dx: dx, dy: dy, life: .random(in: 0.2...0.5, using: &dice)))
        if sparks.count > Self.mostSparks { sparks.removeFirst() }
    }

    // MARK: Scenes

    /// From the last life to the next game, or from the last enemy to the next level.
    private mutating func changeScene() {
        banner = max(0, banner - Self.step)
        if isOver {
            if banner == 0 { restart() }
        } else if enemies.count <= Self.fewEnemies {
            level += 1
            lives = min(lives + 1, Self.mostLives)
            banner = 1.4
            lineUp(above: 60)
        }
    }

    private mutating func restart() {
        score = 0
        lives = Self.mostLives
        level = 1
        banner = 0
        ship.recovery = 1
        enemies = []
        lineUp(above: 60)
    }

    /// Fills the free places of the level's formation with new enemies, which have yet to fly
    /// down to them by the given way.
    private mutating func lineUp(above way: Double) {
        let formation = Self.formations[(level - 1) % Self.formations.count]
        formationX = 0
        for (row, line) in formation.prefix(formationRows).enumerated() {
            for (column, place) in line.enumerated() where place == "#" {
                if enemies.contains(where: { $0.column == column && $0.row == row }) { continue }
                let goal = home(column: column, row: row)
                enemies.append(Enemy(
                    column: column, row: row, x: goal.x, y: goal.y + way, strength: row == 0 ? 3 : 1
                ))
            }
        }
        formationSize = enemies.count
    }

    /// As many as leave the ship enough room.
    private var formationRows: Int { min(max(Int((height - 35) / 10), 2), 4) }

    /// Where an enemy belongs right now: the formation sways while it drifts.
    private func home(column: Int, row: Int) -> (x: Double, y: Double) {
        let sway = Double(abs(steps % 200 - 100)) / 10 - 5
        return (
            Self.wrapped(formationX + sway + Double(column - 3) * Self.lane),
            height - 17 - Double(row) * 10
        )
    }

    /// The same place on the ring, as seen from the middle of the screen; also the shortest way
    /// from one place to another.
    static func wrapped(_ x: Double) -> Double {
        let half = circumference / 2
        if x >= -half && x < half { return x }
        let rest = (x + half).truncatingRemainder(dividingBy: circumference)
        return (rest < 0 ? rest + circumference : rest) - half
    }
}

extension MiniGame.Action {
    init(_ cue: Cue) {
        switch cue {
        case .left: self = .left
        case .right: self = .right
        case .justRight: self = .jump
        case .noBall: self = .shield
        case .whiteBall: self = .ball
        }
    }
}

/// SplitMix64: small, and repeatable, which the system's generator is not.
struct Dice: RandomNumberGenerator, Equatable {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
