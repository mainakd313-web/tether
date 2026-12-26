// Tether for iPhone. Checks for frames, sessions, syncs and the log, run by main.swift.
// Made-up times and values throughout. Only the pace at which the band answers its setup, and how long it takes to
// send a broken transfer again, come from recorded connections.
import Foundation
import Fit3Kit

func runChecksProtocol() {
    frameLengthChecks()
    shortLastPieceChecks()
    iconFormatChecks()
    callChecks()
    lostLinkChecks()
    batteryChecks()
    logChecks()
    earlierLogChecks()
    serialNumberChecks()
    brokenTransferChecks()
    futureSyncChecks()
    bandClockChecks()
}

// MARK: Frames

/// Messages of every length come through whole, also those whose last piece holds a single byte.
private func frameLengthChecks() {
    for (mtu, longest) in [(500, 4000), (200, 3102)] {   // 3102 bytes are all that 16 pieces hold at MTU 200
        let bytes = (0..<longest).map { UInt8(truncatingIfNeeded: ($0 &* 31) &+ ($0 >> 8)) }
        let joined = SapReassembler()
        var lost: [Int] = []
        for length in 1...longest {
            let message = Array(bytes.prefix(length))
            var back: [UInt8]?
            for frame in (try? SapCodec.encodeMessage(service: 10, message: message, transportMtu: mtu)) ?? [] {
                if let piece = try? SapCodec.decodeFrame(frame), let whole = joined.push(piece) { back = whole.message }
            }
            if back != message { lost.append(length) }
        }
        check(lost.isEmpty,
              "every length from 1 to \(longest) bytes comes through at MTU \(mtu) (lost \(lost.prefix(8)))")
    }

    for (mtu, length, size) in [(500, 491, 9), (200, 193, 7)] {
        let message = [UInt8](repeating: 0x5a, count: length)
        let last = (try? SapCodec.encodeMessage(service: 10, message: message, transportMtu: mtu))?.last ?? []
        check(last.count == size && (try? SapCodec.decodeFrame(last))?.payload == [0x5a],
              "the last piece of \(length) bytes at MTU \(mtu) is \(size) bytes long and holds one")
        let damaged = (0..<(last.count * 8)).filter { bit in
            var frame = last
            frame[bit / 8] ^= 1 << UInt8(bit % 8)
            return (try? SapCodec.decodeFrame(frame)) != nil
        }
        check(damaged.isEmpty, "with any one bit of it wrong it is refused (taken: \(damaged))")
        check((0..<last.count).allSatisfy { (try? SapCodec.decodeFrame(Array(last.prefix($0)))) == nil },
              "and so is a part of it")
    }
}

/// A batch whose last piece holds a single byte arrives and is confirmed, and so does the night behind it. The band
/// repeats a batch until it is confirmed and sends nothing behind it.
private func shortLastPieceChecks() {
    do { // a chunked transfer: the last chunk is 491 bytes long, one more than the first piece of a message holds
        let rig = SessionRig()
        let now = rig.nowMs
        let minutes = (0..<174).map { now - 11 * Made.hour - Int64($0) * Made.minute }
        let steps = Made.batch(0x21, Made.steps(minutes, count: 100), at: now)
        let night = Made.batch(0x22, Made.night(from: now - 8 * Made.hour, to: now - 10 * Made.minute), at: now)
        check(steps.count % 964 + 6 == 491, "174 minutes of steps end in a chunk of 491 bytes (\(steps.count) in all)")
        rig.batches = [steps, night]
        rig.link()
        rig.clock.advance(20)
        check(rig.outcomes == [.completed] && rig.batches.isEmpty,
              "both batches are confirmed in one sync (\(rig.outcomes))")
        let walked = rig.store.recentDays(now: rig.clock.now).reduce(0) { $0 + $1.steps }
        check(walked == 17_400 && rig.store.sleepNights().count == 1,
              "the steps and the night behind them are here (\(walked))")
        check(!rig.logs.contains { $0.contains("undecodable") }, "no frame was thrown away")
    }

    do { // a whole message of that length
        let rig = SessionRig()
        let now = rig.nowMs
        let readings = (0..<8).map { (i: Int) -> [UInt8] in
            let at: Int64 = now - Int64(9 - i) * Made.hour
            let isHourly = i == 2 || i == 6
            return Made.heart(at, value: 71, low: 64, high: 88, minutes: isHourly ? 10 : 0)
        }
        let heart = Made.batch(0x31, Made.records(10, readings), at: now)
        let night = Made.batch(0x32, Made.night(from: now - 8 * Made.hour, to: now - 10 * Made.minute), at: now)
        check(heart.count == 491, "eight heart readings, two of them hourly records, are 491 bytes (\(heart.count))")
        rig.batches = [heart, night]
        rig.link()
        rig.clock.advance(20)
        check(rig.outcomes == [.completed] && rig.batches.isEmpty && rig.store.sleepNights().count == 1,
              "the heart readings and the night behind them arrive in one sync (\(rig.outcomes))")
    }
}

// MARK: The band's icon format

/// "Ready" waits for the band's icon format, so a message that waited for the band goes out with its app's icon.
private func iconFormatChecks() {
    // Six recorded connections: when the band answered the four setup steps and when it named its icon format, in
    // seconds after the handshake.
    let recorded: [(setup: [Double], icons: Double)] = [
        ([0.288, 0.348, 0.409, 0.557], 1.006), ([0.296, 0.355, 0.415, 0.534], 0.955),
        ([0.299, 0.358, 0.596, 0.688], 0.719), ([0.298, 0.357, 0.595, 0.718], 0.748),
        ([0.299, 0.418, 0.539, 0.662], 0.719), ([0.298, 0.418, 0.511, 0.595], 0.804),
    ]
    let icon = NotificationCodec.iconUrl(appId: ForwardedApp.whatsapp.appId)

    /// Sends a message the moment the band is ready. Gives when that was, in seconds after the handshake, and the
    /// messages the band got.
    func messageAtReady(_ rig: SessionRig, setup: [Double], icons: Double?) -> (at: [Double], notes: [String]) {
        let start = rig.clock.now
        var at: [Double] = []
        rig.whenReady = {
            at.append(rig.clock.now.timeIntervalSince(start))
            rig.session.sendNotification(title: "Mum", text: "Call me", app: .whatsapp)
        }
        rig.connect(setup: setup, icons: icons)
        rig.clock.advance(6)
        let notes = rig.sent.filter { $0.service == SapService.notifications && $0.message.first == 0x80 }
        return (at, notes.map { String(decoding: $0.message, as: UTF8.self) })
    }

    for (index, times) in recorded.enumerated() {
        let result = messageAtReady(SessionRig(icons: true), setup: times.setup, icons: times.icons)
        check(result.notes.count == 1 && result.notes.allSatisfy { $0.contains(icon) },
              "connection \(index + 1): a message that waited for the band names its app's icon")
        check(result.at.count == 1 && result.at.allSatisfy { abs($0 - times.icons) < 0.001 },
              "connection \(index + 1): ready once, when the band has named its icon format (\(result.at))")
    }

    let silent = messageAtReady(SessionRig(icons: true), setup: [0.3, 0.36, 0.42, 0.56], icons: nil)
    let wait = BandSession.iconFormatWait
    check(silent.at.count == 1 && silent.at.allSatisfy { abs($0 - 0.56 - wait) < 0.001 },
          "a band that never names its icon format is ready \(wait) s after its setup (\(silent.at))")
    check(silent.notes.count == 1 && !silent.notes.contains { $0.contains(icon) }, "and gets its message without one")
    let late = messageAtReady(SessionRig(icons: true), setup: [0.3, 0.36, 0.42, 0.56], icons: 3)
    check(late.at.count == 1 && late.notes.count == 1, "an icon format that comes later doesn't make it ready twice")
    let early = messageAtReady(SessionRig(icons: true), setup: [0.3, 0.36, 0.42, 1.2], icons: 0.7)
    check(early.at.count == 1 && early.at.allSatisfy { abs($0 - 1.2) < 0.001 },
          "one named before the setup is over doesn't make it ready early (\(early.at))")
    let without = messageAtReady(SessionRig(), setup: [0.3, 0.36, 0.42, 0.56], icons: nil)
    check(without.at.count == 1 && without.at.allSatisfy { abs($0 - 0.56) < 0.001 },
          "without icons to give there is nothing to wait for")

    // The band starts over while Tether waits: the wait belongs to the old handshake.
    let rig = SessionRig(icons: true)
    rig.connect(icons: nil)
    rig.clock.advance(0.8)
    rig.connect(icons: 0.7)
    rig.clock.advance(0.5)
    check(rig.phases == [.setup, .setup], "a new handshake during the wait starts the setup over")
    rig.clock.advance(0.3)
    check(rig.phases == [.setup, .setup, .ready], "and it is ready once")
}

