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
    /// The owner's own time zone, half an hour off the full ones, with their region's formats; then a 24-hour clock.
    func testIndia() { today("india", in: .india) }
    func testIndiaHealth() { health("india", in: .india) }
    func testIndiaBand() { band("india", in: .india) }
    func testGermany() { today("germany", in: .germany) }
    func testGermanyHealth() { health("germany", in: .germany) }

    /// Today at the largest text size, down and up again a few times: where Tether once hung.
    func testLargeTodayScroll() {
        continueAfterFailure = true
        let w = Walker("scroll")
        w.start(largeText: true)
        for round in 1...3 {
            w.pages("today-\(round)", most: 14)
            w.top()
        }
        w.alive("scrolling Today")
    }

    private func today(_ prefix: String, large: Bool = false, in place: Walker.Place? = nil) {
        continueAfterFailure = true
        let w = Walker("\(prefix)-today")
        w.place = place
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

    private func health(_ prefix: String, large: Bool = false, in place: Walker.Place? = nil) {
        continueAfterFailure = true
        let w = Walker("\(prefix)-health")
        w.place = place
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

    private func band(_ prefix: String, large: Bool = false, in place: Walker.Place? = nil) {
        continueAfterFailure = true
        let w = Walker("\(prefix)-band")
        w.place = place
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

    /// "Keep Tether running" with its choice for Low Power Mode: as it comes, switched off, and after a new start.
    func testKeepRunning() {
        continueAfterFailure = true
        for (name, large) in [("keep", false), ("keep-large", true)] {
            let w = Walker(name)
            let row = w.app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Pause in Low Power Mode")).firstMatch
            w.start(largeText: large, with: ["SIM_KEEP": "1"])
            w.tab("Band")
            // A tap on the words only brings the row into view; the switch itself is at its right end.
            guard w.tap("Pause in Low Power Mode", kinds: [.switch]) else { continue }
            w.picture("as-it-comes")
            w.note("at first: \(row.value ?? "?"), read out as: \(row.label)")
            XCTAssertEqual(row.value as? String, "1", "on at first")
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            w.pause(1)
            w.picture("goes-on")
            w.note("after a tap: \(row.value ?? "?"), read out as: \(row.label)")
            XCTAssertEqual(row.value as? String, "0", "off after a tap")
            w.start(clean: false, largeText: large, with: ["SIM_KEEP": "1"])
            w.tab("Band")
            guard w.tap("Pause in Low Power Mode", kinds: [.switch]) else { continue }
            w.picture("after-a-new-start")
            w.note("after a new start: \(row.value ?? "?")")
            XCTAssertEqual(row.value as? String, "0", "still off after a new start")
        }
    }

    // MARK: States that take a real band, a long wait or a certain day to see

    func testBandStates() {
        continueAfterFailure = true
        let w = Walker("states-band")
        for state in ["away", "bluetooth-off", "bluetooth-refused", "failed", "connecting", "setting-up", "searching",
                      "none-found", "syncing", "sync-failed", "low", "charging"] {
            w.start(with: ["SIM_STATE": state])
            w.pause(1)
            w.picture("\(state)-today")
            w.tab("Band")
            w.pages("\(state)-band", most: 2)
        }
        for state in ["relay-working", "relay-failed", "relay-waiting", "relay-unshown"] {
            w.start(with: ["SIM_STATE": state])
            w.tab("Band")
            w.pause(1)
            w.picture("\(state)-band")
            if w.tap("Notifications") { w.pages("\(state)-notifications", most: 3) }
        }
        for state in ["faces-failed", "faces-unknown"] {
            w.start(with: ["SIM_STATE": state])
            w.tab("Band")
            if w.tap("Watch face") { w.pages(state, most: 5) }
        }
    }

    func testInstallStates() {
        continueAfterFailure = true
        let w = Walker("states-install")
        for (name, more) in [("update", ["SIM_UPDATE": "99", "SIM_END": "7000"]), ("ends-soon", ["SIM_END": "1500"]),
                             ("ended-before", ["SIM_END": "-30"]), ("ends-now", ["SIM_END": "0.4"]),
                             ("fine", ["SIM_END": "9000"])] {
            w.start(with: more)
            if name == "ends-now" { w.pause(30) }
            w.picture("\(name)-today")
            w.tab("Band")
            w.pause(1)
            if w.tap("Version") { w.pages("\(name)-version", most: 4) }
        }
        for way in ["on", "off", "stopped", "siboot"] {
            w.start(with: ["SIM_HEALTH": way])
            w.tab("Band")
            if w.tap("Help and data") {
                w.pages("health-\(way)-help", most: 2)
                w.top()
                if w.tap("Apple Health") { w.pages("health-\(way)", most: 4) }
            }
        }
        for way in ["on", "earlier", "failed"] {
            w.start(with: ["SIM_BACKUP": way])
            w.tab("Band")
            if w.tap("Help and data"), w.tap("Backup") { w.pages("backup-\(way)", most: 4) }
        }
    }

    /// The band last synced 3 days ago, a day with only a nap, the first hours with a band, and a year of data.
    func testDataStates() {
        continueAfterFailure = true
        let w = Walker("states-data")
        for data in ["stale", "nap", "first", "year"] {
            let begun = Date()
            w.start(data: data)
            w.note("\(data): in front after \(Int(Date().timeIntervalSince(begun))) s")
            w.pages("\(data)-today", most: 6)
            for (words, name) in [("Activity", "steps"), ("Heart rate", "heart"), ("Sleep", "sleep")] {
                w.top()
                if w.tap(words, scrolls: 6, quiet: true) {
                    w.pages("\(data)-\(name)", most: 5)
                    if name == "steps", data == "year" {
                        for period in ["Month", "Year"] {
                            w.top()
                            if w.tap(period, scrolls: 0, quiet: true) { w.pause(1); w.picture("year-steps-\(period)") }
                        }
                    }
                    w.back()
                }
            }
            w.tab("Health")
            w.pages("\(data)-health", most: 10)
            w.top()
            if w.tap("This week", scrolls: 5, quiet: true) || w.tap("Last week", scrolls: 5, quiet: true) {
                w.pages("\(data)-week", most: 6)
                w.back()
            }
            w.top()
            if w.tap("Report for your doctor", quiet: true) {
                w.pause(3)
                w.pages("\(data)-report", most: 4)
                w.back()
            }
        }
    }

    // MARK: Apple Health, and the update from build 41

    private func appleHealthPage(_ w: Walker) {
        w.tab("Band")
        if w.tap("Help and data") { w.tap("Apple Health") }
        w.pause(1)
    }

    /// The app reads back what it wrote into Apple Health, and writes down how it compares (App/SimHealth.swift).
    private func readBack(_ w: Walker, _ name: String) {
        w.start(seed: false, clean: false, with: ["SIM_HEALTH": "on", "SIM_READ_HEALTH": name])
        w.wait(for: "Read back", 40)
        w.picture("read-back-\(name)")
    }

    /// Turns the copy into Apple Health on, copies again, copies when there's more, stops, and turns it on again.
    func testAppleHealth() {
        continueAfterFailure = true
        let w = Walker("apple-health")
        w.start(with: ["SIM_HEALTH": "off"])
        appleHealthPage(w)
        w.picture("before")
        w.tap("Copy to Apple Health")
        w.allowHealth()
        w.wait(for: "Last copied", 120)
        w.pages("copied", most: 2)
        readBack(w, "1-first")
        appleHealthPage(w)
        for _ in 0..<2 {
            w.tap("Copy now")
            w.pause(6)
        }
        w.wait(for: "Last copied", 90)
        w.picture("copied-again")
        readBack(w, "2-again")
        // A nap, some more steps, and a last night whose times the band corrected.
        w.start(clean: false, data: "more", with: ["SIM_HEALTH": "on"])
        appleHealthPage(w)
        w.tap("Copy now")
        w.pause(6)
        w.wait(for: "Last copied", 90)
        readBack(w, "3-more")
        appleHealthPage(w)
        w.tap("Stop")
        w.pause(1)
        w.picture("stop")
        w.tap("Stop copying")
        w.pause(1)
        w.picture("stopped")
        w.tap("Copy to Apple Health")
        w.wait(for: "Last copied", 120)
        readBack(w, "4-on-again")
    }

    /// Build 41, the one the owner has, with its settings and data (tools/sim/update.sh): its Apple Health copy too.
    func testBuild41() {
        continueAfterFailure = true
        let w = Walker("build41")
        w.start(clean: false, real: true)
        w.pages("today", most: 3)
        w.tab("Health")
        w.pages("health", most: 3)
        w.tab("Band")
        w.pages("band", most: 3)
        w.top()
        if w.tap("Help and data"), w.tap("Apple Health") {
            w.pause(1)
            w.tap("Copy to Apple Health")
            w.allowHealth()
            w.wait(for: "Last copied", 120)
            w.pages("apple-health", most: 2)
        }
    }

    /// The new version put over it, and started as on an iPhone: nothing may be missing, and nothing twice.
    func testUpdated() {
        continueAfterFailure = true
        let w = Walker("updated")
        w.start(clean: false, real: true)
        w.pages("today", most: 6)
        for (words, name) in [("Activity", "steps"), ("Sleep", "sleep")] {
            w.top()
            if w.tap(words) { w.pages(name, most: 4); w.back() }
        }
        w.tab("Health")
        w.pages("health", most: 8)
        w.top()
        if w.tap("Health status") { w.pages("profile", most: 8); w.back() }
        w.tab("Band")
        w.pages("band", most: 5)
        w.top()
        if w.tap("Notifications") { w.pages("notifications", most: 3); w.back() }
        w.top()
        if w.tap("Watch face") { w.pages("faces", most: 3); w.back() }
        w.top()
        if w.tap("Help and data") { w.pages("help", most: 3); w.back() }
        readBackReal(w, "1-as-build-41-left-it")
        w.tab("Band")
        if w.tap("Help and data"), w.tap("Apple Health") {
            w.pages("apple-health", most: 2)
            w.top()
            w.tap("Copy now")
            w.pause(8)
            w.wait(for: "Last copied", 120)
            w.picture("apple-health-copied")
        }
        readBackReal(w, "2-after-the-update")
        // Once more from the start: what the first start wrote has to open too.
        w.start(clean: false, real: true)
        w.pages("today-again", most: 2)
    }

    private func readBackReal(_ w: Walker, _ name: String) {
        w.start(clean: false, real: true, with: ["SIM_READ_HEALTH": name])
        w.wait(for: "Read back", 40)
        w.picture("read-back-\(name)")
    }

    /// What iOS itself finds wrong for people who see or tap badly: things without a name, too little contrast, targets
    /// too small to hit. In the part "dark-audit" the iPhone is dark.
    func testAudit() {
        continueAfterFailure = true
        executionTimeAllowance = 40 * 60
        let w = Walker("audit")
        w.start()
        w.audit("today")
        for (words, name) in [("Activity", "steps"), ("Heart rate", "heart"), ("Sleep", "sleep"),
                              ("Blood oxygen", "oxygen"), ("Stress", "stress")] {
            w.top()
            if w.tap(words) { w.audit(name); w.back() }
        }
        w.tab("Health")
        w.audit("health")
        for (words, name) in [("Health status", "profile"), ("Sleep habits", "sleep-habits"),
                              ("Report for your doctor", "report")] {
            w.top()
            if w.tap(words) { w.audit(name); w.back() }
        }
        w.tab("Band")
        w.audit("band")
        for (words, name) in [("Watch face", "faces"), ("Notifications", "notifications"), ("Help and data", "help")] {
            w.top()
            if w.tap(words) { w.audit(name); w.back() }
        }
        w.top()
        if w.tap("Version") { w.audit("version") }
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
