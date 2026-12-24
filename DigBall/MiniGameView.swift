import SwiftUI

/// Keeps the game from one frame to the next. It publishes nothing, on purpose: neither a press
/// nor a frame may make SwiftUI go through the buttons again.
@MainActor
final class MiniGameModel {
    /// For UI tests: one picture from the middle of a game. They wait for the app to come to
    /// rest before every tap, which a running game never does.
    let isStill: Bool
    private(set) var game = MiniGame(seed: 0, height: 0)
    private var lastFrame: Double?

    init(isStill: Bool = false) { self.isStill = isStill }

    /// On the press path, after the sound: a few numbers change, the next frame shows them.
    func press(_ cue: Cue) { game.press(.init(cue)) }

    /// Moves the game on to the given moment (in seconds, on any clock) and draws it. Asking
    /// twice for the same moment does no harm.
    func screen(at time: Double, columns: Int, rows: Int) -> MiniGameScreen {
        let height = Double(rows)
        if game.height != height {
            if isStill {
                game = .scene(height: height)
            } else if game.steps == 0 {  // only now is it known how many enemies there is room for
                game = MiniGame(seed: .random(in: 0 ... .max), height: height)
            } else {
                game.height = height
            }
        }
        if let lastFrame, !isStill { game.advance(by: time - lastFrame) }
        lastFrame = time
        return MiniGameScreen(game, columns: columns, rows: rows)
    }
}

/// The game on the upper half of the screen. Only decoration: it takes no touches, and it is
/// drawn as cheaply as possible, because the main thread also has to deliver the presses.
struct MiniGameView: View {
    let model: MiniGameModel

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let grid = PixelGrid(
                width: proxy.size.width, height: proxy.size.height, displayScale: displayScale
            )
            // 30 frames a second are plenty for pixels of this size. Stands still, and costs
            // nothing, whenever the app is not in front.
            TimelineView(
                .animation(minimumInterval: 1.0 / 30, paused: model.isStill || scenePhase != .active)
            ) { timeline in
                let screen = model.screen(
                    at: timeline.date.timeIntervalSinceReferenceDate, columns: grid.columns, rows: grid.rows
                )
                Canvas(opaque: true) { context, size in
                    draw(screen, on: grid, in: context, size: size)
                }
            }
        }
        // Framed like the buttons below.
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.30), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("小游戏")
        .accessibilityIdentifier("mini.game")
    }

    /// One path per shade instead of a thousand little squares.
    private func draw(_ screen: MiniGameScreen, on grid: PixelGrid, in context: GraphicsContext, size: CGSize) {
        typealias Shade = MiniGameScreen.Shade
        var paths = [Path](repeating: Path(), count: Shade.allCases.count)
        paths[0].addRect(CGRect(origin: .zero, size: size))  // black
        screen.forEachRun { shade, column, row, length in
            paths[Int(shade.rawValue)].addRect(CGRect(
                x: grid.x + Double(column) * grid.unit, y: grid.y + Double(row) * grid.unit,
                width: Double(length) * grid.unit, height: grid.unit
            ))
        }
        for shade in Shade.allCases {
            let brightness = Double(shade.rawValue) / Double(Shade.white.rawValue)
            context.fill(paths[Int(shade.rawValue)], with: .color(Color(white: brightness)))
        }
    }
}