// MARK: Calls

/// A call that comes while the band is away or connecting rings on it once it is ready, or shows as missed.
private func callChecks() {
    let ring = "ringing", idle = "idle", talk = "offhook", missed = "missed"
    func card(_ at: Date) -> [UInt8] { CallCodec.missedCallPacket(name: "Missed call", number: "", when: at) }
    /// What the band is told about calls during `events` and the five seconds after them.
    func told(_ events: (SessionRig) -> Void) -> [String] {
        let rig = SessionRig()
        events(rig)
        rig.clock.advance(5)
        return rig.calls
    }
    func rings(_ rig: SessionRig) { rig.session.callRinging(name: "Incoming call") }
    func rangOut(_ rig: SessionRig) { rig.session.callEnded(missed: true, name: "Missed call") }
    func answeredAndOver(_ rig: SessionRig) {
        rig.session.callAnswered()
        rig.clock.advance(60)
        rig.session.callEnded(missed: false)
    }

    do { // linked all the time
        let rig = SessionRig()
        rig.link()
        check(rig.session.callRinging(name: "Incoming call"), "a linked band is ready to ring for a call")
        rig.clock.advance(0.4)
        check(rig.calls == [] && !rig.session.ringing, "it waits for half a second")
        rig.clock.advance(0.1)
        check(rig.calls == [ring] && rig.session.ringing && rig.started == 1, "then it rings")
        rig.clock.advance(20)
        let end = rig.clock.now
        rangOut(rig)
        check(rig.calls == [ring, idle] && rig.stopped == ["ended"] && !rig.session.ringing,
              "it stops when the call ends")
        rig.clock.advance(3)
        check(rig.calls == [ring, idle, missed] && rig.callMessages.last == card(end),
              "2 s later it shows as missed, with the time it ended")
        let answered = told {
            $0.link()
            rings($0)
            $0.clock.advance(5)
            answeredAndOver($0)
        }
        check(answered == [ring, talk, idle], "one that is answered doesn't show as missed (\(answered))")
    }

    do { // begins while the band connects
        let rig = SessionRig()
        check(!rig.session.callRinging(name: "Incoming call") && !rig.session.ringing && rig.started == 0,
              "without a ready band the call is only remembered")
        rig.clock.advance(3)
        rig.link()
        check(rig.session.ringing && rig.started == 1 && rig.calls == [ring],
              "a call that rings on rings the band once it is ready")
        let messages = rig.callMessages.map { $0.first }
        check(messages == [0x08, 0x82, 0x03], "the way every call does: enable, contact, ringing (\(messages))")
        rig.clock.advance(15)
        rangOut(rig)
        rig.clock.advance(3)
        check(rig.calls == [ring, idle, missed] && rig.stopped == ["ended"],
              "and it shows as missed when nobody answers (\(rig.calls))")
        let answered = told {
            rings($0)
            $0.clock.advance(3)
            $0.link()
            $0.clock.advance(4)
            answeredAndOver($0)
        }
        check(answered == [ring, talk, idle], "answered after the band got ready: it stops ringing (\(answered))")
        let before = told { rings($0); $0.clock.advance(3); $0.session.callAnswered(); $0.link() }
        check(before == [], "answered before that: the band stays silent (\(before))")
        let declined = told { rings($0); $0.clock.advance(3); $0.session.callEnded(missed: false); $0.link() }
        check(declined == [], "declined before that: the same (\(declined))")
    }

    do { // begins and ends while the band is away
        let rig = SessionRig()
        rings(rig)
        rig.clock.advance(25)
        let first = rig.clock.now
        rangOut(rig)
        rig.clock.advance(120)
        rings(rig)
        rig.clock.advance(25)
        let second = rig.clock.now
        rangOut(rig)
        rig.clock.advance(60)
        rig.link()
        rig.clock.advance(3)
        let cards = rig.callMessages.filter { $0.first == 0x86 }
        check(rig.calls == [idle, missed, missed] && cards == [card(first), card(second)] && rig.started == 0,
              "calls missed while the band was away show once it is back, oldest first, with their time (\(rig.calls))")
        check(rig.callMessages.first == [0x08, 1], "after the message that turns the band's call screen on")
        rig.drop()
        rig.link()
        rig.clock.advance(3)
        check(rig.calls == [idle, missed, missed], "and only once")
        let recent = told { rings($0); rangOut($0); $0.clock.advance(BandSession.missedCallLifetime - 5); $0.link() }
        check(recent == [idle, missed], "a call missed just under ten minutes before still shows (\(recent))")
        let old = told { rings($0); rangOut($0); $0.clock.advance(BandSession.missedCallLifetime + 60); $0.link() }
        check(old == [], "one missed eleven minutes before doesn't (\(old))")
    }

    do { // the link drops
        let again = told {
            $0.link()
            rings($0)
            $0.clock.advance(4)
            $0.drop()
            $0.clock.advance(3)
            $0.link()
            $0.clock.advance(8)
            rangOut($0)
        }
        check(again == [ring, ring, idle, missed],
              "a link that drops while it rings: the band rings again when it is back (\(again))")
        let silenced = told {
            $0.link()
            rings($0)
            $0.clock.advance(1)
            $0.say(SapService.call, [1])
            $0.clock.advance(2)
            $0.drop()
            $0.link()
        }
        check(silenced == [ring, idle], "a call silenced on the band stays silent on the next link (\(silenced))")
        let unheard = told { $0.link(); rings($0); $0.clock.advance(4); $0.drop(); $0.clock.advance(3600); $0.link() }
        check(unheard == [ring], "a call whose end Tether never heard of doesn't ring an hour later (\(unheard))")
        let found = told {
            $0.link()
            $0.session.ring(name: "Find my band", timeout: 30)
            $0.clock.advance(4)
            $0.drop()
            $0.link()
        }
        check(found == [ring], "finding the band ends with the link (\(found))")

        let rig = SessionRig()
        rig.link()
        rings(rig)
        rig.clock.advance(4)
        let end = rig.clock.now
        rangOut(rig)
        rig.clock.advance(1)
        rig.drop()
        rig.clock.advance(30)
        rig.link()
        rig.clock.advance(3)
        check(rig.calls == [ring, idle, idle, missed] && rig.callMessages.last == card(end),
              "a link that drops before the missed call went out: it shows on the next one (\(rig.calls))")
    }

    do { // a missed call, then another one that still rings when the band is back
        let rig = SessionRig()
        rings(rig)
        rangOut(rig)
        rig.clock.advance(20)
        rings(rig)
        rig.clock.advance(5)
        rig.link()
        check(rig.calls == [ring], "a call that rings goes first (\(rig.calls))")
        rig.clock.advance(5)
        rig.session.callAnswered()
        rig.clock.advance(30)
        rig.session.callEnded(missed: false)
        rig.clock.advance(3)
        check(rig.calls == [ring, talk, idle, missed], "the one missed before it shows after it (\(rig.calls))")
    }

    do { // no call rings for longer than a minute
        let rig = SessionRig()
        rig.link()
        rings(rig)
        rig.clock.advance(BandSession.longestRing - 1)
        check(rig.session.ringing, "a call rings for up to a minute")
        rig.clock.advance(2)
        check(!rig.session.ringing && rig.stopped == ["timeout"] && rig.calls == [ring, idle],
              "then the band falls silent (\(rig.calls))")
        rig.drop()
        rig.link()
        check(rig.calls == [ring, idle], "and stays so on the next link")

        let later = SessionRig()
        rings(later)
        later.clock.advance(40)
        later.link()
        later.clock.advance(BandSession.longestRing - 42)
        check(later.session.ringing, "one that began 40 s before the band was ready rings for the rest of the minute")
        later.clock.advance(3)
        check(!later.session.ringing && later.calls == [ring, idle], "and no longer (\(later.calls))")
    }

    do { // iOS hands over the ringing and the end in one go, when Tether wakes after the call
        func late(_ events: (SessionRig) -> Void) -> SessionRig {
            let rig = SessionRig()
            rig.link()
            events(rig)
            rig.clock.advance(5)
            return rig
        }
        func overBefore(_ rig: SessionRig) {
            rings(rig)
            rig.session.callEnded(missed: true, name: "Missed call", lateName: "Missed call earlier")
        }
        let unanswered = late { overBefore($0) }
        check(unanswered.calls == [idle, missed] && unanswered.started == 0,
              "the band doesn't buzz for a call that was over before Tether woke (\(unanswered.calls))")
        check(unanswered.callMessages.first == [0x08, 1]
              && unanswered.callMessages.last == CallCodec.missedCallPacket(name: "Missed call earlier", number: "",
                                                                            when: unanswered.clock.now.addingTimeInterval(-5)),
              "its card says that it was earlier")
        let answered = late { rings($0); $0.session.callAnswered(); $0.session.callEnded(missed: false) }
        check(answered.started == 0 && !answered.calls.contains(talk) && !answered.calls.contains(missed),
              "nor for one that was answered (\(answered.calls))")
        let connecting = told { rig in
            rig.connect()
            rig.clock.advance(0.5)
            rings(rig)
            rig.clock.advance(4)
        }
        check(connecting == [ring], "a band that gets ready within that half second rings once (\(connecting))")

        let found = SessionRig()
        found.link()
        found.session.ring(name: "Find my band", timeout: 25)
        found.clock.advance(3)
        overBefore(found)
        found.clock.advance(5)
        check(found.session.ringing && found.calls == [ring], "a call that is over doesn't stop the band ringing to be found")
        found.session.stopRinging()
        found.clock.advance(3)
        check(found.calls == [ring, idle, missed], "its card comes after that (\(found.calls))")
    }

    do { // calls close to each other
        let rig = SessionRig()
        rig.link()
        rings(rig)
        rig.clock.advance(20)
        let first = rig.clock.now
        rangOut(rig)
        rig.clock.advance(1)
        rings(rig)
        rig.clock.advance(10)
        check(rig.calls == [ring, idle, ring], "the card of a missed call doesn't come while the band rings again (\(rig.calls))")
        rig.session.callAnswered()
        rig.clock.advance(1200)
        check(rig.calls == [ring, idle, ring, talk], "nor during the call (\(rig.calls))")
        rig.session.callEnded(missed: false)
        rig.clock.advance(3)
        check(rig.calls == [ring, idle, ring, talk, idle, missed] && rig.callMessages.last == card(first),
              "it comes after it, however long that was, with its own time (\(rig.calls))")
        let declined = told {
            $0.link()
            rings($0)
            $0.clock.advance(20)
            rangOut($0)
            rings($0)
            $0.clock.advance(5)
            $0.say(SapService.call, [1])
        }
        check(declined == [ring, idle, ring, idle, missed], "or once the band was told to be quiet (\(declined))")

        let two = told {
            $0.link()
            rings($0)
            $0.clock.advance(10)
            rings($0)                       // another call, and the first one is answered at once
            $0.clock.advance(0.2)
            $0.session.callAnswered()
            $0.clock.advance(70)
        }
        check(two == [ring, talk], "an answer quiets the band, also when another call has just come (\(two))")
        let slept = SessionRig()
        slept.link()
        rings(slept)
        slept.clock.advance(20)
        slept.session.stopRinging(reason: "timeout")   // iOS is about to suspend Tether
        let rang = slept.clock.now.addingTimeInterval(-20)
        slept.clock.advance(1200)
        slept.session.callEnded(missed: true, name: "Missed call", lateName: "Missed call earlier", at: rang)
        slept.clock.advance(3)
        check(slept.callMessages.last == CallCodec.missedCallPacket(name: "Missed call", number: "", when: rang),
              "a call whose end Tether hears of 20 minutes later shows with the time it rang")
    }

    do { // the phone's clock is set back
        let rang = told { rings($0); $0.clock.now -= 3600; $0.link() }
        check(rang == [], "a call from before the clock was set back doesn't ring for an hour (\(rang))")
        let shown = told { rings($0); rangOut($0); $0.clock.now -= 3600; $0.link() }
        check(shown == [], "and one missed before that isn't shown with a time to come (\(shown))")
    }

    do { // the band starts over on the same link
        let rig = SessionRig()
        rig.link()
        rings(rig)
        rig.clock.advance(5)
        rig.connect()
        check(!rig.session.ringing && rig.stopped == ["restart"],
              "a band that starts over has stopped ringing, and the app hears of it")
        rig.clock.advance(0.6)
        check(rig.session.ringing && rig.started == 2 && rig.calls == [ring, ring],
              "it rings again once it is ready (\(rig.calls))")
        let silent = SessionRig.after { $0.link(); $0.connect(); $0.clock.advance(0.6) }
        check(silent.stopped.isEmpty && silent.started == 0, "without a call nothing is said to have stopped")
    }

    let find = SessionRig.after { $0.link(); $0.session.ring(name: "Find my band", timeout: 30) }
    check(find.started == 1 && find.session.ringing, "finding the band is told like a call: it began to ring")
}

