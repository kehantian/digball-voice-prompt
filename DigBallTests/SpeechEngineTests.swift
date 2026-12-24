import XCTest
@testable import DigBall

/// Synthesizer that does whatever the test says.
@MainActor
final class FakeSpeech: SpeechSource {
    enum Answer: CaseIterable {
        case recording
        /// An end without any usable sound.
        case nothing
        /// Neither audio nor an end, ever.
        case never
        /// Audio, but no end.
        case noEnd
    }
    struct Request: Equatable {
        let text: String
        let voice: Int
        let withNewSynthesizer: Bool
    }

    /// Also receives the number of the request, starting with 1.
    var answer: (Request, Int) -> Answer = { _, _ in .recording }
    private(set) var requests: [Request] = []
    private(set) var spoken: [String] = []
    private(set) var resets = 0
    let answers = Mailbox()
    private var unfinished: (() -> Void)?

    let isSpeaking = false
    func speak(_ text: String, volume: Float) { if volume > 0 { spoken.append(text) } }
    func stopSpeaking() {}

    func render(
        _ text: String, voice: Int, withNewSynthesizer: Bool,
        completion: @escaping @MainActor @Sendable (Recording?) -> Void
    ) {
        let request = Request(text: text, voice: voice, withNewSynthesizer: withNewSynthesizer)
        requests.append(request)
        let recording = Recording(samples: [Float](repeating: 0.5, count: 480), sampleRate: 48_000)
        quietFor = nil
        unfinished = nil
        switch answer(request, requests.count) {
        case .recording: answers.post { completion(recording) }
        case .nothing: answers.post { completion(nil) }
        case .never: unfinished = { completion(nil) }
        case .noEnd:
            quietFor = 60
            unfinished = { completion(recording) }
        }
    }

    private(set) var quietFor: Double?

    func finishRendering() {
        guard let unfinished else { return }
        self.unfinished = nil  // first: the answer may lead to the next request at once
        answers.post(unfinished)
    }

    func reset() { resets += 1 }
}

/// Output without hardware. The sampler is a real one; it streams until told otherwise.
final class FakeOutput: CueOutput, @unchecked Sendable {
    enum Behaviour: CaseIterable { case works, fails, hangs }
    struct Start: Equatable {
        let fromScratch: Bool
        let onlyIfQuiet: Bool
    }

    /// Once it hangs, it does so for good, like a queue blocked by a system call.
    var behaviour: Behaviour { didSet { if oldValue == .hangs { behaviour = .hangs } } }
    /// Slots whose recording cannot be converted for the samplers made from now on.
    var unusable: Set<Int> = []
    private(set) var starts: [Start] = []
    private(set) var stops = 0
    private(set) var isAbandoned = false
    private(set) var sampler: CueSampler?
    private var recordings: [Int: Recording] = [:]
    let answers = Mailbox()

    init(_ behaviour: Behaviour) { self.behaviour = behaviour }

    func start(
        fromScratch: Bool, onlyIfQuiet: Bool, completion: @escaping @MainActor @Sendable (CueSampler?) -> Void
    ) {
        starts.append(Start(fromScratch: fromScratch, onlyIfQuiet: onlyIfQuiet))
        guard behaviour != .hangs else { return }
        guard behaviour == .works else { return answers.post { completion(nil) } }
        if fromScratch || sampler == nil { makeSampler() }
        sampler?.streamDidStart(at: .max / 2)  // pulled for ever, whatever the time
        answers.post { [sampler] in completion(sampler) }
    }

    /// As for a new hardware sample rate.
    func makeSampler() {
        let sampler = CueSampler(slotCount: Cue.allCases.count, sampleRate: 48_000)
        for (slot, recording) in recordings where !unusable.contains(slot) {
            sampler.install(recording.samples, in: slot)
        }
        self.sampler = sampler
    }

    func stop() {
        guard behaviour != .hangs else { return }
        stops += 1
        sampler?.streamDidStop()
    }

    func abandon() { isAbandoned = true }

    func add(_ recording: Recording, slot: Int, completion: @escaping @MainActor @Sendable () -> Void) {
        guard behaviour != .hangs else { return }
        recordings[slot] = recording
        sampler?.install(recording.samples, in: slot)
        answers.post { completion() }
    }
}

