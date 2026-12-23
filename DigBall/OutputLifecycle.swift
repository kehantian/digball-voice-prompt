/// Decides when the audio output has to run. Pure logic: `SystemSpeechEngine` feeds in system
/// events and carries out the returned command; `AudioOutput` does the actual work.
///
/// The output runs for as long as the app is on screen, so that no press has to wait for the
/// route (above all a Bluetooth link) to wake up. It never runs in the background.
struct OutputLifecycle {
    enum State: Equatable {
        /// In the background, or not started yet.
        case stopped
        /// A start is under way.
        case starting
        case running
        /// The start failed, or something else has the output (a call, Siri, another app).
        case failed
    }

    enum Event: Equatable {
        case foreground, background
        case interruptionBegan, interruptionEnded
        /// Headphones came or went. The engine may well have survived it.
        case routeChanged
        /// The engine stopped by itself, typically for a new hardware format.
        case engineStopped
        /// The audio server restarted: every audio object is dead.
        case mediaServicesReset
        /// A press found no live stream and had to use live TTS.
        case pressWithoutStream
        /// The delay returned by `startFinished` is over.
        case retry(request: Int)
    }

    enum Command: Equatable {
        /// Start the output, or just confirm that it is running, then call `startFinished`.
        case start(request: Int, fromScratch: Bool)
        case stop
    }

    /// Starting often fails for a moment while a route is changing. After these, only the next
    /// event or press tries again.
    static let retryDelays: [Double] = [0.3, 1, 3]

    private(set) var state: State = .stopped
    private var isForeground = false
    private var request = 0  // number of the newest start; answers to older ones are ignored
    private var failures = 0

    mutating func handle(_ event: Event) -> Command? {
        switch event {
        case .foreground:
            isForeground = true
            return start(confirming: true)
        case .background:
            isForeground = false
            request += 1
            state = .stopped
            return .stop
        case .interruptionBegan:
            // iOS has already stopped the engine. Wait for the end of the interruption or, as
            // that is not always announced, for the next activation or press.
            guard isForeground else { return nil }
            request += 1
            state = .failed
            return nil
        case .interruptionEnded, .routeChanged:
            return start(confirming: true)
        case .engineStopped:
            return start()
        case .mediaServicesReset:
            return start(fromScratch: true)
        case .pressWithoutStream:
            return state == .starting ? nil : start()  // a series of presses must not pile up starts
        case .retry(let failed):
            // With new objects: a stale graph may be the very reason for the failure.
            return failed == request && state == .failed ? start(fromScratch: true, isRetry: true) : nil
        }
    }

    /// Returns the delay after which to send `.retry(request:)`, if it is worth trying again.
    mutating func startFinished(request finished: Int, succeeded: Bool) -> Double? {
        guard finished == request else { return nil }  // overtaken by a newer event
        if succeeded {
            failures = 0
            state = .running
            return nil
        }
        state = .failed
        failures += 1
        return failures <= Self.retryDelays.count ? Self.retryDelays[failures - 1] : nil
    }

    /// `confirming`: the output may be fine, so a running state (and with it the fast press
    /// path) is kept until the answer is in.
    private mutating func start(
        confirming: Bool = false, fromScratch: Bool = false, isRetry: Bool = false
    ) -> Command? {
        guard isForeground else { return nil }
        request += 1
        if !isRetry { failures = 0 }
        if !(confirming && state == .running) { state = .starting }
        return .start(request: request, fromScratch: fromScratch)
    }
}
