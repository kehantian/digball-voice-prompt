import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var player: CuePlayer
    var showsLastSpoken = false

    @Environment(\.scenePhase) private var scenePhase
    @State private var tapCount = 0

    private let spacing: CGFloat = 16

    var body: some View {
        GlassEffectContainer(spacing: spacing) {
            VStack(spacing: spacing) {
                HStack(spacing: spacing) {
                    cueButton(.left)
                    cueButton(.right)
                }
                cueButton(.justRight)
                HStack(spacing: spacing) {
                    cueButton(.noBall)
                    cueButton(.whiteBall)
                }
            }
        }
        .padding(spacing)
        .background {
            // Never white: a saturated, fairly dark backdrop in both appearances,
            // so the tinted glass and its white labels always have contrast.
            LinearGradient(
                colors: [Palette.backgroundTop, Palette.backgroundBottom],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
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
            Text(cue.title)
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(CueGlassButtonStyle(tint: cue.tint))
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

/// Liquid Glass look only; it does not trigger playback (see `CueButton`).
struct CueGlassButtonStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: 36))
    }
}