// MARK: Messages and the battery

/// iOS notices a lost link seconds after the band went. A message written meanwhile is still waiting for its answer
/// then, so the app knows that it never arrived and can send it again.
private func lostLinkChecks() {
    for written in [1.0, 4, 9] {   // seconds after the band went; iOS reports the lost link after 10
        let rig = SessionRig()
        rig.link()
        rig.clock.advance(3)
        rig.clock.advance(written)
        check(rig.session.sendNotification(title: "Mum", text: "Call me", app: .messages) != nil, "a message goes out")
        rig.clock.advance(10 - written)
        let before = rig.results.count
        rig.drop()
        rig.clock.advance(60)
        check(before == 0 && rig.results.isEmpty,
              "a message written \(written) s after the band went isn't reported as unanswered")
    }
    check(BandSession.noteTimeout > 10, "the answer is waited for longer than iOS takes to report a lost link")
}

/// Only a reading that came from the band counts as a fresh one.
private func batteryChecks() {
    let rig = SessionRig()
    var fresh: [Int?] = []
    var order: [String] = []
    rig.session.onInfo = { order.append("info") }
    rig.session.onBattery = {
        order.append("battery")
        fresh.append(rig.session.battery?.percent)
    }
    rig.link()
    rig.say(SapService.settings, [0x42, 5, 18, 6, 0])
    check(fresh == [18] && order.suffix(2) == ["info", "battery"],
          "a reading is reported as fresh, after the info changed (\(order))")
    rig.drop()
    rig.clock.advance(50 * 60)
    order = []
    rig.connect()
    rig.clock.advance(0.4)
    check(order == ["info"] && rig.session.battery?.percent == 18,
          "the band's version during the setup isn't a fresh reading (\(order))")
    rig.clock.advance(0.6)
    rig.say(SapService.settings, [0x42, 5, 86, 6, 0])
    check(fresh == [18, 86], "the band's own answer is (\(fresh))")
}

