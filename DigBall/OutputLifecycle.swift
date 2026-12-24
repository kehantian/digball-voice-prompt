/// Decides when the audio output has to run. Pure logic: `SystemSpeechEngine` feeds in system
/// events and carries out the returned command; `AudioOutput` does the actual work.
///
/// The output runs for as long as the app is on screen, so that no press has to wait for the
/// route (above all a Bluetooth link) to wake up. It never runs in the background.
///
/// Events and answers can go missing. On screen `tick` makes up for all of them, so that no
/// state but `running` lasts once the system plays along again.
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
        /// Once a second. Whether the app is active, and whether the output does its job: it
        /// streams, and has taken over everything it was given.
        case tick(isActive: Bool, isWorking: Bool)
    }

    enum Command: Equatable {
        /// Start the output, or just confirm that it is running, then call `startFinished`.
        /// `onlyIfQuiet`: fail rather than take the audio away from another app.
        /// `onNewOutput`: leave the old one behind, it hangs in some system call.
        case start(request: Int, fromScratch: Bool, onlyIfQuiet: Bool = false, onNewOutput: Bool = false)
        case stop
    }

    /// Starting often fails for a moment while a route is changing. After these, `tick` goes on
    /// trying every `retryInterval`.
    static let retryDelays: [Double] = [0.3, 1, 3]

    // In ticks, i.e. seconds.
    static let retryInterval = 5
    /// How long a running output may go without working. Doubled every time a restart did not
    /// help: on a very slow link the restarts themselves may be the problem.
    static let stallTimeout = 5
    /// A start over Bluetooth can take seconds; one that takes this long probably hangs. Doubled
    /// for every output given up in a row, as each may cost a blocked thread.
    static let answerTimeout = 10

    private(set) var state: State = .stopped
    private var isForeground = false
    private var isInterrupted = false  // and nobody has said that it is over
    private var needsRebuild = false  // the audio objects are dead
    private var request = 0  // number of the newest start; answers to older ones are ignored
    private var isAnswered = true  // no answer is due
    private var failures = 0
    private var stalls = 0  // restarts because it did not work, with no other event in between
    private var hangs = 0  // outputs given up in a row
    private var ticks = 0  // since the last command, answer or sign of life

    mutating func handle(_ event: Event) -> Command? {
        switch event {
        case .foreground:
            isForeground = true
            return start(confirming: true)
        case .background:
            isForeground = false
            settle(in: .stopped)
            return .stop
        case .interruptionBegan:
            // iOS has already stopped the engine. Wait for the end of the interruption or, as
            // that is not always announced, for the next activation or press, or until `tick`
            // finds that nobody else is playing any more.
            guard isForeground else { return nil }
            settle(in: .failed)
            isInterrupted = true
            return nil
        case .interruptionEnded, .routeChanged:
            return start(confirming: true)
        case .engineStopped:
            return start()
        case .mediaServicesReset:
            needsRebuild = true  // in the background too, where nothing starts right now
            return start()
        case .pressWithoutStream:
            isForeground = true  // what can be pressed is on screen, whatever we have been told
            // A series of presses must not pile up starts.
            let isStarting = !isAnswered && state != .running && !isInterrupted
            return isStarting ? nil : start()
        case .retry(let failed):
            // With new objects: a stale graph may be the very reason for the failure.
            return failed == request && state == .failed ? start(fromScratch: true, isRetry: true) : nil
        case .tick(let isActive, let isWorking):
            if isActive && !isForeground { return handle(.foreground) }  // nobody told us
            return isForeground ? tick(isActive: isActive, isWorking: isWorking) : nil
        }
    }

    /// Looks for whatever has gone missing.
    private mutating func tick(isActive: Bool, isWorking: Bool) -> Command? {
        ticks += 1
        guard isAnswered else {
            guard ticks >= Self.answerTimeout << min(hangs, 8) else { return nil }
            hangs += 1
            if state != .running || !isWorking { state = .failed }
            return start(isRetry: true, onNewOutput: true)
        }
        if state == .running && isWorking { ticks = 0 }
        // With Siri or a call in front of the app this is not the moment to ask for the audio.
        guard isActive else { return nil }
        switch state {
        case .running:
            guard ticks >= Self.stallTimeout << min(stalls, 4) else { return nil }
            stalls += 1
            state = .starting
            return start(isRetry: true)
        case .failed:
            return ticks >= Self.retryInterval ? start(fromScratch: !isInterrupted, isRetry: true) : nil
        case .starting, .stopped:  // not without a pending answer, or not on screen
            return nil
        }
    }

    /// Returns the delay after which to send `.retry(request:)`, if it is worth trying again.
    mutating func startFinished(request finished: Int, succeeded: Bool) -> Double? {
        // Even an old answer shows that the output does not hang.
        hangs = 0
        ticks = 0
        guard finished == request, !isAnswered else { return nil }  // overtaken by a newer event
        isAnswered = true
        if succeeded {
            failures = 0
            isInterrupted = false
            needsRebuild = false
            state = .running
            return nil
        }
        state = .failed
        if isInterrupted { return nil }  // still someone else's turn: ask again at a slow pace
        failures += 1
        return failures <= Self.retryDelays.count ? Self.retryDelays[failures - 1] : nil
    }

    /// `confirming`: the output may be fine, so a running state (and with it the fast press
    /// path) is kept until the answer is in. `isRetry`: nothing new has happened, so a failed
    /// output counts as failed until it runs.
    private mutating func start(
        confirming: Bool = false, fromScratch: Bool = false, isRetry: Bool = false, onNewOutput: Bool = false
    ) -> Command? {
        guard isForeground else { return nil }
        request += 1
        if isAnswered || onNewOutput { ticks = 0 }  // else it waits in line behind the unanswered one
        isAnswered = false
        if !isRetry {
            failures = 0
            stalls = 0
            isInterrupted = false
            if !(confirming && state == .running) { state = .starting }
        }
        return .start(
            request: request, fromScratch: fromScratch || needsRebuild,
            onlyIfQuiet: isInterrupted, onNewOutput: onNewOutput
        )
    }

    /// Without a command: a start under way no longer matters.
    private mutating func settle(in newState: State) {
        request += 1
        isAnswered = true
        ticks = 0
        state = newState
    }
}
