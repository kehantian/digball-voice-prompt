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
            LinearGradient(
                colors: [.indigo, .teal, .mint],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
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
        Button {
            tapCount += 1
            player.play(cue)
        } label: {
            Text(cue.title)
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .modifier(CueGlassStyle(tint: cue.tint))
        .accessibilityIdentifier(cue.accessibilityID)
    }
}

/// Liquid Glass styling. Option A (default) is the system prominent glass
/// button; flip `useGlassEffectFallback` to switch to option B.
struct CueGlassStyle: ViewModifier {
    static let useGlassEffectFallback = false
    static let cornerRadius: CGFloat = 36

    let tint: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if Self.useGlassEffectFallback {
            content
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: Self.cornerRadius))
        } else {
            content
                .buttonStyle(.glassProminent)
                .tint(tint)
                .buttonBorderShape(.roundedRectangle(radius: Self.cornerRadius))
        }
    }
}
