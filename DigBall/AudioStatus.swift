import Foundation

/// What the status capsule shows. Pure value type (no audio, no UI) so it is unit-testable.
enum AudioStatus: Equatable {
    /// Pre-rendering in progress, or the output is being (re)started, e.g. after returning from
    /// the background. Presses use the live TTS fallback until cue and output are ready.
    case preparing(rendered: Int, total: Int)
    /// Every cue is pre-rendered and the engine is running: zero-latency path.
    case ready(total: Int)
    /// Something failed (render, output device, engine start), takes too long, or interrupted the
    /// audio (e.g. a call): some or all presses use live TTS. Not final, the engine keeps trying.
    case fallback
    /// Silent engine (UI tests, unit-test host): never makes a sound.
    case silent

    var title: String {
        switch self {
        case let .preparing(rendered, total): return "准备中 \(rendered)/\(total)"
        case let .ready(total): return "已就绪 \(total)/\(total)"
        case .fallback: return "回退语音"
        case .silent: return "静音测试"
        }
    }

    var symbolName: String {
        switch self {
        case .preparing: return "hourglass"
        case .ready: return "checkmark.circle.fill"
        case .fallback: return "exclamationmark.triangle.fill"
        case .silent: return "speaker.slash.fill"
        }
    }

    var accessibilityLabel: String { "音频状态：" + title }

    /// Rules, in order: everything rendered and running → ready, whatever went wrong before;
    /// any failure → fallback; connected but stopped engine → fallback; rendering takes too
    /// long → fallback; else preparing.
    static func derive(
        total: Int, rendered: Int, failed: Int,
        connected: Bool, engineRunning: Bool, timedOut: Bool
    ) -> AudioStatus {
        if rendered == total && engineRunning { return .ready(total: total) }
        if failed > 0 { return .fallback }
        if connected && !engineRunning { return .fallback }
        if timedOut { return .fallback }
        return .preparing(rendered: rendered, total: total)
    }

    /// The same rules for the state of the output. While it is being (re)started the status is
    /// "preparing" even with every cue rendered, since presses use live TTS until it runs.
    /// `timedOut` is about rendering, so it has no say once every cue is rendered.
    static func derive(
        total: Int, rendered: Int, failed: Int, output: OutputLifecycle.State, timedOut: Bool
    ) -> AudioStatus {
        derive(
            total: total, rendered: rendered, failed: failed,
            connected: output == .running || output == .failed,
            engineRunning: output == .running,
            timedOut: timedOut && rendered < total
        )
    }
}
