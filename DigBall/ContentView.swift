import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var player: CuePlayer
    var showsLastSpoken = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var tapCount = 0

    private let buttonHeight: CGFloat = 112
    private let gridSpacing: CGFloat = 14

    var body: some View {
        VStack(spacing: 0) {
            AudioStatusBadge(status: player.audioStatus)

            Spacer(minLength: 20)

            // Container spacing (8) is below the gap (14), so the glass shapes never merge.
            GlassEffectContainer(spacing: 8) {
                Grid(horizontalSpacing: gridSpacing, verticalSpacing: gridSpacing) {
                    GridRow {
                        cueButton(.justRight)
                            .gridCellColumns(2)
                    }
                    GridRow {
                        cueButton(.left)
                        cueButton(.right)
                    }
                    GridRow {
                        cueButton(.noBall)
                        cueButton(.whiteBall)
                    }
                }
            }
            .frame(maxWidth: 420)

            Spacer(minLength: 20)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func cueButton(_ cue: Cue) -> some View {
        CueButton(cue: cue) { press(cue) }
            .frame(height: buttonHeight)
    }

    private func press(_ cue: Cue) {
        player.play(cue)  // first: nothing may delay the sound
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

/// The visible glyph of a cue: either a single bold SF Symbol or a single text label.
/// Colour (white) and shadow come from `CueGlassButtonStyle`.
struct CueFace: View {
    let display: CueDisplay

    var body: some View {
        switch display {
        case .symbol(let name, let size):
            Image(systemName: name)
                .font(.system(size: size, weight: .bold))
        case .text(let text):
            Text(text)
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
    }
}

/// Monochrome Liquid Glass look only; it does not trigger playback (see `CueButton`).
/// Untinted glass over pure black has nothing to refract and almost disappears, so the
/// glass gets a faint white tint and a thin white hairline: grey panels, white glyphs, no hue.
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