// MARK: The log

/// Whatever the band measured, the log only says what kind of data came and how much of it.
private func logChecks() {
    let now: Int64 = 1_797_000_000_000
    var sequence = 0x2100

    for kind in Made.kinds(now) {
        let rig = SessionRig()
        rig.link()
        rig.clock.advance(2)
        let type = Int(kind.data.first ?? 0)
        var unread = kind.data
        if unread.count > 1 { unread[1] = 7 }   // no record starts like this, so Tether can't read any of them
        for data in [kind.data, unread] {
            sequence += 1
            let batch = Made.batch(sequence, data, at: now)
            check(!Logged.fours(Array(data.dropFirst())).isDisjoint(with: Logged.fours(Array(batch.prefix(60)))),
                  "\(kind.name): the first 60 bytes of the batch hold readings")
            rig.say(SapService.health, batch)
            let head = "RX HEALTH " + Array(batch.prefix(6)).hex + "… (\(batch.count) bytes)"
            check(rig.logs.contains(head + "  [SYNC_DATA request type \(type)]"),
                  "\(kind.name): a batch is logged by its sequence, kind and size")

            for size in [200, 964] {
                let chunks = Made.chunks(batch, size: size)
                for chunk in chunks { rig.say(SapService.health, chunk) }
                let head = "RX HEALTH " + Array(chunks[0].prefix(12)).hex
                check(rig.logs.contains { $0.hasPrefix(head) && $0.hasSuffix("  [CHUNK request]") },
                      "\(kind.name): a transfer in chunks of \(size) is logged by its number and what it brings")
            }
            // A chunk goes missing, and frames arrive damaged.
            let chunks = Made.chunks(batch, size: 200)
            for (i, chunk) in chunks.enumerated() where i != 1 { rig.say(SapService.health, chunk) }
            for frame in Made.frames(batch) {
                for at in [0, 5, frame.count - 1] {
                    var damaged = frame
                    damaged[at] ^= 0x10
                    rig.session.receive(damaged)
                }
            }
        }
        rig.clock.advance(60)
        check(rig.logs.contains { $0.hasPrefix("HEALTH transfer refused: 3f0") } &&
              rig.logs.contains { $0.hasPrefix("RX undecodable (Invalid SAP frame CRC") },
              "\(kind.name): the broken transfer and the damaged frames are in the log")
        let readings = Logged.fours(Array(kind.data.dropFirst())).union(Logged.fours(Array(unread.dropFirst())))
        let telling = rig.logs.filter { !Logged.inLine($0).isDisjoint(with: readings) }
        check(telling.isEmpty,
              "\(kind.name): no line of the log holds four bytes in a row of the readings (\(telling.prefix(2)))")
        let long = rig.logs.filter { line in
            ["[SYNC_DATA request", "[CHUNK request", "undecodable"].contains { line.contains($0) } &&
                Logged.bytes(line).contains { $0.count > 12 }
        }
        check(long.isEmpty, "\(kind.name): nor more than the first 12 bytes of a message with data (\(long.prefix(2)))")
    }

    do { // the daily goals, sent and reported
        let rig = SessionRig()
        rig.link()
        rig.clock.advance(20)
        let goals = ActivityGoals(steps: 8123, activeMinutes: 97, calories: 543)
        check(rig.session.health.sendGoals(goals, revision: rig.clock.now, recordId: UUID()), "the goals go out")
        let packet = rig.sent.last?.message ?? []
        let head = Array(packet.dropFirst().prefix(5)).hex + "… (\(packet.count) bytes)  [SYNC_DATA "
        check(rig.logs.contains("TX HEALTH 82" + head + "request type 9]"), "the goals are logged by their size only")
        rig.say(SapService.health, packet)
        rig.say(SapService.health, [0x42] + Array(packet.dropFirst()))
        check(rig.logs.contains("RX HEALTH 82" + head + "request type 9]") &&
              rig.logs.contains("RX HEALTH 42" + head + "response type 9]"),
              "and so are the ones the band reports, in a batch or in an answer")
        let steps = le4(goals.steps).hex
        check(packet.hex.contains(steps) && !rig.logs.contains { $0.contains(steps) }, "no line holds the steps goal")
    }

    do { // messages Tether doesn't know the inside of, and the ones without readings
        let rig = SessionRig()
        rig.link()
        rig.clock.advance(20)
        for first: UInt8 in [0x04, 0x84, 0x07, 0x87, 0x02, 0x32] {
            rig.say(SapService.health, [first, 1, 0x47, 0x42, 0x4e, 0x47, 0x42, 0x4e])
            let head = "RX HEALTH " + [first, 1].hex + "… (8 bytes)"
            check(rig.logs.contains { $0.hasPrefix(head) && !$0.contains(" type ") },
                  "a message Tether can't read (\([first].hex)) is logged by its first two bytes and its size")
        }
        check(!rig.logs.contains { $0.contains("47424e") }, "and not by what is in it")

        let request = rig.sent.first { $0.service == SapService.health && $0.message.first == 0x03 }?.message ?? []
        check(request.count == 31 && rig.logs.contains("TX HEALTH " + request.hex + "  [REQUEST_DATA request]"),
              "what Tether asks for stays readable")
        let batch = Made.batch(0x2f01, Made.hearts(1, now), at: now)
        rig.say(SapService.health, batch)
        check(rig.logs.contains { $0.hasPrefix("TX HEALTH 4202e0012f04020101  [") },
              "so does the answer to a batch, with its yes")
        rig.say(SapService.health, [0xc2, 3, 0xe0, 1, 0x2f, 4, 2, 1, 0, 5, 3, 9, 8, 7])
        check(rig.logs.contains { $0.hasPrefix("RX HEALTH c203e0012f04020100… (14 bytes)") },
              "or no, in a longer one")
        for chunk in Made.chunks(batch, size: 40) { rig.say(SapService.health, chunk) }
        check(rig.logs.contains("TX HEALTH 3e0902000000  [CHUNK_ACK request]"), "and the answer to a transfer")
    }

    for (mtu, length) in [(500, 4), (200, 2)] {   // frames that can't be read; their length and its check: 4 bytes or 2
        let rig = SessionRig(mtu: mtu)
        rig.link()
        let frames = Made.frames(Made.batch(0x2f02, Made.hearts(28, now), at: now), mtu: mtu)
        for frame in frames {
            var damaged = frame
            damaged[damaged.count - 1] ^= 1
            rig.session.receive(damaged)
        }
        let lines = rig.logs.filter { $0.hasPrefix("RX undecodable (Invalid SAP frame CRC") }
        let heads = frames.enumerated().map { i, frame in Array(frame.prefix(length + (i == 0 ? 4 : 2))).hex }
        check(frames.count > 2 && lines.map { String($0.split(separator: " ").last ?? "") } == heads,
              "at MTU \(mtu) a damaged frame is logged by what comes before its data (\(lines))")
    }
}

