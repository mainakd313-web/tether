import XCTest

/// Taps, swipes and types at random for some minutes, to find what makes Tether close or hang.
@MainActor
final class Monkey: XCTestCase {
    private struct Rolls {
        var state: UInt64
        mutating func unit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(UInt64(1) << 31)
        }
    }

    func testMonkey() {
        continueAfterFailure = true
        let w = Walker("monkey")
        let minutes = Double(Walker.env["MONKEY_MINUTES"] ?? "") ?? 8
        var rolls = Rolls(state: UInt64(Walker.env["MONKEY_SEED"] ?? "") ?? 7)
        w.start()
        let end = Date().addingTimeInterval(minutes * 60)
        var recent: [String] = []
        var steps = 0
        while Date() < end {
            steps += 1
            let x = 0.03 + rolls.unit() * 0.94, y = 0.06 + rolls.unit() * 0.9
            let at = w.app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            let kind = rolls.unit()
            var what: String
            if kind < 0.62 {
                what = String(format: "tap %.2f %.2f", x, y)
                at.tap()
            } else if kind < 0.9 {
                let to = CGVector(dx: x, dy: min(0.95, max(0.08, y + (rolls.unit() - 0.62) * 0.9)))
                what = String(format: "drag %.2f %.2f to %.2f", x, y, to.dy)
                at.press(forDuration: 0.02, thenDragTo: w.app.coordinate(withNormalizedOffset: to),
                         withVelocity: .fast, thenHoldForDuration: 0)
            } else if kind < 0.95 {
                what = "back by swipe"
                w.app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.5))
                    .press(forDuration: 0.02, thenDragTo: w.app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
                           withVelocity: .fast, thenHoldForDuration: 0)
            } else {
                what = String(format: "long press %.2f %.2f", x, y)
                at.press(forDuration: 0.8)
            }
            recent.append(what)
            if recent.count > 12 { recent.removeFirst() }
            if w.app.state != .runningForeground {
                w.picture("left")
                let state = w.app.state
                w.note("step \(steps): state \(state.rawValue) after \(recent.joined(separator: "; "))")
                if state == .notRunning {
                    w.note("TETHER CLOSED at step \(steps)")
                    w.start(clean: false)
                } else {
                    w.alerts()
                    w.app.activate()
                }
                w.pause(1)
            }
            if steps % 40 == 0 { w.picture("step-\(steps)"); w.alerts() }
        }
        w.note("\(steps) steps in \(minutes) minutes")
    }
}