/// Delivers answers at once or, like the real main queue, later.
final class Mailbox: @unchecked Sendable {
    var deliversAtOnce = true
    private var letters: [@MainActor () -> Void] = []

    func post(_ letter: @escaping @MainActor () -> Void) {
        letters.append(letter)
        if deliversAtOnce { MainActor.assumeIsolated { deliver() } }
    }

    @MainActor func deliver(_ count: Int = .max) {
        var left = count
        while left > 0, !letters.isEmpty {
            left -= 1
            letters.removeFirst()()
        }
    }
}

/// The real engine and player with everything from Apple replaced. What the capsule shows is
/// `player.audioStatus`, so that is what these tests look at.
@MainActor
private final class Rig {
    let speech = FakeSpeech()
    private(set) var outputs: [FakeOutput] = []
    /// Of the outputs from now on, and of the current one.
    var behaviour = FakeOutput.Behaviour.works { didSet { outputs.last?.behaviour = behaviour } }
    /// Of all outputs. The latest answers first: an old output may be the last to come round.
    var outputsAnswerAtOnce = true {
        didSet {
            for output in outputs.reversed() {
                output.answers.deliversAtOnce = outputsAnswerAtOnce
                if outputsAnswerAtOnce { output.answers.deliver() }
            }
        }
    }
    var isActive = true
    private(set) var engine: SystemSpeechEngine!
    private(set) var player: CuePlayer!
    /// Everything the capsule has shown.
    private(set) var titles: [String] = []

    init() {
        engine = SystemSpeechEngine(
            speech: speech,
            makeOutput: { [weak self] _ in
                let output = FakeOutput(self?.behaviour ?? .works)
                output.answers.deliversAtOnce = self?.outputsAnswerAtOnce ?? true
                self?.outputs.append(output)
                return output
            },
            isAppActive: { [weak self] in self?.isActive == true }
        )
        player = CuePlayer(engine: engine)
        titles = [player.audioStatus.title]
        let forward = engine.onStatusChange
        engine.onStatusChange = { [weak self] status in
            forward?(status)
            if let self { titles.append(player.audioStatus.title) }
        }
    }

    var status: AudioStatus { player.audioStatus }
    /// The current one. Exists once the engine is prepared.
    var output: FakeOutput { outputs[outputs.count - 1] }

    func tick(_ count: Int = 1) { for _ in 0..<count { engine.tick() } }

    /// How many seconds it takes until the capsule says ready, nil if it does not in an hour.
    func secondsUntilReady() -> Int? {
        for second in 0...3600 {
            if status == .ready(total: 5) { return second }
            tick()
        }
        return nil
    }

    func goToBackground() {
        isActive = false
        engine.handle(.background)
    }

    /// Whether a press is played by the sampler, i.e. without live TTS.
    func pressIsFast(_ cue: Cue = .left) -> Bool {
        let spoken = speech.spoken.count
        player.play(cue)
        return speech.spoken.count == spoken
    }
}

@MainActor
final class SpeechEngineTests: XCTestCase {
    // MARK: When all goes well

    func testCapsuleCountsUpToReady() {
        let rig = Rig()
        rig.engine.prepare()
        XCTAssertEqual(rig.titles, [
            "准备中 0/5", "准备中 1/5", "准备中 2/5", "准备中 3/5", "准备中 4/5", "已就绪 5/5",
        ])
        XCTAssertEqual(rig.speech.requests.map { $0.text }, ["左", "右", "起", "没球", "白球"])
        XCTAssertTrue(rig.speech.requests.allSatisfy { $0.voice == 0 && !$0.withNewSynthesizer })
        XCTAssertTrue(Cue.allCases.allSatisfy { rig.pressIsFast($0) })
    }

    /// The checks once a second must cost nothing when there is nothing to do.
    func testNothingHappensOnceReady() {
        let rig = Rig()
        rig.engine.prepare()
        rig.tick(1000)
        XCTAssertEqual(rig.titles.last, "已就绪 5/5")
        XCTAssertEqual(rig.titles.count, 6)
        XCTAssertEqual(rig.outputs.count, 1)
        XCTAssertEqual(rig.output.starts.count, 1)
        XCTAssertEqual(rig.speech.requests.count, 5)
    }

