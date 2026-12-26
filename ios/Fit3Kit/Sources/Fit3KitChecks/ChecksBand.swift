// Tether for iPhone. Checks for what Tether says about the link, messages and calls, run by main.swift.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runChecksBand() {
    checkOutbox()
    checkRepeatedMessages()
    checkMessageWords()
    checkRelayStatus()
    checkRelayTest()
    checkNotificationSummary()
    checkGuideLine()
    checkCallTracker()
    checkElapsed()
}

private let noon = Date(timeIntervalSince1970: 1_797_000_000)

private func message(_ text: String, at: Date, app: ForwardedApp = .whatsapp) -> Outbox.Item {
    Outbox.Item(title: "Anna", text: text, app: app, at: at, fromShortcut: true)
}

// MARK: Messages waiting for the band

private func checkOutbox() {
    var box = Outbox()
    for (text, second) in [("second", 0.5), ("third", 1.0), ("first", 0.0)] {
        box.add(message(text, at: noon.addingTimeInterval(second)), now: noon.addingTimeInterval(1))
    }
    check(box.items.map(\.text) == ["first", "second", "third"], "messages wait in the order they came")
    check(box.takeAll(now: noon.addingTimeInterval(60)).map(\.text) == ["first", "second", "third"] && box.count == 0,
          "all of them go to the band when it is back, oldest first")

    // The band is away for 45 minutes.
    box.add(message("lunch?", at: noon), now: noon)
    let later = noon.addingTimeInterval(45 * 60)
    check(box.expire(now: later).map(\.text) == ["lunch?"], "a message that waited 45 minutes is reported as given up")
    check(box.count == 0 && box.takeAll(now: later).isEmpty, "and it doesn't go to the band any more")
    check(box.expire(now: later).isEmpty, "it is reported once")

    // One that came at the start of the walk, and one just before the band is back.
    box.add(message("old", at: noon), now: noon)
    let late = box.add(message("new", at: noon.addingTimeInterval(40 * 60)), now: noon.addingTimeInterval(40 * 60))
    check(late.map(\.text) == ["old"] && box.items.map(\.text) == ["new"],
          "adding a message gives up the ones whose time is over")
    box.add(message("old", at: noon), now: noon)
    check(box.expire(now: later).map(\.text) == ["old"] && box.items.map(\.text) == ["new"],
          "the newest message is the last one to be given up")
    box.removeAll()
    check(box.count == 0, "forgetting the band empties the outbox")

    check(box.add(message("at the limit", at: noon), now: noon.addingTimeInterval(600)).isEmpty && box.count == 1,
          "a message waits its 10 minutes in full")
    box.removeAll()
    var dropped: [String] = []
    for index in 0..<23 {
        dropped += box.add(message("\(index)", at: noon.addingTimeInterval(Double(index))), now: noon).map(\.text)
    }
    check(dropped == ["0", "1", "2"] && box.count == 20 && box.items.last?.text == "22",
          "at most 20 wait, and the oldest are given up first")
}

/// What came twice shows once, and what was written twice shows twice.
private func checkRepeatedMessages() {
    /// Which of these messages show: the text, the app it came from, and when it came. Shortcuts was busy with each
    /// one that shows for `busy` seconds, less when the next one comes sooner.
    func shown(_ messages: [(String, ForwardedApp, Double)], busy: Double = 0.3) -> [Double] {
        var recent = RecentMessages()
        var running: (item: Outbox.Item, until: Double)?
        return messages.filter { text, app, second in
            if let last = running, last.until <= second {
                recent.finished(last.item, now: noon.addingTimeInterval(last.until))
                running = nil
            }
            let at = noon.addingTimeInterval(second), item = message(text, at: at, app: app)
            guard !recent.isDuplicate(item, now: at) else { return false }
            running = (item, second + busy)
            return true
        }.map(\.2)
    }
    check(shown([("hi", .messages, 0), ("hi", .other, 0.4)]) == [0], "a text through both shortcuts shows once")
    check(shown([("hi", .other, 0), ("hi", .messages, 8)]) == [0], "whichever comes first")
    check(shown([("hi", .whatsapp, 0), ("hi", .whatsapp, 0.8)]) == [0], "and so does one whose shortcut ran twice")
    check(shown([("", .whatsapp, 0), ("", .whatsapp, 5), ("", .whatsapp, 10)]) == [0, 5, 10], "three pictures show three times")
    check(shown((0..<15).map { ("ok", .messages, Double($0) * 20) }).count == 15, "the same word every 20 s shows every time")
    check(shown([("ok", .messages, 0), ("ok", .other, 0.4), ("ok", .messages, 12), ("ok", .other, 12.4)]) == [0, 12],
          "a word written twice shows twice, also through both shortcuts")
    check(shown([("ok", .whatsapp, 0), ("ok", .telegram, 1)]) == [0, 1], "the same word in two chat apps is two messages")
    check(shown([("ok", .messages, 0), ("ok", .other, 31)]) == [0, 31], "half a minute later it's a new one in any case")
    // While the band is away, a shortcut is busy for 10 seconds with each message, and with 14 when it doesn't answer.
    check(shown([("hi", .messages, 0), ("hi", .messages, 14.3)], busy: 14) == [0],
          "a shortcut that ran twice shows its message once, also when the band is away")
    check(shown([("hi", .messages, 0), ("hi", .messages, 5)], busy: 14) == [0], "and when both runs are at it together")
    check(shown([("hi", .messages, 0), ("hi", .other, 14.3)], busy: 14) == [0], "or when the other shortcut comes after it")
    check(shown([("hi", .messages, 0), ("hi", .messages, 18)], busy: 14) == [0, 18], "but later it is a new message")
}

