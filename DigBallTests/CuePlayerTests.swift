import XCTest
@testable import DigBall

@MainActor
final class MockSpeechEngine: SpeechEngine {
    enum Call: Equatable { case stop, play(Cue) }

    private(set) var calls: [Call] = []

    func stop() { calls.append(.stop) }
    func play(_ cue: Cue) { calls.append(.play(cue)) }
}

@MainActor
final class CuePlayerTests: XCTestCase {
    func testEachCueStopsThenPlays() {
        let expected: [(Cue, String)] = [(.left, "左"), (.right, "右"), (.justRight, "正好"), (.noBall, "没球"), (.whiteBall, "白球")]
        for (cue, text) in expected {
            let engine = MockSpeechEngine()
            let player = CuePlayer(engine: engine)
            player.play(cue)
            XCTAssertEqual(engine.calls, [.stop, .play(cue)])
            XCTAssertEqual(player.lastSpoken, text)
        }
    }

    func testSecondCueInterruptsFirst() {
        let engine = MockSpeechEngine()
        let player = CuePlayer(engine: engine)
        player.play(.left)
        player.play(.right)
        XCTAssertEqual(engine.calls, [.stop, .play(.left), .stop, .play(.right)])
    }
}
