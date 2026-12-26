import XCTest

/// The whole way of the button on a simulated iPhone: Tether's Version pop-up, iOS's question, a-Shell mini, the
/// helper, siboot's page. The last step, siboot putting Tether on the iPhone, needs a real one.
@MainActor
final class Renew: XCTestCase {
    private var shell: XCUIApplication {
        XCUIApplication(bundleIdentifier: Walker.env["ASHELL"] ?? "AsheKube.app.a-Shell-mini")
    }

    private func press(_ w: Walker, _ name: String) {
        w.tab("Band")
        w.top()
        guard w.tap("Version") else { return }
        w.picture("\(name)-version")
        guard w.tap("Renew Tether", scrolls: 4, quiet: true) || w.tap("Start again", scrolls: 4, quiet: true)
                || w.tap("Install build", scrolls: 4) else { return }
        w.pause(1)
        w.picture("\(name)-asked")
        w.alerts()
    }

    private func watch(_ w: Walker, _ name: String, seconds: Int, every: Double = 4) {
        for i in 0..<Int(Double(seconds) / every) {
            w.picture("\(name)-\(String(format: "%02d", i))")
            w.pause(every)
        }
        w.note("\(name): a-Shell mini is in state \(shell.state.rawValue), Tether in \(w.app.state.rawValue)")
        let page = shell.webViews.allElementsBoundByIndex.map { view in
            view.staticTexts.allElementsBoundByIndex.prefix(60).map(\.label).joined(separator: " | ")
        }
        w.note("\(name): on its page: \(page.joined(separator: " || "))")
    }

    func testRenew() {
        continueAfterFailure = true
        let w = Walker("renew")
        w.start()
        press(w, "1-first")
        watch(w, "1-first", seconds: 100)

        // Back to Tether while siboot is open: the button says it's at work.
        w.app.activate()
        w.pause(2)
        w.picture("2-back-in-tether")
        if w.app.buttons["Done"].firstMatch.exists { w.app.buttons["Done"].firstMatch.tap() }
        press(w, "2-again")
        watch(w, "2-again", seconds: 24)

        // As the steps say: a-Shell mini swiped away, then the button.
        shell.terminate()
        w.pause(1)
        w.app.activate()
        w.pause(2)
        if w.app.buttons["Done"].firstMatch.exists { w.app.buttons["Done"].firstMatch.tap() }
        press(w, "3-after-swipe")
        watch(w, "3-after-swipe", seconds: 60)
    }
}