private func checkMessageWords() {
    func item(_ message: String, _ from: String, _ app: ForwardedApp) -> [String] {
        let item = Outbox.Item(message: message, from: from, app: app, at: noon)
        return [item.title, item.text]
    }
    check(item("See you at 6", "Anna", .whatsapp) == ["Anna", "See you at 6"],
          "a message shows who it's from and its text")
    check(item("See you at 6", "", .whatsapp) == ["WhatsApp", "See you at 6"],
          "without a sender it shows the app's name")
    check(item("", "Anna", .messages) == ["Anna", "Sent an attachment"], "a picture in a chat is an attachment")
    check(item("", "", .messages) == ["Messages", "Sent an attachment"], "and so is one without a sender")
    check(item("\u{FFFC}", "Anna", .messages) == ["Anna", "Sent an attachment"]
          && item("\u{FFFC} Look at this", "Anna", .messages) == ["Anna", "Look at this"],
          "the character that stands for a picture doesn't reach the band")
    check(item("", "Buy milk", .other) == ["iPhone", "Buy milk"],
          "a reminder that is only a title shows the title as its text")
    check(item("", "Anna", .gmail) == ["Gmail", "Anna"], "a mail without a text isn't an attachment")
    check(item("", "", .other) == ["iPhone", "New notification"], "a notification with nothing in it is only announced")
    check(item("Dentist", "Tomorrow", .other) == ["Tomorrow", "Dentist"], "a notification with both parts shows both")
    check(Outbox.Item(message: "Hi", from: "Anna", app: .signal, at: noon).fromShortcut,
          "what Shortcuts hands over counts as coming from it")
}

// MARK: The Shortcuts automations and the test

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    return calendar
}

/// The status as an earlier build knows it.
private struct EarlierRelayStatus: Codable, Equatable {
    var lastAt: Date?
    var lastApp: ForwardedApp?
    var today: Int = 0
    var verifiedAt: Date?
}

private func restarted(_ status: RelayStatus) -> RelayStatus? {
    (try? JSONEncoder().encode(status)).flatMap { try? JSONDecoder().decode(RelayStatus.self, from: $0) }
}

