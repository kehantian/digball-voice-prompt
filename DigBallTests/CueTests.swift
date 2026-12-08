import XCTest
@testable import DigBall

final class CueTests: XCTestCase {
    func testExactlyFiveCuesInOrder() {
        XCTAssertEqual(Cue.allCases, [.left, .right, .justRight, .noBall, .whiteBall])
    }

    func testTitlesAndSpokenTexts() {
        XCTAssertEqual(Cue.allCases.map { $0.title }, ["左", "右", "正好", "没球", "白球"])
        for cue in Cue.allCases {
            XCTAssertEqual(cue.spokenText, cue.title)
        }
        XCTAssertEqual(Cue.whiteBall.spokenText, "白球")
    }

    func testAccessibilityIdentifiers() {
        let ids = Cue.allCases.map { $0.accessibilityID }
        XCTAssertEqual(ids, ["cue.left", "cue.right", "cue.justRight", "cue.noBall", "cue.whiteBall"])
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testOnlyWhiteBallHasSymbol() {
        for cue in Cue.allCases {
            if cue == .whiteBall {
                XCTAssertNotNil(cue.symbolName)
            } else {
                XCTAssertNil(cue.symbolName, "\(cue) should have no symbol")
            }
        }
    }
}
