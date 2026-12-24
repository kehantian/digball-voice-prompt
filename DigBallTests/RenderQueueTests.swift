import XCTest
@testable import DigBall

final class RenderQueueTests: XCTestCase {
    private struct Unexpected: Error { let step: RenderQueue.Step }

    /// Started, with the first job under way.
    private func started() throws -> (RenderQueue, RenderQueue.Job) {
        var queue = RenderQueue()
        XCTAssertNil(queue.tick(quietFor: nil))
        let job = try XCTUnwrap(queue.resume())
        return (queue, job)
    }

    /// The first step within `count` seconds, and the second in which it came.
    private func tick(
        _ queue: inout RenderQueue, _ count: Int, quietFor gap: Double? = nil
    ) -> (second: Int, step: RenderQueue.Step)? {
        for second in 1...count {
            if let step = queue.tick(quietFor: gap) { return (second, step) }
        }
        return nil
    }

    /// Finishes `job` and returns the next one, waiting for as long as it takes.
    private func fail(
        _ job: RenderQueue.Job, in queue: inout RenderQueue
    ) throws -> (seconds: Int, job: RenderQueue.Job) {
        if let next = queue.finish(job, succeeded: false) { return (0, next) }
        let (second, step) = try XCTUnwrap(tick(&queue, 1000))
        guard case .render(let next) = step else { throw Unexpected(step: step) }
        return (second, next)
    }

    // MARK: When all goes well

    func testRendersEveryCueOnceInOrder() throws {
        var (queue, job) = try started()
        var cues = [job.cue]
        while let next = queue.finish(job, succeeded: true) {
            XCTAssertEqual(next.voice, 0)
            XCTAssertFalse(next.needsNewSynthesizer)
            cues.append(next.cue)
            job = next
        }
        XCTAssertEqual(cues, Cue.allCases)
        XCTAssertEqual(queue.missing, [])
        XCTAssertNil(tick(&queue, 100))
        XCTAssertNil(queue.resume())
        XCTAssertFalse(queue.isLate)
    }

    func testNothingStartsTwice() throws {
        var (queue, _) = try started()
        XCTAssertNil(queue.resume())
    }

    // MARK: A synthesizer that does not answer

    /// Used to end the rendering for good: 准备中 0/5, and after 10 s 回退语音 for ever.
    func testJobWithoutAnyAnswerIsGivenUpAndTheOtherCuesGoFirst() throws {
        var (queue, job) = try started()
        let step = tick(&queue, 100)
        XCTAssertEqual(step?.second, RenderQueue.patience)
        XCTAssertEqual(step?.step, .stopWaiting)
        var cues: [Cue] = []
        var next = queue.finish(job, succeeded: false)
        while let current = next {
            XCTAssertTrue(current.needsNewSynthesizer)  // the old one may still be stuck
            cues.append(current.cue)
            job = current
            next = queue.finish(job, succeeded: true)
        }
        XCTAssertEqual(cues, [.right, .justRight, .noBall, .whiteBall, .left])
        XCTAssertEqual(queue.missing, [])
    }

    func testCueThatFailedBeforeIsGivenMoreTime() throws {
        var (queue, job) = try started()
        for (index, _) in Cue.allCases.enumerated() {
            XCTAssertEqual(tick(&queue, 100)?.second, RenderQueue.patience, "\(index)")
            job = try XCTUnwrap(queue.finish(job, succeeded: false))
        }
        XCTAssertEqual(job.cue, .left)
        XCTAssertEqual(tick(&queue, 100)?.second, 2 * RenderQueue.patience)
    }

    // MARK: A synthesizer that leaves out the end

    /// Used to throw the audio away and wait for ever.
    func testRecordingIsCompleteOnceTheBuffersStop() throws {
        var (queue, job) = try started()
        XCTAssertNil(queue.tick(quietFor: 0.1))
        XCTAssertNil(queue.tick(quietFor: 1.1))  // slow, perhaps, but a word must not be cut short
        XCTAssertEqual(queue.tick(quietFor: RenderQueue.longestGap), .stopWaiting)

        // From now on there is no point in waiting that long for an end.
        job = try XCTUnwrap(queue.finish(job, succeeded: true))
        XCTAssertEqual(job.cue, .right)
        XCTAssertNil(queue.tick(quietFor: 0.7))
        XCTAssertEqual(queue.tick(quietFor: RenderQueue.longestGapWithoutEnd), .stopWaiting)
    }

    func testBuffersWithoutEndAreNotWaitedForEither() throws {
        var (queue, _) = try started()
        XCTAssertEqual(tick(&queue, 100, quietFor: 0)?.second, RenderQueue.longestJob)
    }

    // MARK: Whom to blame

    /// One hiccup must not change the voice; a voice that cannot be rendered must not stay.
    func testVoiceIsChangedOnlyAfterTwoFailuresInARow() throws {
        var (queue, job) = try started()
        job = try fail(job, in: &queue).job
        XCTAssertEqual(job.voice, 0)
        job = try XCTUnwrap(queue.finish(job, succeeded: true))
        job = try fail(job, in: &queue).job
        XCTAssertEqual(job.voice, 0)
        job = try fail(job, in: &queue).job
        XCTAssertEqual(job.voice, 1)
        job = try XCTUnwrap(queue.finish(job, succeeded: true))
        XCTAssertEqual(job.voice, 1)
    }

