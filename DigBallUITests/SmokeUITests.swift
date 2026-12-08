import XCTest

@MainActor
final class SmokeUITests: XCTestCase {
    func testFourCueButtonsSpeakTheirText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()

        let cues = [("cue.left", "左"), ("cue.right", "右"), ("cue.justRight", "正好"), ("cue.noBall", "没球")]

        for (id, _) in cues {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(id) missing")
            XCTAssertTrue(button.isHittable, "\(id) not hittable")
        }

        let lastSpoken = app.staticTexts["lastSpoken"]
        XCTAssertTrue(lastSpoken.waitForExistence(timeout: 5))

        for (id, text) in cues {
            app.buttons[id].tap()
            let matches = expectation(
                for: NSPredicate(format: "label == %@", text),
                evaluatedWith: lastSpoken
            )
            wait(for: [matches], timeout: 5)
        }
    }
}