/// The log of an earlier build loses its readings and keeps everything else.
private func earlierLogChecks() {
    let now: Int64 = 1_797_000_000_000
    /// A health message the way earlier builds logged it: its first 60 bytes.
    func line(_ direction: String, _ m: [UInt8]) -> String {
        "2026-12-20 10:00:00.000  \(direction) HEALTH " + Array(m.prefix(60)).hex + (m.count > 60 ? "…" : "") +
            (HealthCodec.describe(m).map { "  [\($0)]" } ?? "")
    }
    var old: [String] = []
    var readings: Set<UInt32> = []
    for (i, kind) in Made.kinds(now).enumerated() {
        let batch = Made.batch(0x2200 + i, kind.data, at: now)
        readings.formUnion(Logged.fours(Array(kind.data.dropFirst())))
        old.append(line("RX", batch))
        old += Made.chunks(batch, size: 200).map { line("RX", $0) }
        old += Made.frames(batch).map { frame in
            "2026-12-20 10:00:01.000  RX undecodable (Invalid SAP frame CRC, \(frame.count) bytes) " +
                Array(frame.prefix(40)).hex
        }
    }
    let goals = GoalCodec.packet(ActivityGoals(steps: 8123, activeMinutes: 97, calories: 543), sequence: 9,
                                 revision: Date(timeIntervalSince1970: 1_797_000_000), timeZone: .current,
                                 recordId: UUID())
    old.append(line("TX", goals ?? []))
    let kept = [
        "2026-12-20 09:59:58.000  Tether 41 (test)",
        line("TX", HealthCodec.hostCapabilityRequest),
        line("TX", HealthCodec.requestData(sequence: 10_001, now: Date(timeIntervalSince1970: 1_797_012_345))),
        line("TX", [0x42, 2, 0xe0, 7, 0x22, 4, 2, 1, 1]),
        line("TX", [0x3e, 9, 12, 0, 0, 0]),
        line("RX", [0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 0x01, 0xa1, 0x04, 0x33, 0xa3, 0x11]),
        "2026-12-20 10:00:02.000  RX NOTI 4d08000101010201030104010503070106023470",
        "2026-12-20 10:00:03.000  saved 174 step minutes, 2026-12-19 20:06 to 2026-12-19 22:59",
        "2026-12-20 10:00:04.000  RX undecodable (Frame too short, 3 bytes) 000301",
        "",
    ]
    let text = (old + kept).joined(separator: "\n")
    let clean = BandSession.withoutReadings(text)
    let lines = clean.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    check(old.contains { !Logged.inLine($0).isDisjoint(with: readings) }, "an earlier build's log holds readings")
    let telling = lines.filter { !Logged.inLine($0).isDisjoint(with: readings) }
    check(telling.isEmpty && !clean.contains(le4(8123).hex), "without them no line does (\(telling.prefix(2)))")
    check(lines.count == old.count + kept.count && Array(lines.suffix(kept.count)) == kept,
          "every line is still there, and the others are as they were")
    check(lines.first == "2026-12-20 10:00:00.000  RX HEALTH 8203e0002207…  [SYNC_DATA request type 7]",
          "what kind of data it was stays (\(lines.first ?? ""))")
    check(zip(old, lines).allSatisfy { $0.prefix(35) == $1.prefix(35) }, "and so does when it came")
    check(BandSession.withoutReadings(clean) == clean, "a second time changes nothing")
    check(BandSession.withoutReadings("") == "" && BandSession.withoutReadings("RX HEALTH \n") == "RX HEALTH \n",
          "an empty log stays empty")

    let rig = SessionRig()
    rig.link()
    for (i, kind) in Made.kinds(now).enumerated() {
        let batch = Made.batch(0x2300 + i, kind.data, at: now)
        for message in [batch] + Made.chunks(batch, size: 200) { rig.say(SapService.health, message) }
        rig.session.receive(Array(batch.prefix(120)))
    }
    rig.clock.advance(20)
    let log = rig.logs.joined(separator: "\n")
    check(rig.logs.count > 100 && BandSession.withoutReadings(log) == log,
          "a log written without readings stays as it is")
}

/// The band's answer about itself, in the order a real one has it: the log keeps its software version and leaves out
/// its serial number, and an earlier build's log loses it.
private func serialNumberChecks() {
    let version: [UInt8] = [1, 12] + Array("R390XXU0AZE2".utf8)
    let serial = Array("R0XX000X00X".utf8)
    var rest: [UInt8] = [2, 11] + Array("Galaxy Fit3".utf8)
    rest += [3] + Array("SM-R390".utf8) + [4, 1, 5] + serial + [6] + Array("SM-R390XXXXXXX".utf8)
    let answer: [UInt8] = [0x41] + version + rest
    let head = "RX OOBE " + ([0x41] + version).hex + "…"

    let rig = SessionRig()
    rig.link()
    rig.say(SapService.oobe, answer)
    check(rig.session.firmware == "R390XXU0AZE2" && rig.logs.contains(head + " (\(answer.count) bytes)"),
          "the band's answer about itself is logged up to its software version")
    // The same without the version in front: nothing says then where the serial number is.
    rig.say(SapService.oobe, [0x41] + rest)
    check(rig.logs.contains("RX OOBE 4102… (\(rest.count + 1) bytes)"), "in another order, by its first two bytes")
    rig.say(SapService.oobe, [0x42] + version + rest)
    check(rig.logs.contains("RX OOBE " + Array(([0x42] + version + rest).prefix(60)).hex + "…"),
          "the band's other setup answers stay whole")
    let telling = rig.logs.filter { !$0.contains("RX OOBE 42") && $0.contains(serial.hex) }
    check(telling.isEmpty, "no line holds the serial number (\(telling))")

    let time = "2026-12-20 10:00:00.000  "
    let old = time + "RX OOBE " + Array(answer.prefix(60)).hex + "…"
    let clean = BandSession.withoutReadings(old)
    check(old.contains(serial.hex) && clean == time + head,
          "an earlier build's log loses it and keeps the version (\(clean))")
    check(BandSession.withoutReadings(clean) == clean, "once is enough")
    let others = ["RX OOBE 41", "RX OOBE 41010c", "RX OOBE 4201000200", "TX OOBE 01040200000005000e"].map { time + $0 }
    check(others.allSatisfy { BandSession.withoutReadings($0) == $0 }, "the other lines of the setup stay as they are")
}

// MARK: Syncs

