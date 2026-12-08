import XCTest
@testable import DigBall

final class CueTests: XCTestCase {
    func testExactlyFourCuesInOrder() {
        XCTAssertEqual(Cue.allCases, [.left, .right, .justRight, .noBall])
    }

    func testTitlesAndSpokenTexts() {
        XCTAssertEqual(Cue.allCases.map { $0.title }, ["左", "右", "正好", "没球"])
        for cue in Cue.allCases {
            XCTAssertEqual(cue.spokenText, cue.title)
        }
    }

    func testAccessibilityIdentifiers() {
        let ids = Cue.allCases.map { $0.accessibilityID }
        XCTAssertEqual(ids, ["cue.left", "cue.right", "cue.justRight", "cue.noBall"])
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}
