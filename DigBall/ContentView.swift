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
                cueButton(.noBall)
            }
        }
        .padding(spacing)
        .background {
            LinearGradient(colors: [.indigo, .teal, .mint], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            if showsLastSpoken {  // only with -uiTesting
                Text(player.lastSpoken ?? "-")
                    .font(.caption2)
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
        // Playback happens on touch-down (see CueGlassButtonStyle), so the release
        // action is empty; assistive activation (VoiceOver etc.) plays via the
        // accessibility action instead. Either way a press plays exactly once.
        Button(action: {}) {
            Text(cue.title)
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(CueGlassButtonStyle(tint: cue.tint) { press(cue) })
        .accessibilityAction { press(cue) }
        .accessibilityIdentifier(cue.accessibilityID)
    }

    private func press(_ cue: Cue) {
        player.play(cue)  // first: nothing may delay the sound
        tapCount += 1
    }
}

/// Liquid Glass button that fires `onPress` the moment the finger goes down
/// (`isPressed` turning true), not on release. Holding does not repeat the cue;
/// sliding off the button and back on with the same finger may re-press it.
struct CueGlassButtonStyle: ButtonStyle {
    let tint: Color
    let onPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: 36))
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed { onPress() }
            }
    }
}
