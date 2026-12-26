import XCTest

/// Every screen of Tether with made-up data, top to bottom.
@MainActor
final class Tour: XCTestCase {
    func testLight() { today("light") }
    func testLightHealth() { health("light") }
    func testLightBand() { band("light") }
    // The iPhone itself is set to dark before these (tools/sim/device.sh).
    func testDark() { today("dark") }
    func testDarkHealth() { health("dark") }
    func testDarkBand() { band("dark") }
    func testLargeText() { today("large", large: true) }
    func testLargeTextHealth() { health("large", large: true) }
    func testLargeTextBand() { band("large", large: true) }

    /// Today at the largest text size, down and up again a few times: where Tether once hung.
    func testLargeTodayScroll() {
        continueAfterFailure = true
        let w = Walker("scroll-\(Walker.env["TODAY"] ?? "as-it-is")")
        w.start(largeText: true)
        for round in 1...3 {
            w.pages("today-\(round)", most: 14)
            w.top()
        }
        w.alive("scrolling Today")
    }

    private func today(_ prefix: String, large: Bool = false) {
        continueAfterFailure = true
        let w = Walker("\(prefix)-today")
        w.start(largeText: large)
        w.pages("today")
        w.top()
        w.visit("Activity", as: "steps") {
            w.top()
            for period in ["Week", "Month"] where w.tap(period, scrolls: 0, quiet: true) { w.pages("steps-\(period)", most: 3); w.top() }
        }
        w.top()
        w.visit("Heart rate", as: "heart") {
            w.top()
            if w.tap("Previous", scrolls: 1, quiet: true) { w.picture("heart-day-before") }
        }
        w.top()
        w.visit("Sleep", as: "sleep") {
            w.top()
            if w.tap("Previous", scrolls: 1, quiet: true) { w.pages("sleep-night-before", most: 4) }
        }
        w.top()
        w.visit("Blood oxygen", as: "oxygen")
        w.top()
        w.visit("Stress", as: "stress")
        w.top()
        w.visit("Watch face", as: "watch-face")
    }

    private func health(_ prefix: String, large: Bool = false) {
        continueAfterFailure = true
        let w = Walker("\(prefix)-health")
        w.start(largeText: large)
        w.tab("Health")
        w.pages("health", most: 14)
        w.top()
        w.visit("Health status", as: "profile", most: 14)
        w.top()
        if w.tap("This week", quiet: true) || w.tap("Last week") {
            w.pages("week-report", most: 12)
            w.top()
            if w.tap("Previous", scrolls: 1, quiet: true) { w.pages("week-before", most: 3) }
            w.back()
        }
        w.top()
        w.visit("Sleep habits", as: "sleep-habits")
        w.top()
        if w.tap("See all") {
            w.pages("workouts", most: 4)
            w.top()
            if w.tap("Walk", quiet: true) || w.tap("Run", quiet: true) {
                w.pages("workout")
                w.back()
            }
            w.back()
        }
        w.top()
        if w.tap("Report for your doctor") {
            w.pause(3)
            w.pages("doctor-report", most: 7)
            w.back()
        }
        w.top()
        if w.tap("How did I sleep", quiet: true) || w.tap("sleep?", quiet: true) || w.tap("?", quiet: true) {
            w.pages("ask-answer", most: 2)
        }
        let field = w.app.textFields.firstMatch
        if field.exists {
            field.tap()
            field.typeText("How is my heart rate this week")
            w.picture("ask-typing")
            w.app.buttons["Ask"].firstMatch.tap()
            w.pause(1)
            w.picture("ask-typed-answer")
        }
        w.alive("health")
    }

    private func band(_ prefix: String, large: Bool = false) {
        continueAfterFailure = true
        let w = Walker("\(prefix)-band")
        w.start(largeText: large)
        w.tab("Band")
        w.pages("band")
        w.top()
        w.visit("Watch face", as: "faces")
        w.top()
        w.visit("Notifications", as: "notifications", most: 14)
        w.top()
        if w.tap("Permissions", scrolls: 6, quiet: true) {
            w.pages("permissions", most: 3)
            w.back()
        }
        w.top()
        if w.tap("Version") {
            w.pages("version", most: 5)
            if w.tap("All the steps", scrolls: 3, quiet: true) || w.tap("If it doesn", scrolls: 3, quiet: true) {
                w.pages("version-help", most: 4)
            }
            w.app.buttons["Done"].firstMatch.tap()
            w.pause(1)
        }
        w.top()
        if w.tap("Help and data") {
            w.pages("help", most: 4)
            for (words, name) in [("If it won", "connect-help"), ("Log", "log"), ("Backup", "backup"),
                                  ("Apple Health", "apple-health")] {
                w.top()
                w.visit(words, as: name, most: 6)
            }
            w.top()
            for (words, name) in [("Delete health data", "delete"), ("Forget band", "forget")] {
                if w.tap(words) {
                    w.picture("ask-\(name)")
                    // Closes the question without answering it.
                    w.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
                    w.pause(1)
                }
            }
            w.back()
        }
    }

    /// The first start: the guide, then the empty app without a band.
    func testFirstStart() {
        continueAfterFailure = true
        let w = Walker("first")
        w.start(seed: false, band: false, profile: false, onboarded: false)
        w.pages("welcome", most: 3)
        w.tap("Get started")
        w.pause(2)
        w.alerts()
        w.pages("permissions", most: 3)
        w.tap("Continue")
        w.pages("band", most: 3)
        if !w.tap("Set up later", quiet: true) { w.tap("Continue") }
        w.pages("notifications", most: 12)
        if !w.tap("Set up later", quiet: true) { w.tap("Continue") }
        w.pages("done", most: 3)
        w.tap("Open Tether")
        w.pages("today-empty", most: 3)
        w.tab("Health")
        w.pages("health-empty", most: 6)
        w.tab("Band")
        w.pages("band-empty", most: 5)
    }

    /// The Shortcuts, music and weather parts, and the picture the reminder's tap opens.
    func testWithoutData() {
        continueAfterFailure = true
        let w = Walker("nodata")
        w.start(seed: false, band: true, profile: false)
        w.pages("today", most: 3)
        w.tab("Health")
        w.pages("health", most: 6)
        w.top()
        w.visit("Report for your doctor", as: "report", most: 3)
    }
}
