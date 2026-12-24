import XCTest

/// (accessibility id, spoken text = accessibility label) for every cue, in on-screen
/// order: 起 (↑) on top, 左 (←) | 右 (→) in the middle, 没球 (空) | 白球 (●) at the bottom.
private let cues: [(String, String)] = [
    ("cue.justRight", "起"),
    ("cue.left", "左"), ("cue.right", "右"),
    ("cue.noBall", "没球"), ("cue.whiteBall", "白球"),
]

@MainActor
final class SmokeUITests: XCTestCase {

    func testFiveCueButtonsSpeakTheirText() {
        let app = launch(["-uiTesting"], dark: false)

        assertChromeAndButtonsVisible(app)

        let status = statusElement(app)
        XCTAssertEqual(status.label, "音频状态：静音测试")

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
        takeScreenshot(dark: false, extraArguments: [], name: "simulator-screen")
    }

    func testScreenshotDark() {
        takeScreenshot(dark: true, extraArguments: [], name: "dark-simulator-screen")
    }

    /// Largest accessibility text size; the app caps Dynamic Type at accessibility2,
    /// so nothing may be clipped or pushed off screen. Exported as screen-ax.png.
    func testScreenshotLargeText() {
        takeScreenshot(
            dark: false,
            extraArguments: ["-UIPreferredContentSizeCategoryName", "UIContentSizeCategoryAccessibilityExtraExtraExtraLarge"],
            name: "ax-simulator-screen"
        )
    }

    /// Best-effort home screen shot for eyeballing the icon (exported as screen-home.png).
    /// No assertions: the icon may be on another home screen page.
    func testHomeScreen() {
        _ = launch(["-silentAudio"], dark: false)
        continueAfterFailure = true
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = springboard.wait(for: .runningForeground, timeout: 10)
        _ = springboard.icons.firstMatch.waitForExistence(timeout: 10)
        attachScreenshot(name: "home-screen")
    }

    // MARK: Helpers

    private func takeScreenshot(dark: Bool, extraArguments: [String], name: String) {
        let app = launch(["-silentAudio"] + extraArguments, dark: dark)

        assertChromeAndButtonsVisible(app)
        XCTAssertEqual(statusElement(app).label, "音频状态：静音测试")
        XCTAssertFalse(app.staticTexts["lastSpoken"].exists)
        assertLayout(app)

        attachScreenshot(name: name)
        XCUIDevice.shared.appearance = .light
    }

    /// Every test sets the appearance itself, so a failed dark test cannot leak
    /// dark mode into the next one.
    private func launch(_ arguments: [String], dark: Bool) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func attachScreenshot(name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The capsule is a combined accessibility element whose XCUI type is not
    /// guaranteed, so it is looked up by identifier across all element types.
    private func statusElement(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "audio.status").firstMatch
    }

    private func gameElement(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mini.game").firstMatch
    }

    private func assertChromeAndButtonsVisible(_ app: XCUIApplication) {
        XCTAssertTrue(statusElement(app).waitForExistence(timeout: 10), "audio.status missing")
        XCTAssertTrue(gameElement(app).waitForExistence(timeout: 10), "mini.game missing")
        for (id, text) in cues {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(id) missing")
            XCTAssertTrue(button.isHittable, "\(id) not hittable")
            // Icon-only buttons must still expose the spoken word to VoiceOver.
            XCTAssertEqual(button.label, text, "\(id) accessibility label")
        }
    }

    /// CI-enforced layout: everything on screen, big buttons with side margins, status above
    /// the mini-game above the grid, and the grid not filling the screen.
    private func assertLayout(_ app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        let status = statusElement(app).frame
        XCTAssertTrue(window.contains(status), "status \(status) outside window \(window)")

        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        for (id, _) in cues {
            let frame = app.buttons[id].frame
            XCTAssertTrue(window.contains(frame), "\(id) \(frame) outside window \(window)")
            XCTAssertGreaterThanOrEqual(frame.height, 100, "\(id) too short: \(frame)")
            XCTAssertGreaterThanOrEqual(frame.minX, window.minX + 16, "\(id) touches the left edge: \(frame)")
            XCTAssertLessThanOrEqual(frame.maxX, window.maxX - 16, "\(id) touches the right edge: \(frame)")
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
        }
        XCTAssertLessThanOrEqual(status.maxY, top, "status \(status) overlaps the buttons (top \(top))")
        XCTAssertLessThanOrEqual(bottom - top, 0.75 * window.height, "grid fills the screen: \(top)...\(bottom)")

        // The mini-game in between: large enough to be taken for the main thing, and not in the
        // way of a button.
        let game = gameElement(app).frame
        XCTAssertTrue(window.contains(game), "game \(game) outside window \(window)")
        XCTAssertLessThanOrEqual(status.maxY, game.minY, "game \(game) overlaps the status \(status)")
        XCTAssertLessThanOrEqual(game.maxY, top, "game \(game) overlaps the buttons (top \(top))")
        XCTAssertGreaterThanOrEqual(game.height, 110, "game too low: \(game)")
        XCTAssertGreaterThanOrEqual(game.width, 0.9 * app.buttons["cue.justRight"].frame.width, "game too narrow: \(game)")

        // Grid order: 起 on top, 左 | 右 in the middle, 没球 | 白球 at the bottom.
        let up = app.buttons["cue.justRight"].frame
        let left = app.buttons["cue.left"].frame
        let right = app.buttons["cue.right"].frame
        let noBall = app.buttons["cue.noBall"].frame
        let whiteBall = app.buttons["cue.whiteBall"].frame
        XCTAssertLessThanOrEqual(status.maxY, up.minY, "status \(status) not above justRight \(up)")
        XCTAssertLessThanOrEqual(up.maxY, left.minY, "justRight \(up) not above left \(left)")
        XCTAssertLessThanOrEqual(up.maxY, right.minY, "justRight \(up) not above right \(right)")
        XCTAssertEqual(left.midY, right.midY, accuracy: 1, "left \(left) and right \(right) not in one row")
        XCTAssertLessThanOrEqual(left.maxX, right.minX, "left \(left) not left of right \(right)")
        XCTAssertLessThanOrEqual(max(left.maxY, right.maxY), noBall.minY, "noBall \(noBall) not below left/right")
        XCTAssertLessThanOrEqual(max(left.maxY, right.maxY), whiteBall.minY, "whiteBall \(whiteBall) not below left/right")
        XCTAssertEqual(noBall.midY, whiteBall.midY, accuracy: 1, "noBall \(noBall) and whiteBall \(whiteBall) not in one row")
        XCTAssertLessThanOrEqual(noBall.maxX, whiteBall.minX, "noBall \(noBall) not left of whiteBall \(whiteBall)")
    }
}