    // MARK: Stuck at 准备中 x/5: the synthesizer

    func testSynthesizerThatNeverAnswersDoesNotEndTheRendering() {
        for silent in 1...5 {
            let rig = Rig()
            rig.speech.answer = { _, number in number == silent ? .never : .recording }
            rig.engine.prepare()
            XCTAssertEqual(rig.status, .preparing(rendered: silent - 1, total: 5))
            XCTAssertEqual(rig.secondsUntilReady(), RenderQueue.patience)
            XCTAssertFalse(rig.titles.contains("回退语音"))
            XCTAssertTrue(rig.speech.requests.allSatisfy { $0.voice == 0 })
            XCTAssertTrue(rig.speech.requests.dropFirst(silent).allSatisfy { $0.withNewSynthesizer })
        }
    }

    func testVoiceThatCannotBeRenderedIsReplaced() throws {
        let rig = Rig()
        rig.speech.answer = { request, _ in request.voice == 0 ? .never : .recording }
        rig.engine.prepare()
        XCTAssertLessThan(try XCTUnwrap(rig.secondsUntilReady()), 10)
        XCTAssertTrue(rig.pressIsFast())
    }

    func testMissingEndIsNotWaitedForEver() throws {
        let rig = Rig()
        rig.speech.answer = { _, _ in .noEnd }
        rig.engine.prepare()
        XCTAssertLessThan(try XCTUnwrap(rig.secondsUntilReady()), 10)
        XCTAssertEqual(rig.titles.count, 6)  // still counting up in between
        XCTAssertEqual(rig.speech.requests.count, 5)
    }

    func testMediaServicesResetWhileRendering() {
        let rig = Rig()
        rig.speech.answer = { _, number in number == 3 ? .never : .recording }
        rig.engine.prepare()
        rig.engine.handle(.mediaServicesReset)
        XCTAssertEqual(rig.status, .ready(total: 5))  // at once, not only when the patience runs out
        XCTAssertEqual(rig.speech.resets, 1)
        XCTAssertEqual(rig.speech.requests.dropFirst(3).map { $0.withNewSynthesizer }, [true, true, true])
        XCTAssertEqual(rig.output.starts.last, .init(fromScratch: true, onlyIfQuiet: false))
    }

    /// The app is suspended half way, and the synthesizer never finishes what it was doing.
    func testLeavingTheAppWhileRendering() {
        let rig = Rig()
        rig.speech.answer = { _, number in number == 3 ? .never : .recording }
        rig.engine.prepare()
        rig.goToBackground()
        rig.tick(100)
        XCTAssertEqual(rig.speech.requests.count, 3)  // nothing goes on out there
        rig.isActive = true
        rig.engine.handle(.foreground)
        XCTAssertEqual(rig.status, .ready(total: 5))
        XCTAssertEqual(rig.speech.requests.dropFirst(3).map { $0.withNewSynthesizer }, [true, true, true])
    }

    // MARK: Stuck at 回退语音: the synthesizer

    func testUselessRecordingIsRepeated() {
        for bad in 1...5 {
            let rig = Rig()
            rig.speech.answer = { _, number in number == bad ? .nothing : .recording }
            rig.engine.prepare()
            XCTAssertEqual(rig.status, .ready(total: 5))
            XCTAssertEqual(rig.speech.requests.count, 6)
        }
    }

    func testFallbackIsNotTheEnd() throws {
        for answer in [FakeSpeech.Answer.never, .nothing] {
            let rig = Rig()
            rig.speech.answer = { _, _ in answer }
            rig.engine.prepare()
            rig.tick(RenderQueue.lateAfter)
            XCTAssertEqual(rig.status, .fallback)
            rig.tick(600)
            XCTAssertEqual(rig.status, .fallback)
            XCTAssertLessThan(rig.speech.requests.count, 60)  // and no storm of attempts either
            rig.speech.answer = { _, _ in .recording }
            XCTAssertLessThan(try XCTUnwrap(rig.secondsUntilReady()), 60)
        }
    }