private func checkRelayStatus() {
    var status = RelayStatus()
    let evening = Date(timeIntervalSince1970: 1_797_033_000)   // 23:50 UTC
    status.reachedBand(from: .whatsapp, at: evening, calendar: utc)
    status.reachedBand(from: .gmail, at: evening.addingTimeInterval(60), calendar: utc)
    check(status.today == 2 && status.lastApp == .gmail && status.lastAt == evening.addingTimeInterval(60),
          "messages that reached the band are counted for the day")
    status.reachedBand(from: .messages, at: evening.addingTimeInterval(1200), calendar: utc)
    check(status.today == 1 && status.lastApp == .messages, "the count starts again after midnight")

    var tested = RelayStatus()
    tested.testPassed(at: noon)
    let end = noon.addingTimeInterval(7 * 86400)
    tested.testFailed(at: end)
    check(tested.verifiedAt == noon && tested.failedAt == end,
          "a test that ran out of time is remembered beside the last one passed")
    check(restarted(tested) == tested, "and still is after a restart")
    var texts = tested
    texts.reachedBand(from: .messages, at: end.addingTimeInterval(60), calendar: utc)
    check(texts.failedAt == end, "a text message says nothing about the notifications shortcut")
    var messages = tested
    messages.reachedBand(from: .whatsapp, at: end.addingTimeInterval(60), calendar: utc)
    check(messages.failedAt == nil, "another app's notification on the band shows that the shortcut works again")
    messages.testFailed(at: end)
    check(messages.failedAt == nil, "looking at the same test again after a restart doesn't undo that")
    var again = tested
    again.testPassed(at: end.addingTimeInterval(30))
    check(again.failedAt == nil && again.verifiedAt == end.addingTimeInterval(30),
          "a test that passes, however late, ends the failure")
    var early = RelayStatus()
    early.reachedBand(from: .whatsapp, at: end.addingTimeInterval(-30), calendar: utc)
    early.testFailed(at: end)
    check(early.failedAt == end, "a notification from before the test's time was up doesn't make it pass")

    let old = EarlierRelayStatus(lastAt: noon, lastApp: .whatsapp, today: 3, verifiedAt: noon)
    let loaded = (try? JSONEncoder().encode(old)).flatMap { try? JSONDecoder().decode(RelayStatus.self, from: $0) }
    check(loaded?.lastAt == noon && loaded?.lastApp == .whatsapp && loaded?.today == 3 && loaded?.verifiedAt == noon
              && loaded?.failedAt == nil, "the status an earlier build saved still loads")
    let back = (try? JSONEncoder().encode(tested)).flatMap {
        try? JSONDecoder().decode(EarlierRelayStatus.self, from: $0)
    }
    check(back?.verifiedAt == noon, "and an earlier build can read one saved by this one")
}

private func checkRelayTest() {
    let shownAt = noon.addingTimeInterval(240)
    let passed = RelayTest.passed(noon, onBand: nil)
    check(passed.delivered(.waiting, messageAt: noon, now: noon) == .passed(noon, onBand: .waiting),
          "a test that came back while the band is away waits for it")
    let waiting = RelayTest.passed(noon, onBand: .waiting)
    check(waiting.delivered(.shown, messageAt: noon, now: shownAt) == .passed(shownAt, onBand: .shown),
          "it reached the band when it showed there")
    check(passed.delivered(.shown, messageAt: noon.addingTimeInterval(-90), now: shownAt) == passed,
          "the message of an earlier test says nothing about this one")
    let interrupted = RelayTest.passed(noon, onBand: .dropped)
    check(interrupted.delivered(.expired, messageAt: noon, now: shownAt) == interrupted
              && interrupted.delivered(.shown, messageAt: noon, now: shownAt) == .passed(shownAt, onBand: .shown),
          "a test whose link dropped may have shown: only the band's answer to the second try changes that")
    check(RelayTest.waiting(until: noon).delivered(.shown, messageAt: noon, now: shownAt) == .waiting(until: noon)
              && RelayTest.idle.delivered(.shown, messageAt: noon, now: shownAt) == .idle,
          "a message doesn't pass a test that hasn't come back")

    let failed = RelayTest.failed(RelayTest.noAnswer)
    check(failed.after(messageFrom: .whatsapp) == .idle, "a notification that reached the band ends \"Not working\"")
    check(failed.after(messageFrom: .messages) == failed, "a text message doesn't")
    check(RelayTest.waiting(until: noon).after(messageFrom: .whatsapp) == .waiting(until: noon),
          "a running test goes on")
    for state in [DeliveryState.shown, .waiting] {
        check(RelayTest.passed(noon, onBand: state).after(messageFrom: .whatsapp) == .passed(noon, onBand: state),
              "a passed test that is \(state) stays")
    }
    for state in [DeliveryState.refused, .expired, .noBand, .dropped, .unconfirmed] {
        check(RelayTest.passed(noon, onBand: state).after(messageFrom: .gmail) == .idle,
              "a test that is \(state) on the band makes room for what showed there since")
    }
}

private func summary(_ test: RelayTest, _ relay: RelayStatus = RelayStatus(),
                     hasBand: Bool = true) -> NotificationSetupSummary {
    NotificationSetupSummary(test: test, relay: relay, hasBand: hasBand, now: noon, calendar: utc) { date in
        "\(Int(noon.timeIntervalSince(date) / 60)) min ago"
    }
}

