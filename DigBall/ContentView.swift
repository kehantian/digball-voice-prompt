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
            Text("挖球助手")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("app.title")

            AudioStatusBadge(status: player.audioStatus)
                .padding(.top, 8)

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
            // Never white: a saturated, fairly dark backdrop in both appearances,
            // so the tinted glass and its white labels always have contrast.
            LinearGradient(
                colors: [Palette.backgroundTop, Palette.backgroundBottom],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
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

/// Explicit colours for both appearances (no reliance on system white/near-white).
enum Palette {
    static let backgroundTop = dynamic(light: (0.22, 0.20, 0.62), dark: (0.07, 0.06, 0.26))
    static let backgroundBottom = dynamic(light: (0.03, 0.42, 0.50), dark: (0.01, 0.17, 0.22))

    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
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
        .buttonStyle(CueGlassButtonStyle(tint: cue.tint))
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

/// Liquid Glass look only; it does not trigger playback (see `CueButton`).
struct CueGlassButtonStyle: ButtonStyle {
    let tint: Color
    var cornerRadius: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: cornerRadius))
    }
}

/// Compact Liquid Glass capsule under the title. Symbol shape and text differ for
/// every state, so the meaning never depends on colour alone.
struct AudioStatusBadge: View {
    let status: AudioStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbolName)
                .foregroundStyle(symbolColor)
            Text(status.title)
                .foregroundStyle(.white)
        }
        .font(.subheadline.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.accessibilityLabel)
        .accessibilityIdentifier("audio.status")
    }

    /// Light, saturated colours: readable on the glass over the dark gradient.
    private var symbolColor: Color {
        switch status {
        case .preparing: return Color(red: 1.00, green: 0.80, blue: 0.25)  // amber
        case .ready: return Color(red: 0.40, green: 0.92, blue: 0.50)  // green
        case .fallback: return Color(red: 1.00, green: 0.55, blue: 0.20)  // orange
        case .silent: return Color(red: 0.72, green: 0.80, blue: 1.00)  // light slate-blue
        }
    }
}