/// After a transfer that broke, the band sends it again by itself a minute or two later. A sync meanwhile that brings
/// nothing isn't up to date, and doesn't count as having asked: the next one, and Apple Health, start where it did.
private func brokenTransferChecks() {
    let start = Date(timeIntervalSince1970: 1_797_000_000)
    let again = "The band sends its data again in a minute or two."

    /// A band that was synced `ago` seconds before, was asked, and begins to send 100 minutes of steps.
    func asked(syncedAgo ago: TimeInterval, in folder: URL? = nil) -> (rig: CursorRig, chunks: [[UInt8]]) {
        let store = HealthStore(fileURL: folder?.appendingPathComponent("health.json"))
        let last = start.addingTimeInterval(-ago)
        store.markSynced(last, asked: last, full: true)
        let rig = CursorRig(store: store, now: start)
        rig.connect()
        rig.answer()
        rig.clock.advance(3)
        let now = Int64(start.timeIntervalSince1970 * 1000)
        let steps = Made.steps((1...100).map { now - Int64($0) * Made.minute }, count: 50)
        return (rig, Made.chunks(Made.batch(0x4001, steps, at: now), size: 964))
    }
    func isAsBefore(_ store: HealthStore, _ ago: TimeInterval) -> Bool {
        let last = start.addingTimeInterval(-ago)
        return store.lastSync == last && store.lastAsked == last && store.lastFullSync == last
    }
    func steps(_ rig: CursorRig) -> Int { rig.store.recentDays(now: rig.clock.now).reduce(0) { $0 + $1.steps } }

    // The transfer breaks: a chunk goes missing, or nothing more comes. The last sync was minutes ago (nothing new
    // is normal then) or hours ago (Tether then asks for everything to be sure).
    for (name, missing, ago) in [("a chunk goes missing", true, 600.0), ("a chunk goes missing", true, 7200),
                                 ("the transfer stops half-way", false, 600),
                                 ("the transfer stops half-way", false, 7200)] {
        let (rig, chunks) = asked(syncedAgo: ago)
        if missing {
            for (i, chunk) in chunks.enumerated() where i != 1 { rig.sync.handle(chunk) }
        } else {
            for chunk in chunks.prefix(3) { rig.sync.handle(chunk) }
        }
        rig.clock.advance(HealthSync.quietTimeout + 1)
        check(rig.outcomes == [.wentQuiet] && rig.status == again && steps(rig) == 0,
              "\(name): the sync says that the band sends it again (\(rig.status))")
        rig.clock.advance(10)
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(25)
        check(rig.outcomes == [.wentQuiet, .wentQuiet] && rig.status == again,
              "a sync before that, answered with nothing, isn't up to date (\(rig.outcomes), \(rig.status))")
        check(isAsBefore(rig.store, ago), "and leaves the sync times where they were")
        check(rig.requests.count == 2, "it doesn't ask for everything either (\(rig.requests.count) requests)")
        check(rig.logs.contains { $0.hasPrefix("health sync: the band still has to send a broken transfer again; ") },
              "the log says why")
        rig.clock.advance(62)   // 87 s after the request
        for chunk in chunks {
            rig.sync.handle(chunk)
            rig.clock.advance(0.25)
        }
        rig.clock.advance(5)
        check(rig.outcomes == [.wentQuiet, .wentQuiet, .completed] && steps(rig) == 5000 && rig.status == "Up to date.",
              "the transfer comes again, whole: all of it is here (\(steps(rig)) steps, \(rig.status))")
        check(rig.store.lastAsked == start.addingTimeInterval(-ago), "the next sync still starts before those hours")
        rig.clock.advance(300)
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(20)
        check(rig.outcomes.count == 4 && rig.outcomes.last == .completed &&
              rig.status == "Up to date. No new data on the band." && rig.store.lastAsked == rig.requestTimes.last,
              "after that a sync that brings nothing is up to date again (\(rig.outcomes), \(rig.status))")
    }

    /// A band that owes a transfer, ten seconds after the sync in which it broke.
    func owing() -> (rig: CursorRig, chunks: [[UInt8]]) {
        let made = asked(syncedAgo: 600)
        for (i, chunk) in made.chunks.enumerated() where i != 1 { made.rig.sync.handle(chunk) }
        made.rig.clock.advance(HealthSync.quietTimeout + 10)
        return made
    }
    do { // other data in between
        let (rig, _) = owing()
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(1)
        rig.sendSteps(5)
        rig.clock.advance(10)
        check(rig.outcomes == [.wentQuiet, .wentQuiet] && rig.status == again,
              "other data in between: the transfer is still to come (\(rig.outcomes), \(rig.status))")
        check(steps(rig) == 50 && isAsBefore(rig.store, 600), "it is kept, and the sync times stay (\(steps(rig)))")
    }
    do { // it never comes
        let (rig, _) = owing()
        rig.clock.advance(HealthSync.resendTime)
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(20)
        check(rig.outcomes == [.wentQuiet, .completed] && rig.store.lastAsked == rig.requestTimes.last,
              "ten minutes later the band has given up, and syncs count again (\(rig.outcomes))")
    }
    do { // a new link: the band starts from the beginning
        let (rig, _) = owing()
        rig.sync.reset()
        rig.connect()
        rig.answer()
        rig.clock.advance(20)
        check(rig.outcomes == [.wentQuiet, .completed],
              "a new link knows nothing of a transfer that broke on the old one (\(rig.outcomes))")
    }
    do { // the phone's clock is set back an hour
        let (rig, _) = owing()
        rig.clock.now -= 3600
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(20)
        check(rig.outcomes == [.wentQuiet, .completed],
              "a clock that goes back doesn't make it wait for an hour (\(rig.outcomes))")
    }
    do { // it comes again but can't be stored, so it isn't confirmed: it is still to come
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tether-owed-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (rig, chunks) = asked(syncedAgo: 600, in: dir)
        for (i, chunk) in chunks.enumerated() where i != 1 { rig.sync.handle(chunk) }
        rig.clock.advance(HealthSync.quietTimeout + 1)
        try? FileManager.default.removeItem(at: dir)
        for chunk in chunks { rig.sync.handle(chunk) }
        rig.clock.advance(5)
        let confirmed = rig.sent.contains { $0.starts(with: [0x3e, 9]) || $0.starts(with: [0x42, 2, 0xe0, 0x01, 0x40]) }
        check(rig.outcomes == [.wentQuiet, .storeFailed] && !confirmed,
              "a transfer that comes again but can't be stored isn't confirmed (\(rig.outcomes))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(20)
        check(rig.outcomes.last == .wentQuiet && rig.status == again,
              "so the band still has it (\(rig.outcomes), \(rig.status))")
        for chunk in chunks { rig.sync.handle(chunk) }
        rig.clock.advance(5)
        check(rig.outcomes.last == .completed && steps(rig) == 5000,
              "until it has come and is stored (\(rig.outcomes))")
    }
}

/// A last sync in the future, from before the phone's clock was set back, says nothing about what is new.
private func futureSyncChecks() {
    let start = Date(timeIntervalSince1970: 1_797_000_000)
    for (name, last, asks) in [("an hour ahead", 3600.0, 2), ("a day ahead", 86_400, 2), ("ten minutes ago", -600, 1),
                               ("right now", 0, 1)] {
        let store = HealthStore(fileURL: nil)
        let asked = start.addingTimeInterval(-7200)
        store.markSynced(asked, asked: asked, full: true)
        store.markSynced(start.addingTimeInterval(last))
        let rig = CursorRig(store: store, now: start)
        rig.connect()
        rig.answer()
        rig.clock.advance(HealthSync.firstDataWait + 1)
        let meaning = asks == 2 ? "when nothing comes, Tether asks for everything" : "nothing new is normal"
        check(rig.requests.count == asks, "a last sync \(name): \(meaning) (\(rig.requests.count) requests)")
        check(!rig.logs.contains { $0.contains("nothing new since the last sync -") }, "the log names no time to come")
    }
}

// MARK: The band's clock

/// The band is told the time in the setup, and again when the iPhone's offset from UTC, clock style or language isn't
/// the one it was told: iOS tells an app in the background late, or while the band is still being set up.
private func bandClockChecks() {
    /// The offset from UTC in seconds of every time the band was told.
    func told(_ rig: SessionRig) -> [Int] {
        rig.sent.compactMap { service, message -> Int? in
            guard service == SapService.oobe, message.first == 0x83, message.count > 8 else { return nil }
            let end = message.count - 6   // 4, the sign, two bytes of offset, 5, the clock style
            guard message[end] == 4 else { return nil }
            let seconds = Int(message[end + 2]) + Int(message[end + 3]) * 256
            return message[end + 1] == 1 ? -seconds : seconds
        }
    }
    let berlin = TimeZone(identifier: "Europe/Berlin") ?? .current, india = TimeZone(identifier: "Asia/Kolkata") ?? .current
    let summer = Date(timeIntervalSince1970: TimeInterval(ms("2026-03-29T01:00:00Z") / 1000))

    var rig = SessionRig()
    rig.link()
    check(rig.phases.last == .ready && told(rig) == [19_800] && !rig.session.syncTimeIfNeeded() && told(rig) == [19_800],
          "the band is told the time once, in the setup (\(told(rig)))")

    rig = SessionRig()
    rig.phone.timeZone = berlin
    rig.clock.now = summer.addingTimeInterval(-0.4)   // it's told at 0.36 s and ready at 0.56 s
    rig.link()
    check(told(rig) == [3_600, 7_200], "summer time that begins while the band is set up reaches it (\(told(rig)))")

    rig = SessionRig()
    rig.phone.timeZone = berlin
    rig.clock.now = summer.addingTimeInterval(-3_600)
    rig.link(3_500)
    let before = rig.session.syncTimeIfNeeded()
    rig.clock.advance(200)
    check(!before && rig.session.syncTimeIfNeeded() && !rig.session.syncTimeIfNeeded() && told(rig) == [3_600, 7_200],
          "and so does one that begins while it's connected, once (\(told(rig)))")
    rig.phone.timeZone = india
    check(rig.session.syncTimeIfNeeded() && told(rig).last == 19_800, "a flight counts too")
    rig.phone.hour24 = true
    check(rig.session.syncTimeIfNeeded() && rig.sent.last?.message.last == 1, "and the other clock style")
    rig.phone.languageTag = "de-DE"
    check(rig.session.syncTimeIfNeeded() && !rig.session.syncTimeIfNeeded(), "and another language")

    // The iPhone's time is set by hand: iOS says so at any moment.
    for (at, times) in [(0.1, 1), (0.4, 2), (0.6, 2)] {
        rig = SessionRig()
        rig.connect()
        rig.clock.advance(at)
        let now = rig.session.syncTime()
        rig.clock.advance(1)
        check(now == (at == 0.6) && told(rig).count == times,
              "a time set by hand \(at) s after the handshake is told by the time the band is ready (\(told(rig).count) times)")
    }

    rig = SessionRig()
    rig.link()
    rig.drop()
    rig.connect(setup: [0.3])   // the band answers the first step only
    rig.clock.advance(BandSession.setupStallTimeout + 1)
    check(rig.phases.last == .ready && told(rig).count == 2, "a band whose setup stalls is told the time nevertheless")
}

// MARK: Stand-ins

/// A band session on a fake clock, with a band at its other end. That band keeps its batches until Tether confirms
/// them, and repeats the first one at every request until then, as a real one does.
private final class SessionRig {
    let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
    let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "Asia/Kolkata"))
    private(set) var session: BandSession!
    /// Every message Tether sent, put together from its frames.
    private(set) var sent: [(service: Int, message: [UInt8])] = []
    private(set) var logs: [String] = []
    private(set) var phases: [BandSession.Phase] = []
    private(set) var results: [Int32] = []
    private(set) var outcomes: [HealthSync.Outcome] = []
    private(set) var started = 0
    private(set) var stopped: [String] = []
    /// What the band still has for Tether, in the order it sends it.
    var batches: [[UInt8]] = []
    /// Runs the moment the band is ready.
    var whenReady: (() -> Void)?
    /// The iPhone's language, clock style and time zone.
    var phone = BandSession.Settings(languageTag: "en-IN", hour24: false, timeZone: TimeZone(identifier: "Asia/Kolkata") ?? .current)
    private let mtu: Int
    private let fromTether = SapReassembler()
    /// Answers the band still has to give belong to one link.
    private var linkNumber = 0

    init(icons: Bool = false, mtu: Int = 500) {
        self.mtu = mtu
        let clock = self.clock
        session = BandSession(store: store, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                              write: { [unowned self] in self.hear($0) },
                              log: { [unowned self] in self.logs.append($0) },
                              settings: { [unowned self] in self.phone })
        session.onPhase = { [unowned self] phase in
            self.phases.append(phase)
            if phase == .ready { self.whenReady?() }
        }
        session.onNoteResult = { [unowned self] sequence, _ in self.results.append(sequence) }
        session.onRingingStarted = { [unowned self] in self.started += 1 }
        session.onRingingStopped = { [unowned self] in self.stopped.append($0) }
        session.health.onFinished = { [unowned self] in self.outcomes.append($0) }
        if icons {
            session.iconProvider = { _, size in
                NotificationIcon(size: size, rgba: [UInt8](repeating: 0x7f, count: size * size * 4))
            }
        }
    }

    /// A rig after `events`.
    static func after(_ events: (SessionRig) -> Void) -> SessionRig {
        let rig = SessionRig()
        events(rig)
        return rig
    }

    var nowMs: Int64 { Int64(clock.now.timeIntervalSince1970 * 1000) }

    var callMessages: [[UInt8]] { sent.filter { $0.service == SapService.call }.map { $0.message } }

    /// What the band was told about calls, in order: its states, and "missed" for a missed call's card.
    var calls: [String] {
        callMessages.compactMap { message -> String? in
            switch message.prefix(2) {
            case [3, 0]: return "idle"
            case [3, 1]: return "ringing"
            case [3, 2]: return "offhook"
            default: return message.first == 0x86 ? "missed" : nil
            }
        }
    }

    /// The band's handshake, and then its answers to the four setup steps and to the question for its icon format, each
    /// so many seconds later.
    func connect(setup: [Double] = [0.3, 0.36, 0.42, 0.56], icons: Double? = nil) {
        linkNumber += 1
        var handshake = [UInt8](repeating: 0, count: 105)
        handshake[0] = 104
        handshake[1] = 0x14
        handshake[0x2c] = UInt8(mtu >> 8)
        handshake[0x2d] = UInt8(mtu & 0xff)
        session.receive(handshake)
        let answers: [[UInt8]] = [[0x41] + Array("..R390XXU0AZE2..".utf8), [0x42, 1, 0], [0x43], [0x44]]
        for (at, answer) in zip(setup, answers) { later(at) { $0.say(SapService.oobe, answer) } }
        if let icons {
            later(icons) { $0.say(SapService.notifications, h("4d08000101010201030104010503070106023470")) }
        }
    }

    /// Connects, up to just after the band is ready.
    func link(_ seconds: Double = 0.6) {
        connect()
        clock.advance(seconds)
    }

    /// The link is lost.
    func drop() {
        linkNumber += 1
        session.reset()
        fromTether.reset()
    }

    /// The band sends one message.
    func say(_ service: Int, _ message: [UInt8]) {
        for frame in (try? SapCodec.encodeMessage(service: service, message: message, transportMtu: mtu)) ?? [] {
            session.receive(frame)
        }
    }

    private func later(_ seconds: Double, _ work: @escaping (SessionRig) -> Void) {
        let number = linkNumber
        clock.schedule(seconds) { [unowned self] in
            if self.linkNumber == number { work(self) }
        }
    }

    /// One frame from Tether. Its answer to the handshake isn't one and goes by.
    private func hear(_ frame: [UInt8]) {
        guard let piece = try? SapCodec.decodeFrame(frame), let whole = fromTether.push(piece) else { return }
        sent.append((whole.service, whole.message))
        guard whole.service == SapService.health else { return }
        let m = whole.message
        if m == HealthCodec.hostCapabilityRequest {
            later(0.1) { $0.say(SapService.health, h("a017e03a27a001a10433a311")) }
        } else if m.first == 0x03 && m.count > 3 {
            let yes: [UInt8] = [0x43, m[1], m[2], m[3], 4, 2, 1, 1]
            later(0.3) { $0.say(SapService.health, yes) }
            later(1) { $0.sendFirstBatch() }
        } else if let first = batches.first, m == [0x42, 2, 0xe0, first[3], first[4], 4, 2, 1, 1] {
            batches.removeFirst()
            later(0.1) { $0.sendFirstBatch() }
        }
    }

    private func sendFirstBatch() {
        guard let batch = batches.first else { return }
        let messages = batch.count <= 970 ? [batch] : Made.chunks(batch, size: 964)
        for message in messages { say(SapService.health, message) }
    }
}