private func checkNotificationSummary() {
    let shown = summary(.passed(noon, onBand: .shown))
    check(shown.isWorking && shown.chip == "Working" && shown.line == "The test reached your band 0 min ago.",
          "a test the band showed reached the band")
    for state in [nil, DeliveryState.unconfirmed, .refused, .dropped, .waiting, .expired, .noBand] {
        for hasBand in [true, false] {
            let result = summary(.passed(noon, onBand: state), hasBand: hasBand)
            let words = [result.line, result.short, result.chip ?? "", result.guideLine].joined(separator: " ")
            let name = state.map { "\($0)" } ?? "on its way"
            check(!words.contains("reached") && !words.contains("Working") && !words.contains("reach your band"),
                  "a test that is \(name) isn't said to have reached the band")
            check(result.isWorking && result.isTested && result.chip == "Shortcut works"
                      && result.line.hasPrefix("The shortcut works"),
                  "but the shortcut is proven, so the guide goes on (\(name))")
        }
    }
    check(summary(.passed(noon, onBand: .noBand), hasBand: false).line == "The shortcut works. Connect your band next.",
          "without a band the next step is to connect one")

    var relay = RelayStatus()
    relay.testPassed(at: noon.addingTimeInterval(-7 * 86400))
    let tested = summary(.idle, relay)
    check(tested.chip == "Working" && tested.short == "Working. Last tested 10080 min ago.", "a test passed a week ago")
    check(summary(.idle, relay, hasBand: false).chip == "Shortcut works", "with no band chosen only the shortcut works")
    relay.testFailed(at: noon.addingTimeInterval(-3600))
    guard let reopened = restarted(relay) else { return check(false, "the status can be saved") }
    let failed = summary(.idle, reopened)
    check(!failed.isWorking && failed.chip == "Not working" && failed.short == "Not working"
              && failed.line == RelayTest.noAnswer, "after a failed test and a restart it's still not working")
    check(failed.isSetUp, "the shortcut was set up once, so its steps stay folded")
    check(!summary(.waiting(until: noon), reopened).isWorking, "nor is it while the next test runs")
    var again = reopened
    again.reachedBand(from: .whatsapp, at: noon.addingTimeInterval(-300), calendar: utc)
    check(summary(RelayTest.failed(RelayTest.noAnswer).after(messageFrom: .whatsapp), again).chip == "Working",
          "it works again once a notification reached the band")
    check(summary(.failed("Allow notifications."), again).line == "Allow notifications.",
          "a test that couldn't start says why")

    var untested = RelayStatus()
    check(summary(.idle, untested).line == "Not set up yet." && !summary(.idle, untested).isSetUp, "nothing set up yet")
    untested.reachedBand(from: .whatsapp, at: noon.addingTimeInterval(-300), calendar: utc)
    let counted = summary(.idle, untested)
    check(counted.isWorking && counted.line == "Last sent to your band 5 min ago, from WhatsApp. 1 today.",
          "without a test, the last notification that reached the band says how it is")
    var onlyTexts = RelayStatus()
    onlyTexts.reachedBand(from: .messages, at: noon.addingTimeInterval(-86400), calendar: utc)
    let yesterday = summary(.idle, onlyTexts)
    check(!yesterday.isWorking && yesterday.line == "Last sent to your band 1440 min ago, from Messages.",
          "texts don't show that notifications work, and yesterday's count isn't today's")

    check(DeliveryState.shown.onBand && DeliveryState.unconfirmed.onBand, "what the band has")
    check([DeliveryState.refused, .dropped, .waiting, .expired, .noBand].allSatisfy { !$0.onBand },
          "and what it doesn't")
    check(DeliveryState.waiting.words.contains("10 minutes") && DeliveryState.expired.words.hasPrefix("Not shown"),
          "a waiting message says how long it waits, and a late one that it didn't show")
}

private func checkGuideLine() {
    var relay = RelayStatus()
    let untested = summary(.idle, relay)
    check(!untested.isTested && untested.guideLine.hasPrefix("Notifications aren't tested yet"), "guide: not tested")
    check(summary(.passed(noon, onBand: .shown), relay).guideLine == "Notifications reach your band.",
          "guide: the band showed the test")
    let noBand = summary(.passed(noon, onBand: .noBand), relay, hasBand: false)
    check(noBand.guideLine == "The shortcut for notifications works.", "guide: without a band only the shortcut works")
    relay.reachedBand(from: .whatsapp, at: noon.addingTimeInterval(-300), calendar: utc)
    check(summary(.passed(noon, onBand: .waiting), relay).guideLine == "Notifications reach your band.",
          "guide: an earlier notification did reach the band")
    relay.testPassed(at: noon.addingTimeInterval(-86400))
    relay.testFailed(at: noon)
    let failed = summary(.failed(RelayTest.noAnswer), relay)
    check(!failed.isTested && failed.guideLine.hasPrefix("The notification test didn't come back"),
          "guide: the last test failed")
}

// MARK: Calls

