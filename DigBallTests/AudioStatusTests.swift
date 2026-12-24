import XCTest
@testable import DigBall

final class AudioStatusTests: XCTestCase {
    private func derive(
        rendered: Int, failed: Int = 0, connected: Bool, running: Bool, timedOut: Bool = false
    ) -> AudioStatus {
        AudioStatus.derive(
            total: 5, rendered: rendered, failed: failed,
            connected: connected, engineRunning: running, timedOut: timedOut
        )
    }

    func testDeriveRules() {
        XCTAssertEqual(derive(rendered: 0, connected: false, running: false), .preparing(rendered: 0, total: 5))
        XCTAssertEqual(derive(rendered: 3, connected: true, running: true), .preparing(rendered: 3, total: 5))
        XCTAssertEqual(derive(rendered: 5, connected: true, running: true), .ready(total: 5))
        XCTAssertEqual(derive(rendered: 5, connected: true, running: false), .fallback)
        XCTAssertEqual(derive(rendered: 4, failed: 1, connected: true, running: true), .fallback)
        XCTAssertEqual(derive(rendered: 2, connected: true, running: false), .fallback)
        XCTAssertEqual(derive(rendered: 3, connected: true, running: true, timedOut: true), .fallback)
        XCTAssertEqual(derive(rendered: 5, connected: true, running: true, timedOut: true), .ready(total: 5))
        XCTAssertEqual(derive(rendered: 0, failed: 1, connected: false, running: false), .fallback)
    }

    /// An old failure must not outlive its cause: with every cue there and the output running,
    /// every press is fast.
    func testReadyWinsOverWhateverWentWrongBefore() {
        XCTAssertEqual(derive(rendered: 5, failed: 1, connected: true, running: true), .ready(total: 5))
        XCTAssertEqual(derive(rendered: 5, failed: 5, connected: true, running: true, timedOut: true), .ready(total: 5))
        XCTAssertEqual(derive(rendered: 5, failed: 1, connected: true, running: false), .fallback)
    }

    func testDeriveFromTheOutputState() {
        func derive(
            _ output: OutputLifecycle.State, rendered: Int = 5, failed: Int = 0, timedOut: Bool = true
        ) -> AudioStatus {
            AudioStatus.derive(total: 5, rendered: rendered, failed: failed, output: output, timedOut: timedOut)
        }
        XCTAssertEqual(derive(.running), .ready(total: 5))
        XCTAssertEqual(derive(.failed), .fallback)
        // Back from the background or a route change: not ready yet, but nothing is wrong either.
        XCTAssertEqual(derive(.starting), .preparing(rendered: 5, total: 5))
        XCTAssertEqual(derive(.stopped), .preparing(rendered: 5, total: 5))
        // The watchdog counts for as long as a cue is missing.
        XCTAssertEqual(derive(.running, rendered: 3), .fallback)
        XCTAssertEqual(derive(.running, rendered: 3, timedOut: false), .preparing(rendered: 3, total: 5))
        XCTAssertEqual(derive(.starting, rendered: 0, timedOut: false), .preparing(rendered: 0, total: 5))
        XCTAssertEqual(derive(.running, rendered: 4, failed: 1, timedOut: false), .fallback)
    }

    func testTitles() {
        XCTAssertEqual(AudioStatus.preparing(rendered: 3, total: 5).title, "准备中 3/5")
        XCTAssertEqual(AudioStatus.ready(total: 5).title, "已就绪 5/5")
        XCTAssertEqual(AudioStatus.fallback.title, "回退语音")
        XCTAssertEqual(AudioStatus.silent.title, "静音测试")
    }

    func testAccessibilityLabels() {
        XCTAssertEqual(AudioStatus.silent.accessibilityLabel, "音频状态：静音测试")
        XCTAssertEqual(AudioStatus.ready(total: 5).accessibilityLabel, "音频状态：已就绪 5/5")
    }

    func testSymbolsAreDistinct() {
        let all: [AudioStatus] = [.preparing(rendered: 0, total: 5), .ready(total: 5), .fallback, .silent]
        let symbols = all.map { $0.symbolName }
        XCTAssertEqual(Set(symbols).count, all.count)
        XCTAssertFalse(symbols.contains(""))
    }
}
