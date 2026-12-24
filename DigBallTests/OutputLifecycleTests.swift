import AVFoundation
import SwiftUI
import XCTest
@testable import DigBall

final class OutputLifecycleTests: XCTestCase {
    /// In the foreground with the first start (request 1) answered.
    private func running() -> OutputLifecycle {
        var lifecycle = OutputLifecycle()
        XCTAssertEqual(lifecycle.handle(.foreground), .start(request: 1, fromScratch: false))
        XCTAssertEqual(lifecycle.state, .starting)
        XCTAssertNil(lifecycle.startFinished(request: 1, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
        return lifecycle
    }

    /// The first command within `count` seconds on screen, and the second in which it came.
    private func tick(
        _ lifecycle: inout OutputLifecycle, _ count: Int, isActive: Bool = true, isWorking: Bool = false
    ) -> (second: Int, command: OutputLifecycle.Command)? {
        for second in 1...count {
            if let command = lifecycle.handle(.tick(isActive: isActive, isWorking: isWorking)) {
                return (second, command)
            }
        }
        return nil
    }

    // MARK: Foreground and background

    func testBackgroundStopsAndForegroundStartsAgain() {
        var lifecycle = running()
        XCTAssertEqual(lifecycle.handle(.background), .stop)
        XCTAssertEqual(lifecycle.state, .stopped)
        XCTAssertEqual(lifecycle.handle(.foreground), .start(request: 3, fromScratch: false))
        XCTAssertEqual(lifecycle.state, .starting)
    }

    func testOnlyTheBackgroundPhaseStopsTheOutput() {
        XCTAssertEqual(OutputLifecycle.Event(ScenePhase.active), .foreground)
        XCTAssertEqual(OutputLifecycle.Event(ScenePhase.inactive), .foreground)
        XCTAssertEqual(OutputLifecycle.Event(ScenePhase.background), .background)
    }

    func testNothingStartsInTheBackground() {
        let events: [OutputLifecycle.Event] = [
            .interruptionBegan, .interruptionEnded, .routeChanged, .engineStopped,
            .mediaServicesReset, .retry(request: 2), .tick(isActive: false, isWorking: false),
        ]
        for event in events {
            var lifecycle = running()
            _ = lifecycle.handle(.background)
            XCTAssertNil(lifecycle.handle(event), "\(event)")
            XCTAssertEqual(lifecycle.state, .stopped, "\(event)")
        }
    }

    func testStartFinishingInTheBackgroundIsIgnored() {
        var lifecycle = OutputLifecycle()
        _ = lifecycle.handle(.foreground)
        _ = lifecycle.handle(.background)
        XCTAssertNil(lifecycle.startFinished(request: 1, succeeded: true))
        XCTAssertEqual(lifecycle.state, .stopped)
    }

    /// Used to stay stopped for good (准备中 5/5), however often a button was pressed.
    func testUnannouncedReturnToTheScreenIsNoticed() {
        for event in [OutputLifecycle.Event.tick(isActive: true, isWorking: false), .pressWithoutStream] {
            var lifecycle = running()
            _ = lifecycle.handle(.background)
            XCTAssertNil(lifecycle.handle(.tick(isActive: false, isWorking: false)))
            XCTAssertEqual(lifecycle.handle(event), .start(request: 3, fromScratch: false), "\(event)")
            XCTAssertNil(lifecycle.startFinished(request: 3, succeeded: true))
            XCTAssertEqual(lifecycle.state, .running, "\(event)")
        }
    }

    // MARK: Route changes

    /// Presses keep the fast path while the output is merely being checked.
    func testRouteChangeChecksTheOutputWithoutLeavingRunning() {
        var lifecycle = running()
        XCTAssertEqual(lifecycle.handle(.routeChanged), .start(request: 2, fromScratch: false))
        XCTAssertEqual(lifecycle.state, .running)
        XCTAssertNil(lifecycle.startFinished(request: 2, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    func testStoppedEngineIsRestartedAtOnce() {
        var lifecycle = running()
        XCTAssertEqual(lifecycle.handle(.engineStopped), .start(request: 2, fromScratch: false))
        XCTAssertEqual(lifecycle.state, .starting)
        XCTAssertNil(lifecycle.startFinished(request: 2, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    func testOnlyTheNewestStartCounts() {
        var lifecycle = running()
        _ = lifecycle.handle(.routeChanged)
        _ = lifecycle.handle(.engineStopped)
        XCTAssertNil(lifecycle.startFinished(request: 2, succeeded: true))
        XCTAssertEqual(lifecycle.state, .starting)
        XCTAssertNil(lifecycle.startFinished(request: 3, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    func testMediaServicesResetStartsFromScratch() {
        var lifecycle = running()
        XCTAssertEqual(lifecycle.handle(.mediaServicesReset), .start(request: 2, fromScratch: true))
        XCTAssertEqual(lifecycle.state, .starting)
    }

    /// The dead objects must not be used again, whenever the next start is.
    func testMediaServicesResetIsRememberedUntilAStartSucceeds() {
        var lifecycle = running()
        _ = lifecycle.handle(.background)
        XCTAssertNil(lifecycle.handle(.mediaServicesReset))
        XCTAssertEqual(lifecycle.handle(.foreground), .start(request: 3, fromScratch: true))
        XCTAssertNotNil(lifecycle.startFinished(request: 3, succeeded: false))
        XCTAssertEqual(lifecycle.handle(.routeChanged), .start(request: 4, fromScratch: true))
        XCTAssertNil(lifecycle.startFinished(request: 4, succeeded: true))
        XCTAssertEqual(lifecycle.handle(.routeChanged), .start(request: 5, fromScratch: false))
    }

    // MARK: Failed starts

    func testFailedStartIsRetriedQuicklyAFewTimes() {
        var lifecycle = OutputLifecycle()
        _ = lifecycle.handle(.foreground)
        var request = 1
        for delay in OutputLifecycle.retryDelays {
            XCTAssertEqual(lifecycle.startFinished(request: request, succeeded: false), delay)
            XCTAssertEqual(lifecycle.state, .failed)
            XCTAssertEqual(
                lifecycle.handle(.retry(request: request)), .start(request: request + 1, fromScratch: true)
            )
            request += 1
        }
        XCTAssertNil(lifecycle.startFinished(request: request, succeeded: false))
        XCTAssertEqual(lifecycle.state, .failed)

        // A new event tries again, with all retries available.
        XCTAssertEqual(lifecycle.handle(.routeChanged), .start(request: request + 1, fromScratch: false))
        XCTAssertEqual(
            lifecycle.startFinished(request: request + 1, succeeded: false), OutputLifecycle.retryDelays[0]
        )
    }

    /// Used to give up after about four seconds and stay on 回退语音, e.g. during a longer call.
    func testFailedOutputIsRetriedForAsLongAsTheAppIsOnScreen() {
        var lifecycle = OutputLifecycle()
        _ = lifecycle.handle(.foreground)
        var request = 1
        for _ in OutputLifecycle.retryDelays {
            _ = lifecycle.startFinished(request: request, succeeded: false)
            _ = lifecycle.handle(.retry(request: request))
            request += 1
        }
        XCTAssertNil(lifecycle.startFinished(request: request, succeeded: false))
        for _ in 0..<100 {
            let retry = tick(&lifecycle, 60)
            request += 1
            XCTAssertEqual(retry?.second, OutputLifecycle.retryInterval)
            XCTAssertEqual(retry?.command, .start(request: request, fromScratch: true))
            XCTAssertEqual(lifecycle.state, .failed)  // no flicker between 回退语音 and 准备中
            XCTAssertNil(lifecycle.startFinished(request: request, succeeded: false))
        }
        request += 1
        XCTAssertEqual(tick(&lifecycle, 60)?.command, .start(request: request, fromScratch: true))
        XCTAssertNil(lifecycle.startFinished(request: request, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    func testRetryIsDroppedOnceSomethingElseHappened() {
        var lifecycle = OutputLifecycle()
        _ = lifecycle.handle(.foreground)
        XCTAssertNotNil(lifecycle.startFinished(request: 1, succeeded: false))
        _ = lifecycle.handle(.routeChanged)
        XCTAssertNil(lifecycle.handle(.retry(request: 1)))
        XCTAssertNil(lifecycle.startFinished(request: 2, succeeded: true))
        XCTAssertNil(lifecycle.handle(.retry(request: 2)))
        XCTAssertEqual(lifecycle.state, .running)
    }

    // MARK: Interruptions

    func testInterruptionIsWaitedOut() {
        var lifecycle = running()
        XCTAssertNil(lifecycle.handle(.interruptionBegan))
        XCTAssertEqual(lifecycle.state, .failed)
        XCTAssertEqual(lifecycle.handle(.interruptionEnded), .start(request: 3, fromScratch: false))
        XCTAssertNil(lifecycle.startFinished(request: 3, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    /// iOS does not promise an "ended" notification.
    func testInterruptionWithoutAnEndIsOverOnActivationOrPress() {
        for event in [OutputLifecycle.Event.foreground, .pressWithoutStream] {
            var lifecycle = running()
            _ = lifecycle.handle(.interruptionBegan)
            XCTAssertEqual(lifecycle.handle(event), .start(request: 3, fromScratch: false), "\(event)")
        }
    }

    /// Used to stay on 回退语音 until the next press or activation.
    func testInterruptionWithoutAnEndIsOverOnceNobodyElseIsPlaying() {
        var lifecycle = running()
        _ = lifecycle.handle(.interruptionBegan)
        // Ask politely, and as long as the answer is no, again.
        for request in 3...20 {
            let attempt = tick(&lifecycle, 60)
            XCTAssertEqual(attempt?.second, OutputLifecycle.retryInterval)
            XCTAssertEqual(attempt?.command, .start(request: request, fromScratch: false, onlyIfQuiet: true))
            XCTAssertNil(lifecycle.startFinished(request: request, succeeded: false))
            XCTAssertEqual(lifecycle.state, .failed)
        }
        XCTAssertNotNil(tick(&lifecycle, 60))
        XCTAssertNil(lifecycle.startFinished(request: 21, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
        XCTAssertEqual(lifecycle.handle(.engineStopped), .start(request: 22, fromScratch: false))
    }

    /// Siri is listening, or a call is ringing: do not even ask. That goes for a failed and for a
    /// silent output too, as the change to `.inactive` may hide that it was an interruption.
    func testAudioIsNotAskedForWhileSomethingIsInFrontOfTheApp() {
        var interrupted = running()
        _ = interrupted.handle(.interruptionBegan)
        XCTAssertNil(tick(&interrupted, 100, isActive: false))
        XCTAssertEqual(tick(&interrupted, 1)?.command, .start(request: 3, fromScratch: false, onlyIfQuiet: true))

        var failed = running()
        _ = failed.handle(.interruptionBegan)
        _ = failed.handle(.foreground)
        _ = failed.startFinished(request: 3, succeeded: false)
        XCTAssertNil(tick(&failed, 100, isActive: false))
        XCTAssertEqual(tick(&failed, 1)?.command, .start(request: 4, fromScratch: true))

        var silent = running()
        XCTAssertNil(tick(&silent, 100, isActive: false))
        XCTAssertEqual(tick(&silent, 1)?.command, .start(request: 2, fromScratch: false))
        XCTAssertNil(silent.startFinished(request: 2, succeeded: true))
        XCTAssertNil(tick(&silent, 100, isActive: false, isWorking: true))
        XCTAssertNil(tick(&silent, 1))  // had been fine until now
    }

    /// The user wants to hear the cue: no more waiting for the other app.
    func testPressTakesTheAudioBackEvenWhileAskingPolitely() {
        var lifecycle = running()
        _ = lifecycle.handle(.interruptionBegan)
        XCTAssertNotNil(tick(&lifecycle, 60))
        XCTAssertEqual(lifecycle.handle(.pressWithoutStream), .start(request: 4, fromScratch: false))
        XCTAssertNil(lifecycle.handle(.pressWithoutStream))
    }

    func testInterruptionNotifications() {
        func event(
            _ type: AVAudioSession.InterruptionType?, _ reason: AVAudioSession.InterruptionReason?
        ) -> OutputLifecycle.Event? {
            var userInfo: [AnyHashable: Any] = [:]
            if let type { userInfo[AVAudioSessionInterruptionTypeKey] = type.rawValue }
            if let reason { userInfo[AVAudioSessionInterruptionReasonKey] = reason.rawValue }
            return OutputLifecycle.Event(interruption: userInfo)
        }
        XCTAssertEqual(event(.began, nil), .interruptionBegan)
        XCTAssertEqual(event(.began, .default), .interruptionBegan)
        XCTAssertEqual(event(.ended, nil), .interruptionEnded)
        // AirPods taken away: carry on through the speaker instead of waiting.
        XCTAssertEqual(event(.began, .routeDisconnected), .engineStopped)
        XCTAssertNil(event(nil, nil))
        XCTAssertNil(OutputLifecycle.Event(interruption: nil))
    }

    // MARK: Presses that found no stream

    func testPressDuringAStartDoesNotAskForAnother() {
        var lifecycle = OutputLifecycle()
        _ = lifecycle.handle(.foreground)
        XCTAssertNil(lifecycle.handle(.pressWithoutStream))
        XCTAssertNil(lifecycle.startFinished(request: 1, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    /// Also while a check of the running output is under way: one more check, no rebuild.
    func testPressOnADeadStreamBringsTheOutputBack() {
        var lifecycle = running()
        _ = lifecycle.handle(.routeChanged)
        XCTAssertEqual(lifecycle.handle(.pressWithoutStream), .start(request: 3, fromScratch: false))
        XCTAssertEqual(lifecycle.state, .starting)
        XCTAssertNil(lifecycle.handle(.pressWithoutStream))
        XCTAssertNil(lifecycle.startFinished(request: 3, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    // MARK: Once a second

    func testTicksLeaveAStreamingOutputAlone() {
        var lifecycle = running()
        XCTAssertNil(tick(&lifecycle, 1000, isWorking: true))
        XCTAssertEqual(lifecycle.state, .running)
        XCTAssertEqual(lifecycle.handle(.routeChanged), .start(request: 2, fromScratch: false))
    }

    /// Used to go unnoticed until the next press.
    func testOutputThatStopsStreamingWithoutAWordIsRestarted() {
        var lifecycle = running()
        let restart = tick(&lifecycle, 60)
        XCTAssertEqual(restart?.second, OutputLifecycle.stallTimeout)
        XCTAssertEqual(restart?.command, .start(request: 2, fromScratch: false))
        XCTAssertEqual(lifecycle.state, .starting)
    }

    func testAMomentWithoutStreamIsNoReasonToRestart() {
        var lifecycle = running()
        for _ in 0..<100 {
            XCTAssertNil(tick(&lifecycle, OutputLifecycle.stallTimeout - 1))
            XCTAssertNil(tick(&lifecycle, 1, isWorking: true))
        }
        XCTAssertEqual(lifecycle.state, .running)
    }

    /// A link that needs longer than the timeout must not be restarted over and over.
    func testRestartsOfADeadStreamBecomeRarerUntilSomethingHappens() {
        var lifecycle = running()
        for (request, seconds) in [(2, 5), (3, 10), (4, 20), (5, 40)] {
            let restart = tick(&lifecycle, 1000)
            XCTAssertEqual(restart?.second, seconds)
            XCTAssertEqual(restart?.command, .start(request: request, fromScratch: false))
            XCTAssertNil(lifecycle.startFinished(request: request, succeeded: true))
        }
        _ = lifecycle.handle(.routeChanged)
        XCTAssertNil(lifecycle.startFinished(request: 6, succeeded: true))
        XCTAssertEqual(tick(&lifecycle, 1000)?.second, OutputLifecycle.stallTimeout)
    }

    /// Used to stay on 准备中 5/5 for good, and presses did not help either.
    func testStartThatIsNeverAnsweredMovesOnToANewOutput() {
        var lifecycle = running()
        _ = lifecycle.handle(.engineStopped)
        for (request, seconds) in [(3, 10), (4, 20), (5, 40)] {
            XCTAssertNil(lifecycle.handle(.pressWithoutStream))
            let replacement = tick(&lifecycle, 1000)
            XCTAssertEqual(replacement?.second, seconds)
            XCTAssertEqual(
                replacement?.command, .start(request: request, fromScratch: false, onNewOutput: true)
            )
            XCTAssertEqual(lifecycle.state, .failed)
        }
        XCTAssertNil(lifecycle.startFinished(request: 5, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    /// Whatever else happens meanwhile waits in the same line, so the clock keeps running.
    func testEventsDoNotHideThatTheOutputHangs() {
        var lifecycle = running()
        _ = lifecycle.handle(.engineStopped)
        for request in 3...7 {
            XCTAssertNil(tick(&lifecycle, 2))
            XCTAssertEqual(lifecycle.handle(.routeChanged), .start(request: request, fromScratch: false))
            if request == 6 { break }
        }
        let replacement = tick(&lifecycle, 1000)
        XCTAssertEqual(replacement?.second, 2)
        XCTAssertEqual(replacement?.command, .start(request: 7, fromScratch: false, onNewOutput: true))
    }

    func testAnswerToAnOlderStartShowsThatTheOutputDoesNotHang() {
        var lifecycle = running()
        _ = lifecycle.handle(.engineStopped)
        _ = lifecycle.handle(.engineStopped)
        for _ in 0..<5 {
            XCTAssertNil(tick(&lifecycle, OutputLifecycle.answerTimeout - 1))
            XCTAssertNil(lifecycle.startFinished(request: 2, succeeded: true))
        }
        XCTAssertEqual(lifecycle.state, .starting)
        XCTAssertNil(lifecycle.startFinished(request: 3, succeeded: true))
        XCTAssertEqual(lifecycle.state, .running)
    }

    /// A check that hangs is no reason to stop using a stream that still plays.
    func testHangingCheckKeepsAStreamThatStillPlays() {
        var lifecycle = running()
        _ = lifecycle.handle(.routeChanged)
        let replacement = tick(&lifecycle, 1000, isWorking: true)
        XCTAssertEqual(replacement?.command, .start(request: 3, fromScratch: false, onNewOutput: true))
        XCTAssertEqual(lifecycle.state, .running)
    }
}