    // MARK: Never giving up

    func testFailedCuesAreTriedAgainEverMoreSlowlyButForEver() throws {
        var (queue, job) = try started()
        var pauses: [Int] = []
        for _ in 0..<60 {
            let next = try fail(job, in: &queue)
            pauses.append(next.seconds)
            job = next.job
        }
        XCTAssertEqual(Array(pauses[..<9]), [0, 0, 0, 0, 0, 0, 0, 0, 0])  // two rounds without a pause
        XCTAssertEqual(pauses[9], 2)
        XCTAssertEqual(pauses, pauses.sorted())
        XCTAssertEqual(pauses.last, RenderQueue.longestPause)
        // The first success shows that it works again: the rest follows without a pause.
        while let next = queue.finish(job, succeeded: true) { job = next }
        XCTAssertEqual(queue.missing, [])
    }

    // MARK: Interrupted, late and useless recordings

    func testLeavingTheScreenIsNoFailureAndTheRestIsRenderedOnReturn() throws {
        var (queue, job) = try started()
        job = try XCTUnwrap(queue.finish(job, succeeded: true))
        for _ in 1..<RenderQueue.lateAfter { _ = queue.tick(quietFor: 0) }
        queue.suspend()
        XCTAssertNil(tick(&queue, 100))

        let next = try XCTUnwrap(queue.resume())
        _ = queue.tick(quietFor: 0)
        XCTAssertFalse(queue.isLate)  // the clock starts anew
        XCTAssertEqual(next.cue, .right)
        XCTAssertEqual(next.voice, 0)
        XCTAssertTrue(next.needsNewSynthesizer)  // the old one may have been cut off
        XCTAssertEqual(queue.failedCount, 0)
    }

    func testLateRecordingStillCounts() throws {
        var (queue, old) = try started()
        queue.suspend()
        XCTAssertNil(queue.finish(old, succeeded: true))
        XCTAssertEqual(queue.missing, [.right, .justRight, .noBall, .whiteBall])

        // Also when the same cue is already being rendered again: no need to wait for that.
        old = try XCTUnwrap(queue.resume())
        queue.suspend()
        let again = try XCTUnwrap(queue.resume())
        XCTAssertEqual(again.cue, old.cue)
        XCTAssertEqual(queue.finish(old, succeeded: true)?.cue, .justRight)
        XCTAssertNil(queue.finish(again, succeeded: false))
        XCTAssertEqual(queue.missing, [.justRight, .noBall, .whiteBall])
    }

    func testLateFailureOfAnOldJobIsIgnored() throws {
        var (queue, old) = try started()
        queue.suspend()
        let job = try XCTUnwrap(queue.resume())
        XCTAssertNil(queue.finish(old, succeeded: false))
        XCTAssertEqual(queue.finish(job, succeeded: true)?.cue, .right)
    }

    func testUselessRecordingIsMadeAgain() throws {
        var (queue, job) = try started()
        while let next = queue.finish(job, succeeded: true) { job = next }
        queue.reject(.noBall)
        XCTAssertEqual(queue.missing, [.noBall])
        queue.reject(.noBall)
        XCTAssertEqual(queue.missing, [.noBall])
        let step = try XCTUnwrap(tick(&queue, 100))
        XCTAssertEqual(step.second, 1)
        guard case .render(let again) = step.step else { throw Unexpected(step: step.step) }
        XCTAssertEqual(again.cue, .noBall)
        XCTAssertNil(queue.finish(again, succeeded: true))
        XCTAssertEqual(queue.missing, [])
    }

    // MARK: Status

    /// The clock starts with the rendering, not with the app, and again with every recording.
    func testLateMeansTenSecondsWithoutProgress() throws {
        var queue = RenderQueue()
        for _ in 0..<100 { XCTAssertNil(queue.tick(quietFor: nil)) }  // the output takes its time
        XCTAssertFalse(queue.isLate)
        var job = try XCTUnwrap(queue.resume())
        for _ in Cue.allCases.dropLast() {
            for _ in 1..<RenderQueue.lateAfter { _ = queue.tick(quietFor: 0) }
            XCTAssertFalse(queue.isLate)
            job = try XCTUnwrap(queue.finish(job, succeeded: true))
        }
        for _ in 0..<RenderQueue.lateAfter { _ = queue.tick(quietFor: 0) }
        XCTAssertTrue(queue.isLate)
        XCTAssertNil(queue.finish(job, succeeded: true))
        XCTAssertFalse(queue.isLate)
    }

    func testCueCountsAsFailedAfterTheSecondAttemptAndUntilItIsThere() throws {
        var (queue, job) = try started()
        while job.cue != .whiteBall { job = try XCTUnwrap(queue.finish(job, succeeded: true)) }
        job = try fail(job, in: &queue).job
        XCTAssertEqual(queue.failedCount, 0)
        job = try fail(job, in: &queue).job
        XCTAssertEqual(queue.failedCount, 1)
        XCTAssertNil(queue.finish(job, succeeded: true))
        XCTAssertEqual(queue.failedCount, 0)
    }
}