private func checkCallTracker() {
    typealias Report = (outgoing: Bool, connected: Bool, ended: Bool)
    func events(_ reports: [Report]) -> [CallTracker.Event?] {
        var tracker = CallTracker()
        let id = UUID()
        return reports.map { tracker.update(id, outgoing: $0.outgoing, connected: $0.connected, ended: $0.ended) }
    }
    let rings: Report = (false, false, false), taken: Report = (false, true, false)
    let unanswered: Report = (false, false, true), over: Report = (false, true, true)
    check(events([rings, unanswered]) == [.ringing, .ended(missed: true)], "a call nobody took is missed")
    check(events([rings, taken, over]) == [.ringing, .answered, .ended(missed: false)],
          "a call that was answered isn't")
    check(events([rings, over]) == [.ringing, .ended(missed: false)], "nor is one whose answer Tether slept through")
    check(events([rings, rings, taken, taken, over]) == [.ringing, nil, .answered, nil, .ended(missed: false)],
          "a report that comes twice rings once")
    check(events([(true, false, false), (true, true, false), (true, true, true)]) == [nil, nil, nil],
          "a call the owner makes doesn't ring the band")
    check(events([taken, over]) == [nil, nil], "a call already going on when Tether starts is left alone")

    var tracker = CallTracker()
    let first = UUID(), second = UUID()
    _ = tracker.update(first, outgoing: false, connected: false, ended: false)
    _ = tracker.update(first, outgoing: false, connected: true, ended: false)
    check(tracker.update(second, outgoing: false, connected: false, ended: false) == .ringing,
          "a second call rings during the first")
    check(tracker.update(second, outgoing: false, connected: false, ended: true) == .ended(missed: true),
          "and is missed on its own")
    check(tracker.update(first, outgoing: false, connected: true, ended: true) == .ended(missed: false),
          "the first one ends as answered")

    // While the owner talks, a second call comes in, and then the first one is over.
    tracker = CallTracker()
    func report(_ id: UUID, connected: Bool = false, ended: Bool = false) -> CallTracker.Event? {
        tracker.update(id, outgoing: false, connected: connected, ended: ended)
    }
    _ = [report(first), report(first, connected: true), report(second)]
    check(report(first, connected: true, ended: true) == nil, "the end of the first call leaves the second one ringing")
    check(report(second, ended: true) == .ended(missed: true), "and that one's own end stops it")
    _ = [report(first), report(second)]
    check(report(first, connected: true, ended: true) == nil,
          "also when Tether slept through the answer to the first one")
    _ = report(second, connected: true)
    check(report(second, connected: true, ended: true) == .ended(missed: false),
          "the band always hears of the end of the last call")
    // The end of the first one never came: iOS had suspended Tether.
    _ = [report(first), report(second), report(second, connected: true)]
    check(report(second, connected: true, ended: true) == .ended(missed: false),
          "an older call whose end iOS never told doesn't keep a later one from ending")

    // When a missed call was.
    func missed(after seconds: Double, connected: Bool = false) -> CallTracker.Event? {
        var tracker = CallTracker()
        let id = UUID()
        _ = tracker.update(id, outgoing: false, connected: false, ended: false, now: noon)
        return tracker.update(id, outgoing: false, connected: connected, ended: true, now: noon.addingTimeInterval(seconds))
    }
    check(missed(after: 45) == .ended(missed: true, rang: nil) && missed(after: 90) == .ended(missed: true, rang: nil),
          "a call that rings out was missed now")
    check(missed(after: 1200) == .ended(missed: true, rang: noon),
          "one whose end iOS tells 20 minutes later was missed when it rang")
    check(missed(after: 1200, connected: true) == .ended(missed: false, rang: nil), "one that was answered wasn't")
    check(missed(after: -3600) == .ended(missed: true, rang: nil), "nor does a clock set back make it late")
}

// MARK: Times

private func checkElapsed() {
    check(Elapsed.seconds(since: noon.addingTimeInterval(-90), now: noon) == 90, "a minute and a half ago")
    check(Elapsed.seconds(since: nil, now: noon) == .infinity, "never")
    check(Elapsed.seconds(since: noon.addingTimeInterval(3 * 86400), now: noon) == .infinity,
          "a sync noted while the clock was three days ahead counts as none, so the next one is due")
    check(Elapsed.seconds(since: noon.addingTimeInterval(2), now: noon) == 0,
          "a clock put right by two seconds changes nothing")
    check(Elapsed.seconds(since: .distantPast, now: noon) > 86400, "a time not set yet is long ago")
}
