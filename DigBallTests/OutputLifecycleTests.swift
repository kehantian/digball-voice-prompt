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
            .mediaServicesReset, .pressWithoutStream, .retry(request: 2),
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

    // MARK: Failed starts

    func testFailedStartIsRetriedAFewTimesOnly() {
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
}
