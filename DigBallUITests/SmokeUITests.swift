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
            let matches = expectation(for: NSPredicate(format: "label == %@", text), evaluatedWith: lastSpoken)
            wait(for: [matches], timeout: 5)
        }

        // A second tap on an already-used button must play again (touch guard was reset).
        app.buttons["cue.left"].tap()
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "左"), evaluatedWith: lastSpoken)], timeout: 5)
    }

    /// Real UI (no lastSpoken label), silent audio, light appearance. CI exports the
    /// attachment named `simulator-screen` as screen.png.
    func testScreenshotLight() {
        takeScreenshot(dark: false, name: "simulator-screen")
    }

    func testScreenshotDark() {
        takeScreenshot(dark: true, name: "dark-simulator-screen")
    }

    private func takeScreenshot(dark: Bool, name: String) {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio"]
        app.launch()

        for cue in ["cue.left", "cue.right", "cue.justRight", "cue.noBall"] {
            let button = app.buttons[cue]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(cue) missing")
            XCTAssertTrue(button.isHittable, "\(cue) not hittable")
        }
        XCTAssertFalse(app.staticTexts["lastSpoken"].exists)

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        XCUIDevice.shared.appearance = .light
    }
}
