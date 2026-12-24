/// Decides which cue to render next and when to stop waiting for the synthesizer. Pure logic,
/// like `OutputLifecycle`: `SystemSpeechEngine` carries out the jobs and reports back.
///
/// The system's synthesizer may never call back (a voice that cannot be rendered, an app that
/// was suspended half way), leave out the end, or deliver nothing of use. None of that may end
/// the rendering: no job is waited for forever, a failed cue is tried again after the others,
/// and that goes on, more and more slowly, for as long as a cue is missing.
struct RenderQueue {
    struct Job: Equatable {
        let number: Int
        let cue: Cue
        /// 0 is the preferred voice. Runs past the last one, so whoever looks it up wraps around.
        let voice: Int
        /// Something went wrong before, and the synthesizer used so far may be what hangs.
        let needsNewSynthesizer: Bool
    }

    enum Step: Equatable {
        case render(Job)
        /// Nothing more will come for the job under way: finish it with what has arrived.
        case stopWaiting
    }

    // In ticks, i.e. seconds.
    /// How long a job may take to show a first sign of life; more for a cue that has failed before.
    static let patience = 4
    /// No word takes this long, even if buffers keep coming.
    static let longestJob = 15
    /// Without a new recording for this long, "preparing" would no longer be true.
    static let lateAfter = 10
    static let longestPause = 30

    // In seconds.
    /// The buffers of one word come in quick succession: after a gap like this, that was all.
    static let longestGap = 1.5
    /// The same once a synthesizer has turned out to leave out the end.
    static let longestGapWithoutEnd = 0.75

    /// Not rendered yet, or not usable.
    private(set) var missing = Cue.allCases
    private var job: Job?  // the one under way
    private var endIsMissing = false  // of that job
    private var jobs = 0
    private var isActive = false
    private var expectsEnd = true

    private var failures: [Cue: Int] = [:]
    private var needsNewSynthesizer = false
    private var voice = 0
    private var strikes = 0  // failures of that voice since it last worked

    private var ticks = 0  // since the job started or failed
    private var ticksWithoutProgress = 0

    // MARK: Status

    /// Missing cues that have failed more than once. Still being tried, but not to be relied on.
    var failedCount: Int { missing.filter { failures[$0, default: 0] > 1 }.count }

    var isLate: Bool { !missing.isEmpty && ticksWithoutProgress >= Self.lateAfter }

    // MARK: Events

    /// Starts, or goes on after `suspend`. Returns the first job, nil if there is none to start.
    mutating func resume() -> Job? {
        guard !isActive else { return nil }
        isActive = true
        ticksWithoutProgress = 0
        return next()
    }

    /// The app leaves the screen, or the synthesizers died. The job under way may never finish,
    /// which says nothing about its cue or voice.
    mutating func suspend() {
        isActive = false
        job = nil
        failures = [:]
        needsNewSynthesizer = true
    }

    /// Returns the next job. nil: all done, or not before a pause (see `tick`).
    mutating func finish(_ finished: Job, succeeded: Bool) -> Job? {
        let wasMissing = missing.contains(finished.cue)
        if succeeded { missing.removeAll { $0 == finished.cue } }  // better late than never
        // An old job only matters if it brought what the current one is still waiting for.
        guard let job, finished == job || (succeeded && finished.cue == job.cue) else { return nil }
        self.job = nil
        if succeeded {
            strikes = 0
            ticksWithoutProgress = 0
            if endIsMissing { expectsEnd = false }
        } else if wasMissing {
            fail(finished.cue)
        }
        return succeeded || pause == 0 ? next() : nil  // whatever was wrong is over after a success
    }

    /// The recording of a cue turned out to be unusable: make another one.
    mutating func reject(_ cue: Cue) {
        guard !missing.contains(cue) else { return }
        missing.append(cue)
        fail(cue)
    }

    /// Call once a second. `quietFor`: the seconds since the synthesizer delivered the latest
    /// buffer for the job under way, nil if there has been none.
    mutating func tick(quietFor gap: Double?) -> Step? {
        guard isActive, !missing.isEmpty else { return nil }
        ticks += 1
        ticksWithoutProgress += 1
        guard let job else { return ticks >= pause ? next().map { .render($0) } : nil }
        guard let gap else {
            return ticks >= Self.patience * (1 + min(failures[job.cue, default: 0], 3)) ? .stopWaiting : nil
        }
        endIsMissing = gap >= (expectsEnd ? Self.longestGap : Self.longestGapWithoutEnd)
        return endIsMissing || ticks >= Self.longestJob ? .stopWaiting : nil
    }

    // MARK: Private

    /// Before the next job. None as long as there is a cue that has failed at most once.
    private var pause: Int {
        let fewest = missing.map { failures[$0, default: 0] }.min() ?? 0
        return fewest < 2 ? 0 : min(Self.longestPause, 1 << min(fewest - 1, 5))
    }

    /// The missing cue with the fewest failures.
    private mutating func next() -> Job? {
        guard isActive, job == nil,
              let cue = missing.min(by: { failures[$0, default: 0] < failures[$1, default: 0] }) else { return nil }
        jobs += 1
        ticks = 0
        endIsMissing = false
        job = Job(number: jobs, cue: cue, voice: voice, needsNewSynthesizer: needsNewSynthesizer)
        return job
    }

    /// Blames the synthesizer the first time, and the voice if a new one does no better.
    private mutating func fail(_ cue: Cue) {
        failures[cue, default: 0] += 1
        ticks = 0
        needsNewSynthesizer = true
        strikes += 1
        if strikes > 1 {
            strikes = 0
            voice += 1
        }
    }
}