    /// The output has the recording, but its new sampler does not: nobody used to notice.
    func testRecordingThatFitsNoSamplerIsMadeAgain() {
        let rig = Rig()
        rig.engine.prepare()
        rig.output.unusable = [3]
        rig.output.makeSampler()
        rig.engine.handle(.engineStopped)
        XCTAssertEqual(rig.status, .preparing(rendered: 4, total: 5))
        XCTAssertEqual(rig.secondsUntilReady(), 1)
        XCTAssertEqual(rig.speech.requests.last?.text, "没球")
        XCTAssertTrue(rig.pressIsFast(.noBall))
    }

    // MARK: Stuck at 回退语音: the output

    func testOutputThatFailsForMinutesRecoversByItself() throws {
        let rig = Rig()
        rig.behaviour = .fails
        rig.engine.prepare()
        rig.tick(200)
        XCTAssertEqual(rig.titles, ["准备中 0/5", "回退语音"])  // and no flicker
        rig.behaviour = .works
        XCTAssertLessThanOrEqual(try XCTUnwrap(rig.secondsUntilReady()), OutputLifecycle.retryInterval)
    }

    func testInterruptionWhoseEndIsNeverAnnounced() throws {
        let rig = Rig()
        rig.engine.prepare()
        rig.behaviour = .fails  // the other app is playing
        rig.engine.handle(.interruptionBegan)
        XCTAssertEqual(rig.status, .fallback)
        rig.tick(100)
        XCTAssertEqual(rig.status, .fallback)
        XCTAssertTrue(rig.output.starts.dropFirst().allSatisfy { $0.onlyIfQuiet })
        rig.behaviour = .works
        XCTAssertLessThanOrEqual(try XCTUnwrap(rig.secondsUntilReady()), OutputLifecycle.retryInterval)
    }

    // MARK: Stuck at 准备中 5/5: the output

    func testOutputThatHangsAfterTheBackgroundIsReplaced() throws {
        let rig = Rig()
        rig.engine.prepare()
        rig.goToBackground()
        XCTAssertEqual(rig.status, .preparing(rendered: 5, total: 5))
        rig.behaviour = .hangs
        rig.isActive = true
        rig.engine.handle(.foreground)
        XCTAssertEqual(rig.status, .preparing(rendered: 5, total: 5))
        XCTAssertFalse(rig.pressIsFast())
        rig.behaviour = .works  // has no effect on the one that hangs
        XCTAssertEqual(rig.secondsUntilReady(), OutputLifecycle.answerTimeout)
        XCTAssertEqual(rig.outputs.count, 2)
        XCTAssertTrue(rig.outputs[0].isAbandoned)
        XCTAssertEqual(rig.speech.requests.count, 5)  // the recordings are handed on
        XCTAssertTrue(Cue.allCases.allSatisfy { rig.pressIsFast($0) })
    }

    func testOutputThatHangsAtLaunchIsReplaced() {
        let rig = Rig()
        rig.behaviour = .hangs
        rig.engine.prepare()
        rig.tick(OutputLifecycle.answerTimeout)
        XCTAssertEqual(rig.outputs.count, 2)
        XCTAssertEqual(rig.status, .fallback)  // the second one hangs as well
        rig.behaviour = .works
        XCTAssertEqual(rig.secondsUntilReady(), 2 * OutputLifecycle.answerTimeout)
        XCTAssertEqual(rig.outputs.count, 3)
    }

    /// It plays, yet the queue behind it is dead, so the cues never get into the sampler.
    func testOutputThatTakesNothingOverIsReplaced() throws {
        let rig = Rig()
        rig.speech.answers.deliversAtOnce = false
        rig.engine.prepare()
        rig.behaviour = .hangs
        rig.behaviour = .works
        rig.speech.answers.deliversAtOnce = true
        rig.speech.answers.deliver()
        XCTAssertEqual(rig.status, .preparing(rendered: 0, total: 5))
        XCTAssertEqual(rig.secondsUntilReady(), OutputLifecycle.stallTimeout + OutputLifecycle.answerTimeout)
        XCTAssertEqual(rig.outputs.count, 2)
        XCTAssertEqual(rig.speech.requests.count, 5)
    }

