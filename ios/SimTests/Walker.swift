// Drives Tether in the simulator like a person would: taps things by their words, scrolls, takes pictures and
// writes down what it couldn't find and when the app closed on its own.
import UIKit
import XCTest

@MainActor
final class Walker {
    let app = XCUIApplication()
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let prefix: String
    private let folder: URL
    private var count = 0

    static let env = ProcessInfo.processInfo.environment

    /// Where the person lives: the formats of their region, their time zone, and the made-up data of a life there.
    struct Place {
        let locale: String
        let zone: String
        let data: String
        static let india = Place(locale: "en_IN", zone: "Asia/Kolkata", data: "india")
        static let germany = Place(locale: "en_DE", zone: "Europe/Berlin", data: "germany")
    }
    var place: Place?

    init(_ prefix: String) {
        self.prefix = prefix
        folder = URL(fileURLWithPath: Walker.env["SHOTS"] ?? "/tmp/tether-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func start(seed: Bool = true, band: Bool = true, profile: Bool = true, onboarded: Bool = true,
               clean: Bool = true, largeText: Bool = false, real: Bool = false, data: String? = nil,
               with more: [String: String] = [:]) {
        var env = ["SIM_ON": "1", "SIM_ONBOARDED": onboarded ? "1" : "0"]
        if clean { env["SIM_CLEAN"] = "1" }
        if seed, let path = Walker.env["SEED"] { env["SIM_SEED"] = path + (data.map { "-" + $0 } ?? "") }
        if band { env["SIM_BAND"] = "1" }
        if profile { env["SIM_PROFILE"] = "1" }
        env.merge(more) { $1 }
        var arguments = largeText
            ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []
        if let place {
            env["TZ"] = place.zone
            if seed, let path = Walker.env["SEED"] { env["SIM_SEED"] = path + "-" + place.data }
            arguments += ["-AppleLocale", place.locale]
        }
        env["OS_ACTIVITY_DT_MODE"] = "YES"
        env["SIM_WORDS"] = folder.appendingPathComponent("words-\(prefix).log").path
        app.launchEnvironment = real ? more : env
        app.launchArguments = arguments
        app.launch()
        pause(2)
        alerts()
    }

    func note(_ text: String) {
        let line = "\(prefix): \(text)\n"
        print("NOTE \(line)")
        let file = folder.appendingPathComponent("notes-\(prefix).txt")
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: file)
        }
    }

    func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// Tether closed by itself, or something else came to the front.
    @discardableResult
    func alive(_ doing: String) -> Bool {
        if app.state == .runningForeground { return true }
        note("NOT IN FRONT after \(doing): state \(app.state.rawValue)")
        picture("not-in-front")
        app.activate()
        pause(2)
        return false
    }

    // MARK: Pictures

    @discardableResult
    func picture(_ name: String) -> UIImage {
        count += 1
        let shot = XCUIScreen.main.screenshot()
        let safe = name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" }
        let file = folder.appendingPathComponent("\(prefix)-\(String(format: "%03d", count))-\(String(safe)).png")
        try? shot.pngRepresentation.write(to: file)
        return shot.image
    }

    /// The whole screen from top to bottom, a page at a time.
    func pages(_ name: String, most: Int = 9) {
        pause(1.2)
        alerts()
        var last = signature(picture(name))
        for _ in 1..<max(2, most) {
            drag(up: 0.58)
            pause(0.5)
            let now = XCUIScreen.main.screenshot().image
            let mark = signature(now)
            if difference(mark, last) < 0.6 { break }
            picture(name)
            last = mark
        }
        alive(name)
    }

    /// Every finding of iOS's own accessibility check, page by page, as notes; and a picture where there are any.
    func audit(_ name: String, most: Int = 6) {
        pause(1.2)
        alerts()
        var last = signature(XCUIScreen.main.screenshot().image)
        for page in 1...most {
            var found: [String] = []
            do {
                // Not whether words are cut off at other text sizes: that takes minutes a screen, calls words cut that
                // aren't, and the pictures at the largest size show it.
                try app.performAccessibilityAudit(for: [.contrast, .elementDetection, .hitRegion,
                                                        .sufficientElementDescription, .trait]) { issue in
                    let element = issue.element
                    let where_ = element.map { "\($0.elementType.rawValue) \"\($0.label.prefix(70))\" \(Self.rect($0.frame))" } ?? "?"
                    found.append("\(issue.compactDescription) | \(where_)")
                    return true
                }
            } catch {
                note("AUDIT of \(name) \(page) failed: \(error.localizedDescription)")
            }
            for line in Set(found).sorted() { note("AUDIT \(name) \(page): \(line)") }
            if !found.isEmpty { picture("\(name)-\(page)") }
            drag(up: 0.58)
            pause(0.5)
            let mark = signature(XCUIScreen.main.screenshot().image)
            if difference(mark, last) < 0.6 { break }
            last = mark
        }
        alive(name)
    }

    private static func rect(_ r: CGRect) -> String {
        "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
    }

    /// Back to the top of the page, by a tap on the clock. Dragging down there would close a screen that grew out of
    /// a card.
    func top() {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 64, dy: 28)).tap()
        pause(1.8)
    }

    /// Moves the page up by a part of the screen's height, without a glide afterwards.
    func drag(up part: Double) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.80))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.80 - part))
        from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.15)
    }

    private func signature(_ image: UIImage) -> [UInt8] {
        let width = 48, height = 104
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let picture = image.cgImage else { return pixels }
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var sum = 0
        for i in 0..<a.count { sum += abs(Int(a[i]) - Int(b[i])) }
        return Double(sum) / Double(a.count)
    }

    // MARK: Apple Health

    /// Apple Health's own sheet: everything on, then Allow.
    func allowHealth() {
        let places = [app, XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService"),
                      XCUIApplication(bundleIdentifier: "com.apple.Health")]
        for (word, exact) in [("Turn On All", false), ("Allow", true)] {
            var done = false
            for turn in 0..<14 where !done {
                pause(1)
                for place in places where place.state != .notRunning && place.state != .unknown {
                    let match = NSPredicate(format: exact ? "label == %@" : "label CONTAINS[c] %@", word)
                    let found = place.descendants(matching: .any).matching(match).allElementsBoundByIndex
                        .filter { $0.exists && $0.frame.height > 8 && $0.frame.height < 120 }
                    guard let one = found.last else { continue }
                    if turn == 0 { picture("health-sheet") }
                    let frame = one.frame
                    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                    note("tapped \(word) at \(Int(frame.midX)),\(Int(frame.midY))")
                    done = true
                    break
                }
            }
            pause(1)
            picture("health-sheet-\(word)")
            if !done { note("MISSING on Apple Health's sheet: \(word)") }
        }
    }

    /// Waits until some text on the screen contains these words.
    @discardableResult
    func wait(for words: String, _ seconds: Double = 60) -> Bool {
        let match = NSPredicate(format: "label CONTAINS[c] %@", words)
        let found = app.staticTexts.matching(match).firstMatch.waitForExistence(timeout: seconds)
        if !found {
            note("NOT SEEN within \(Int(seconds)) s: \(words)")
            picture("not-seen-\(words)")
        }
        return found
    }

    // MARK: Finding and tapping

    private func matching(_ words: String, in kinds: [XCUIElement.ElementType]) -> [XCUIElement] {
        let match = NSPredicate(format: "label CONTAINS[c] %@", words)
        var out: [XCUIElement] = []
        for kind in kinds {
            out += app.descendants(matching: kind).matching(match).allElementsBoundByIndex
        }
        return out
    }

    /// Taps the first button (or cell) whose words contain these, scrolling down to it when needed.
    @discardableResult
    func tap(_ words: String, scrolls: Int = 14, bar: Bool = false, quiet: Bool = false,
             kinds: [XCUIElement.ElementType] = [.button]) -> Bool {
        let height = app.frame.height
        // Where something floats over the page: the title bar, and the tab bar when there is one.
        let free = CGRect(x: 0, y: 112, width: app.frame.width,
                          height: height - 112 - (app.tabBars.firstMatch.exists ? 118 : 36))
        for turn in 0...scrolls {
            for element in matching(words, in: kinds) where element.exists {
                if bar {
                    element.tap()
                    pause(1.2)
                    return true
                }
                let frame = element.frame
                let part = frame.intersection(free)
                if !part.isNull, part.height >= min(30, frame.height * 0.8) {
                    app.coordinate(withNormalizedOffset: .zero)
                        .withOffset(CGVector(dx: part.midX, dy: part.midY)).tap()
                    pause(1.4)
                    return true
                }
            }
            if turn < scrolls { drag(up: 0.4) }
        }
        if !quiet {
            note("MISSING: \(words)")
            picture("missing-\(words)")
        }
        return false
    }

    func tab(_ name: String) {
        let inBar = app.tabBars.buttons[name]
        if inBar.exists { inBar.tap() } else { app.buttons[name].firstMatch.tap() }
        pause(1.2)
    }

    func back() {
        let buttons = app.navigationBars.buttons
        let named = buttons.matching(identifier: "BackButton").firstMatch
        if named.exists {
            named.tap()
        } else if let first = buttons.allElementsBoundByIndex.first(where: { $0.frame.minX < 60 }) {
            first.tap()
        } else {
            note("NO BACK BUTTON")
            picture("no-back-button")
        }
        pause(1.2)
    }

    /// Opens something, takes its pictures and goes back.
    func visit(_ words: String, as name: String, most: Int = 9, then more: () -> Void = {}) {
        guard tap(words) else { return }
        pages(name, most: most)
        more()
        back()
    }

    /// iOS's own questions, answered with yes.
    func alerts() {
        for _ in 0..<4 {
            let alert = board.alerts.firstMatch
            guard alert.exists else { return }
            picture("system-alert")
            note("iOS asks: \(alert.label)")
            var answered = false
            for word in ["Allow While Using App", "Allow", "OK", "Open", "Continue"] where alert.buttons[word].exists {
                alert.buttons[word].tap()
                answered = true
                break
            }
            if !answered { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
            pause(1)
        }
    }
}
