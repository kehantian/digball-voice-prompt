import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var player: CuePlayer
    let game: MiniGameModel
    var showsLastSpoken = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var tapCount = 0

    private let gridSpacing: CGFloat = 14
    private let margin: CGFloat = 24
    private let maxWidth: CGFloat = 420

    var body: some View {
        GeometryReader { proxy in
            // Lower only on a small iPhone with Display Zoom, for the sake of the game.
            let buttonHeight: CGFloat = proxy.size.height < 600 ? 100 : 112
            let width = min(proxy.size.width - 2 * margin, maxWidth)

            VStack(spacing: 0) {
                AudioStatusBadge(status: player.audioStatus)
                flexibleGap
                // Gets what the badge and the buttons leave, up to the shape of an old 4:3 screen.
                MiniGameView(model: game)
                    .frame(maxWidth: maxWidth, maxHeight: max(width * 0.75, 0))
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                flexibleGap
                buttons(height: buttonHeight)
                flexibleGap
            }
            .padding(.horizontal, margin)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .background {
            // Pure black in every appearance (KT: 黑底, 黑白).
            Color.black.ignoresSafeArea()
        }
        // Dark glass on black also in light mode: the light variant would read as white panels.
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if showsLastSpoken {  // only with -uiTesting
                Text(player.lastSpoken ?? "-")
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("lastSpoken")
            }
        }
        .sensoryFeedback(.impact, trigger: tapCount)
        .onChange(of: scenePhase, initial: true) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = (phase == .active)
        }
    }

    /// Shares out the space that is left over, after everything else has got what it wants.
    private var flexibleGap: some View {
        Spacer(minLength: 0).layoutPriority(-1)
    }

    private func buttons(height: CGFloat) -> some View {
        // Container spacing (8) is below the gap (14), so the glass shapes never merge.
        GlassEffectContainer(spacing: 8) {
            Grid(horizontalSpacing: gridSpacing, verticalSpacing: gridSpacing) {
                GridRow {
                    cueButton(.justRight, height: height)
                        .gridCellColumns(2)
                }
                GridRow {
                    cueButton(.left, height: height)
                    cueButton(.right, height: height)
                }
                GridRow {
                    cueButton(.noBall, height: height)
                    cueButton(.whiteBall, height: height)
                }
            }
        }
        .frame(maxWidth: maxWidth)
    }

    private func cueButton(_ cue: Cue, height: CGFloat) -> some View {
        CueButton(cue: cue) { press(cue) }
            .frame(height: height)
    }

    private func press(_ cue: Cue) {
        player.play(cue)  // first: nothing may delay the sound
        game.press(cue)  // silent; the next frame shows it
        tapCount += 1
    }
}

/// One Liquid Glass cue button. `onPress` fires exactly once per touch, the moment
/// the finger goes down: a zero-distance drag gesture reports touch-down, and
/// `TouchGuard` swallows every later event of the same touch (moving, sliding off
/// the button and back on). The guard is reset when the gesture ends, and also from
/// `@GestureState`, which resets on cancellation too, so a button cannot get stuck.
struct CueButton: View {
    let cue: Cue
    let onPress: () -> Void

    @GestureState private var isTouching = false
    @State private var touch = TouchGuard()

    var body: some View {
        // The release action is empty: touches play via the gesture below,
        // assistive activation (VoiceOver etc.) via the default accessibility action.
        Button(action: {}) {
            CueFace(display: cue.display)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(CueGlassButtonStyle())
        // Most buttons are icon-only: the spoken word is the accessibility label.
        .accessibilityLabel(cue.spokenText)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, state, _ in state = true }
                .onChanged { _ in
                    if touch.begin() { onPress() }  // synchronous, on touch-down
                }
                .onEnded { _ in touch.end() }
        )
        .onChange(of: isTouching) { _, touching in
            if !touching { touch.end() }
        }
        .accessibilityAction(.default) { onPress() }
        .accessibilityIdentifier(cue.accessibilityID)
    }
}

/// The visible glyph of a cue: either a single SF Symbol or a single text label, small and
/// muted. The size does not follow Dynamic Type. The shadow comes from `CueGlassButtonStyle`.
struct CueFace: View {
    let display: CueDisplay

    var body: some View {
        Group {
            switch display {
            case .symbol(let name, let size):
                Image(systemName: name)
                    .font(.system(size: size, weight: .semibold))
            case .text(let text, let size):
                Text(text)
                    .font(.system(size: size, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(.white.opacity(0.6))
    }
}

/// Monochrome Liquid Glass look only; it does not trigger playback (see `CueButton`).
/// Untinted glass over pure black has nothing to refract and almost disappears, so the
/// glass gets a faint white tint and a thin white hairline: grey panels, no hue.
struct CueGlassButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            // Inside the glass content, so the hairline moves with the interactive glass.
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.30), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .glassEffect(
                .regular.tint(.white.opacity(0.16)).interactive(),
                in: .rect(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}

/// Compact monochrome Liquid Glass capsule at the top of the screen. Symbol shape and text
/// differ for every state, so the states are told apart without any colour.
struct AudioStatusBadge: View {
    let status: AudioStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbolName)
            Text(status.title)
        }
        .foregroundStyle(.white)
        .font(.subheadline.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassEffect(.regular.tint(.white.opacity(0.12)), in: .capsule)
        .overlay {
            Capsule()
                .strokeBorder(.white.opacity(0.25), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.accessibilityLabel)
        .accessibilityIdentifier("audio.status")
    }
}
