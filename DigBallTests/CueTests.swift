import XCTest
@testable import DigBall

final class CueTests: XCTestCase {
    func testExactlyFiveCuesInOrder() {
        XCTAssertEqual(Cue.allCases, [.left, .right, .justRight, .noBall, .whiteBall])
    }

    func testSpokenTexts() {
        XCTAssertEqual(Cue.allCases.map { $0.spokenText }, ["左", "右", "起", "没球", "白球"])
        XCTAssertEqual(Cue.whiteBall.spokenText, "白球")
    }

    func testAccessibilityIdentifiers() {
        let ids = Cue.allCases.map { $0.accessibilityID }
        XCTAssertEqual(ids, ["cue.left", "cue.right", "cue.justRight", "cue.noBall", "cue.whiteBall"])
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    /// Tiny (KT: 把三个箭头搞得非常小), so that they are not taken for cues.
    func testDisplays() {
        XCTAssertEqual(Cue.justRight.display, .symbol("arrow.up", size: 12))
        XCTAssertEqual(Cue.left.display, .symbol("arrow.left", size: 12))
        XCTAssertEqual(Cue.right.display, .symbol("arrow.right", size: 12))
        XCTAssertEqual(Cue.noBall.display, .text("空", size: 15))
        XCTAssertEqual(Cue.whiteBall.display, .symbol("circle.fill", size: 12))
    }

    /// Only 没球 shows text, and its visible text differs from what is spoken.
    func testOnlyNoBallShowsText() {
        for cue in Cue.allCases {
            if case .text = cue.display {
                XCTAssertEqual(cue, .noBall, "\(cue) should be symbol-only")
            } else {
                XCTAssertNotEqual(cue, .noBall)
            }
        }
        XCTAssertNotEqual(Cue.noBall.display, .text(Cue.noBall.spokenText, size: 15))
    }
}
