import XCTest
@testable import DigBall

@MainActor
final class MockSpeechEngine: SpeechEngine {
    enum Call: Equatable { case stop, play(Cue) }

    private(set) var calls: [Call] = []
    private(set) var status: AudioStatus
    var onStatusChange: (@MainActor (AudioStatus) -> Void)?

    init(status: AudioStatus = .preparing(rendered: 0, total: 5)) { self.status = status }

    func stop() { calls.append(.stop) }
    func play(_ cue: Cue) { calls.append(.play(cue)) }

    /// Simulates the engine publishing a new status.
    func emit(_ newStatus: AudioStatus) {
        status = newStatus
        onStatusChange?(newStatus)
    }
}

@MainActor
final class CuePlayerTests: XCTestCase {
    func testEachCueStopsThenPlays() {
        let expected: [(Cue, String)] = [
            (.left, "左"), (.right, "右"), (.justRight, "正好"), (.noBall, "没球"), (.whiteBall, "白球"),
        ]
        XCTAssertEqual(expected.map { $0.0 }, Cue.allCases)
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

    func testMirrorsInitialEngineStatus() {
        let engine = MockSpeechEngine(status: .preparing(rendered: 2, total: 5))
        let player = CuePlayer(engine: engine)
        XCTAssertEqual(player.audioStatus, .preparing(rendered: 2, total: 5))
    }

    func testForwardsStatusChanges() {
        let engine = MockSpeechEngine()
        let player = CuePlayer(engine: engine)
        engine.emit(.preparing(rendered: 3, total: 5))
        XCTAssertEqual(player.audioStatus, .preparing(rendered: 3, total: 5))
        engine.emit(.ready(total: 5))
        XCTAssertEqual(player.audioStatus, .ready(total: 5))
        engine.emit(.fallback)
        XCTAssertEqual(player.audioStatus, .fallback)
    }

    func testPlayDoesNotChangeStatus() {
        let engine = MockSpeechEngine(status: .ready(total: 5))
        let player = CuePlayer(engine: engine)
        for cue in Cue.allCases { player.play(cue) }
        XCTAssertEqual(player.audioStatus, .ready(total: 5))
    }

    func testSilentEngineReportsSilent() {
        let engine = SilentSpeechEngine()
        XCTAssertEqual(engine.status, .silent)
        let player = CuePlayer(engine: engine)
        XCTAssertEqual(player.audioStatus, .silent)
        player.play(.whiteBall)
        XCTAssertEqual(player.audioStatus, .silent)
        XCTAssertEqual(player.lastSpoken, "白球")
    }
}
