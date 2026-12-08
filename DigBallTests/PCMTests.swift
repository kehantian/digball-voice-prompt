import XCTest
@testable import DigBall

final class PCMTests: XCTestCase {
    func testEmptyHasNoSilence() {
        XCTAssertEqual(PCM.leadingSilenceCount([]), 0)
    }

    func testAllSilentReturnsCount() {
        XCTAssertEqual(PCM.leadingSilenceCount([0, 0.001, -0.001]), 3)
    }

    func testLoudFirstSampleReturnsZero() {
        XCTAssertEqual(PCM.leadingSilenceCount([0.5, 0, 0]), 0)
    }

    func testFindsFirstLoudSampleIncludingNegative() {
        XCTAssertEqual(PCM.leadingSilenceCount([0, 0.004, -0.3, 0.2]), 2)
    }

    func testCustomThreshold() {
        XCTAssertEqual(PCM.leadingSilenceCount([0.05, 0.2], threshold: 0.1), 1)
    }
}