/// Health data as the band sends it, with made-up values.
private enum Made {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000

    /// One batch: its data, then the band's DeviceInfo (27 bytes).
    static func batch(_ sequence: Int, _ data: [UInt8], at: Int64) -> [UInt8] {
        var out: [UInt8] = [0x82, 3, 0xe0, UInt8(sequence & 0xff), UInt8(sequence >> 8)]
        out += data
        out += [5, 0x19, 1, 0x19, 2, 0x4c, 0x27, 3, 5, 3, 4]
        out += bandSeconds(at)
        out.append(5)
        out += bandSeconds(at)
        out.append(6)
        out += bandSeconds(at)
        out += [7, 1]
        return out
    }

    /// A batch in chunks, each with its number.
    static func chunks(_ batch: [UInt8], size: Int) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for at in stride(from: 0, to: batch.count, by: size) {
            var chunk: [UInt8] = [0x3f, at == 0 ? 0x08 : at + size >= batch.count ? 0x0a : 0x09]
            chunk += le4(at / size)
            chunk += batch[at..<min(batch.count, at + size)]
            out.append(chunk)
        }
        return out
    }

    /// The frames of a health message.
    static func frames(_ message: [UInt8], mtu: Int = 500) -> [[UInt8]] {
        (try? SapCodec.encodeMessage(service: SapService.health, message: message, transportMtu: mtu)) ?? []
    }

    /// Records that carry their length, behind their kind.
    static func records(_ type: UInt8, _ bodies: [[UInt8]]) -> [UInt8] {
        var out = [type]
        for (i, body) in bodies.enumerated() {
            out.append(i == bodies.count - 1 ? 0 : 1)
            out += le4(body.count)
            out += body
        }
        return out
    }

    /// The times most records begin with: 30 bytes.
    static func times(_ start: Int64, _ end: Int64) -> [UInt8] {
        var out: [UInt8] = []
        for (field, value) in [(5, bandSeconds(start)), (1, bandSeconds(start)), (2, bandSeconds(end)),
                               (3, le4(19_800_000)), (151, le4(100_000)), (153, le4(100_000))] {
            out.append(UInt8(field))
            out += value
        }
        return out
    }

    /// Minutes of steps, 58 bytes each.
    static func steps(_ starts: [Int64], count: Int) -> [UInt8] {
        var out: [UInt8] = [7]
        for (i, start) in starts.enumerated() {
            out.append(i == starts.count - 1 ? 0 : 1)
            for (field, value) in [(5, bandSeconds(start)), (1, bandSeconds(start)), (2, bandSeconds(start + minute)),
                                   (3, le4(19_800_000)), (16, le4(count)), (17, f32le(Float(count) * 0.71)),
                                   (18, f32le(1.23)), (19, f32le(4.56)), (20, le4(0)), (21, le4(count)),
                                   (22, le4(60_000))] {
                out.append(UInt8(field))
                out += value
            }
            out += [23, 3]
        }
        return out
    }

    /// A heart reading (41 bytes), or an hourly record with its first `minutes` minutes.
    static func heart(_ start: Int64, value: UInt8, low: UInt8, high: UInt8, minutes: Int) -> [UInt8] {
        var out = times(start, start + (minutes > 0 ? hour - minute : minute))
        out += [32, value, 33, low, 34, high, 37, 0, 0, 35, 0]
        guard minutes > 0 else { return out }
        out.append(36)
        out += le4(4 * minutes)
        for i in 0..<minutes { out += [UInt8(i), value, low, high] }
        return out
    }

    /// Heart readings, one an hour.
    static func hearts(_ count: Int, _ now: Int64) -> [UInt8] {
        records(10, (0..<count).map { heart(now - Int64($0 + 1) * hour, value: 71, low: 64, high: 88, minutes: 0) })
    }

    /// An id. The log may name a night by its id, so ids are left out of the search for readings: mostly zeros.
    static func id(_ last: UInt8) -> [UInt8] { [UInt8](repeating: 0, count: 15) + [last] }

    /// A night's sleep.
    static func night(from start: Int64, to end: Int64) -> [UInt8] {
        records(16, [[117] + id(7) + times(start, end) + [83, 81]])
    }

    /// Something of every kind of data a band sends.
    static func kinds(_ now: Int64) -> [(name: String, data: [UInt8])] {
        let bed = now - 9 * hour
        var stages: [UInt8] = [17]
        for i in 0..<12 {
            let start = bed + Int64(i) * 30 * minute
            stages.append(i == 11 ? 0 : 1)
            for (field, value) in [(1, bandSeconds(start)), (2, bandSeconds(start + 30 * minute)), (3, le4(19_800_000)),
                                   (5, bandSeconds(start)), (82, le4(40_001 + i % 4)), (151, le4(100_000)),
                                   (153, le4(100_000)), (85, id(7))] {
                stages.append(UInt8(field))
                stages += value
            }
        }
        var floors: [UInt8] = [141]
        for i in 0..<9 {
            let at = bandSeconds(now - Int64(i + 1) * hour)
            floors += [i == 8 ? 0 : 1, 117]
            floors += id(UInt8(i))
            for (field, value) in [(1, at), (5, at), (2, at), (3, le4(19_800_000)), (16, f32le(3))] {
                floors.append(UInt8(field))
                floors += value
            }
            floors.append(17)
            floors += le4(8)
            floors += f32le(3)
            floors += at
        }
        let moving = (0..<400).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }
        var nights: [[UInt8]] = [], rates: [[UInt8]] = [], stress: [[UInt8]] = [], oxygen: [[UInt8]] = []
        for i in 0..<12 {
            let start = now - Int64(i + 1) * hour
            let evening = bed - Int64(i) * 24 * hour
            let named: [UInt8] = [117] + id(UInt8(i))
            nights.append(named + times(evening, evening + 7 * hour) + [83, 81])
            rates.append(heart(start, value: UInt8(71 + i), low: 64, high: 88, minutes: i % 3 == 0 ? 20 : 0))
            stress.append(times(start, start + hour) + [96, 42, 102, 20, 103, 70])
            oxygen.append(named + times(start, start + hour) + [169, 96, 171, 94, 172, 98])
        }
        var detail: [UInt8] = [117] + id(9) + [5]
        detail += bandSeconds(bed)
        detail += [151] + le4(100_000)
        detail += [153] + le4(100_000)
        detail += [83] + id(7)
        detail += [173] + le4(moving.count)
        detail += moving
        var workout: [UInt8] = [117] + id(3) + times(now - 2 * hour, now - hour)
        for (field, value) in [(18, le4(3_456_789)), (19, f32le(4321)), (20, le4(1001)), (22, le4(5432)),
                               (23, le4(30_001)), (26, f32le(2.34)), (27, f32le(1.23)), (36, f32le(167)),
                               (37, f32le(93))] {
            workout.append(UInt8(field))
            workout += value
        }
        workout += [46] + le4(28 * 12)
        for i in 0..<12 {
            workout += bandSeconds(now - 2 * hour + Int64(i) * 10_000)
            for value: Float in [123.4, 101.2, 3.21, 4.32, 1.23, 12.34] { workout += f32le(value) }
        }
        return [
            ("steps", steps((0..<20).map { now - Int64($0 + 5) * minute }, count: 113)),
            ("heart rate", records(10, rates)),
            ("sleep", records(16, nights)),
            ("sleep stages", stages),
            ("stress", records(19, stress)),
            ("blood oxygen", records(112, oxygen)),
            ("sleep detail", records(139, [detail])),
            ("floors", floors),
            ("workout", records(128, [workout])),
            ("workout weather", records(131, [moving])),
            ("a kind Tether doesn't know", [149, 0] + moving),
        ]
    }
}

/// What the lines of a log give away.
private enum Logged {
    /// Every four bytes in a row, as numbers. Those with several zeros are left out: a message's head has them too.
    static func fours(_ bytes: [UInt8]) -> Set<UInt32> {
        var out: Set<UInt32> = []
        for i in bytes.indices.dropLast(3) {
            let four = bytes[i..<(i + 4)]
            if four.filter({ $0 != 0 }).count > 2 { out.insert(four.reduce(0) { $0 << 8 | UInt32($1) }) }
        }
        return out
    }

    /// The runs of bytes written in hex in a line, of four bytes or more.
    static func bytes(_ line: String) -> [[UInt8]] {
        let runs = line.split { !$0.isHexDigit }.filter { $0.count >= 8 }
        return runs.compactMap { [UInt8](hex: String($0.prefix($0.count / 2 * 2))) }
    }

    static func inLine(_ line: String) -> Set<UInt32> {
        bytes(line).reduce(into: []) { $0.formUnion(fours($1)) }
    }
}
