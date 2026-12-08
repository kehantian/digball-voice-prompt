import XCTest
@testable import DigBall

@MainActor
final class MockSpeechEngine: SpeechEngine {
    enum Call: Equatable {
        case stop
        case speak(String)
    }

    private(set) var calls: [Call] = []

    func stop() { calls.append(.stop) }
    func speak(_ text: String) { calls.append(.speak(text)) }
}

@MainActor
final class CuePlayerTests: XCTestCase {
    func testEachCueStopsThenSpeaksItsText() {
        let expected: [(Cue, String)] = [(.left, "左"), (.right, "右"), (.justRight, "正好"), (.noBall, "没球")]
        for (cue, text) in expected {
            let engine = MockSpeechEngine()
            let player = CuePlayer(engine: engine)
            player.play(cue)
            XCTAssertEqual(engine.calls, [.stop, .speak(text)])
            XCTAssertEqual(player.lastSpoken, text)
        }
    }

    func testSecondCueInterruptsFirst() {
        let engine = MockSpeechEngine()
        let player = CuePlayer(engine: engine)
        player.play(.left)
        player.play(.right)
        XCTAssertEqual(engine.calls, [.stop, .speak("左"), .stop, .speak("右")])
    }
}