    /// It answers at last, when its successor is already playing.
    func testLateAnswerOfAReplacedOutputIsIgnored() {
        let rig = Rig()
        rig.outputsAnswerAtOnce = false
        rig.engine.prepare()
        rig.tick(OutputLifecycle.answerTimeout)
        XCTAssertEqual(rig.outputs.count, 2)
        rig.outputsAnswerAtOnce = true  // the first one last
        XCTAssertEqual(rig.status, .ready(total: 5))
        rig.outputs[0].sampler?.streamDidStop()
        XCTAssertTrue(rig.pressIsFast())
    }

    func testReturnThatNobodyAnnounces() {
        for isPressed in [false, true] {
            let rig = Rig()
            rig.engine.prepare()
            rig.goToBackground()
            rig.tick(100)
            XCTAssertEqual(rig.status, .preparing(rendered: 5, total: 5))
            if isPressed {
                XCTAssertFalse(rig.pressIsFast())
            } else {
                rig.isActive = true
                rig.tick()
            }
            XCTAssertEqual(rig.status, .ready(total: 5), "pressed: \(isPressed)")
        }
    }

    // MARK: Ready, but not true

    /// Used to say 已就绪 while every press went to live TTS.
    func testDeadStreamIsNotReadyAndIsRestarted() {
        let rig = Rig()
        rig.engine.prepare()
        rig.output.sampler?.streamDidStop()
        rig.tick()
        XCTAssertEqual(rig.status, .preparing(rendered: 5, total: 5))
        XCTAssertEqual(rig.secondsUntilReady(), OutputLifecycle.stallTimeout - 1)
        XCTAssertTrue(rig.pressIsFast())
    }

    // MARK: All of it at once

    /// Events in any order, failures of any kind, answers that come late or never: once the
    /// system works again and the app is on screen, the capsule gets to ready by itself.
    func testCapsuleRecoversFromAnything() {
        for seed in 1...400 {
            var random = SplitMix64(state: UInt64(seed))
            let rig = Rig()
            rig.speech.answers.deliversAtOnce = false
            rig.outputsAnswerAtOnce = false
            rig.engine.prepare()
            for _ in 0..<Int.random(in: 5...80, using: &random) { rig.disturb(using: &random) }

            rig.isActive = true
            rig.behaviour = .works
            rig.speech.answer = { _, _ in .recording }
            rig.speech.answers.deliversAtOnce = true
            rig.speech.answers.deliver()
            rig.outputsAnswerAtOnce = true
            rig.tick()  // for what broke since the last one
            XCTAssertNotNil(rig.secondsUntilReady(), "seed \(seed): \(rig.status.title)")
            XCTAssertTrue(Cue.allCases.allSatisfy { rig.pressIsFast($0) }, "seed \(seed)")
        }
    }
}

private extension Rig {
    /// One thing that may happen on a real device.
    func disturb(using random: inout SplitMix64) {
        switch Int.random(in: 0..<15, using: &random) {
        case 0:
            let answer = FakeSpeech.Answer.allCases.randomElement(using: &random)!
            speech.answer = { _, _ in answer }
        case 1: behaviour = .allCases.randomElement(using: &random)!
        case 2: goToBackground()
        case 3:
            isActive = true
            if Bool.random(using: &random) { engine.handle(.foreground) }
        case 4: engine.handle(.interruptionBegan)
        case 5: engine.handle(.interruptionEnded)
        case 6: engine.handle(.routeChanged)
        case 7: engine.handle(.engineStopped)
        case 8: engine.handle(.mediaServicesReset)
        case 9: if isActive { player.play(.allCases.randomElement(using: &random)!) }
        case 10: outputs.last?.sampler?.streamDidStop()
        case 11: speech.answers.deliver(Int.random(in: 1...3, using: &random))
        case 12: isActive = false  // e.g. Control Center or Siri in front
        case 13: outputs.randomElement(using: &random)?.answers.deliver(Int.random(in: 1...3, using: &random))
        default: tick(Int.random(in: 1...15, using: &random))
        }
    }
}

/// Repeatable, so that a failing seed can be looked into.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
