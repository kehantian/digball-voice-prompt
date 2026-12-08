import XCTest
@testable import DigBall

final class TouchGuardTests: XCTestCase {
    func testOnlyFirstEventOfATouchBegins() {
        var touch = TouchGuard()
        XCTAssertTrue(touch.begin())
        XCTAssertFalse(touch.begin())  // finger moved, or slid off and back on
        XCTAssertFalse(touch.begin())
    }

    func testEndAllowsTheNextTouch() {
        var touch = TouchGuard()
        XCTAssertTrue(touch.begin())
        touch.end()
        XCTAssertTrue(touch.begin())
    }

    func testEndWithoutBeginIsHarmless() {
        var touch = TouchGuard()
        touch.end()
        XCTAssertFalse(touch.isActive)
        XCTAssertTrue(touch.begin())
    }
}
