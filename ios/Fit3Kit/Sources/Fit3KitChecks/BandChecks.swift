// Tether for iPhone. Checks for the band session's features: battery, weather, faces, settings and
// notifications (run by main.swift).
// The notification and icon checks use bytes captured from the owner's band (the icon capability reply,
// the battery push, the clear-all and delete commands) and the vectors of Fit3NotificationCodecTest.kt
// and Fit3NotificationIconSenderTest.kt from yuriyurin/Fit3-App (GPL-3.0-only).
import Foundation
import Fit3Kit

func runBandChecks() {
    // MARK: Helpers (local, so they can't clash with the other check files)

    /// What the session wrote and reported, with the fake time of each frame.
    final class Wire {
        var frames: [[UInt8]] = []
        var times: [Date] = []
        var logs: [String] = []
        var results: [(Int32, Bool?)] = []
        var phases: [BandSession.Phase] = []
        var cleared = 0
        var infos = 0
        var outcomes: [HealthSync.Outcome] = []
        var asked: [(ForwardedApp, Int)] = []
    }

    func solidIcon(_ size: Int, _ pixel: [UInt8]) -> NotificationIcon? {
        NotificationIcon(size: size, rgba: Array([[UInt8]](repeating: pixel, count: size * size).joined()))
    }
    let brand: [UInt8] = [0x25, 0xd3, 0x66, 0xff]

    func makeSession(icons: Bool = true) -> (session: BandSession, clock: FakeClock, wire: Wire) {
        let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
        let wire = Wire()
        let session = BandSession(store: HealthStore(fileURL: nil), clock: { clock.now },
                                  schedule: { clock.schedule($0, $1) },
                                  write: { wire.frames.append($0); wire.times.append(clock.now) },
                                  log: { wire.logs.append($0) },
                                  settings: { .init(languageTag: "en-IN", hour24: false, timeZone: TimeZone(identifier: "Asia/Kolkata")!) })
        session.onNoteResult = { wire.results.append(($0, $1)) }
        session.onPhase = { wire.phases.append($0) }
        session.onBandClearedNotifications = { wire.cleared += 1 }
        session.onInfo = { wire.infos += 1 }
        session.health.onFinished = { wire.outcomes.append($0) }
        if icons {
            // Always a 112 px picture, so the session has to bring it to the size the band asks for.
            session.iconProvider = { app, size in
                wire.asked.append((app, size))
                return app == .other ? nil : solidIcon(112, brand)
            }
        }
        return (session, clock, wire)
    }

    /// The messages the phone sent from frame `start` on, reassembled, with the time each was written.
    func sent(_ wire: Wire, from start: Int = 0) -> [(service: Int, message: [UInt8], at: Date)] {
        let assembler = SapReassembler()
        var out: [(service: Int, message: [UInt8], at: Date)] = []
        for i in start..<wire.frames.count {
            guard let fragment = try? SapCodec.decodeFrame(wire.frames[i]), let m = assembler.push(fragment) else { continue }
            out.append((m.service, m.message, wire.times[i]))
        }
        return out
    }
    func notiSent(_ wire: Wire, from start: Int = 0) -> [[UInt8]] {
        sent(wire, from: start).filter { $0.service == SapService.notifications }.map { $0.message }
    }
    func iconChunks(_ wire: Wire, from start: Int) -> [(service: Int, message: [UInt8], at: Date)] {
        sent(wire, from: start).filter { $0.service == SapService.notifications && $0.message.first == 0x3f }
    }

    func fromBand(_ session: BandSession, _ service: Int, _ message: [UInt8]) {
        for frame in (try? SapCodec.encodeMessage(service: service, message: message, transportMtu: 500)) ?? [] {
            session.receive(frame)
        }
    }

    let handshake: [UInt8] = {
        var request = [UInt8](repeating: 0, count: 105)
        request[0] = 104; request[1] = 0x14; request[0x2c] = 1; request[0x2d] = 0xf4
        return request
    }()
    let realCapability = h("4d08000101010201030104010503070106023470")   // .debug/band-log.txt:60

    /// Handshake, the band's icon capability answer (unless `answerIcons` is false) and the four setup steps.
    func bringUp(_ session: BandSession, _ clock: FakeClock, answerIcons: Bool = true) {
        session.receive(handshake)
        clock.advance(0.7)
        if answerIcons { fromBand(session, SapService.notifications, realCapability) }
        fromBand(session, SapService.oobe, [0x41] + Array("..R390XXU0AZE2..".utf8))
        fromBand(session, SapService.oobe, [0x42, 1, 0])
        fromBand(session, SapService.oobe, [0x43])
        fromBand(session, SapService.oobe, [0x44])
    }

    /// The params of a new-notification packet, in order.
    func noteParams(_ p: [UInt8]) -> [(id: Int, value: [UInt8])]? {
        guard p.count >= 2 else { return nil }
        var out: [(id: Int, value: [UInt8])] = []
        var i = 2
        while i < p.count {
            let id = Int(p[i])
            i += 1
            let length: Int
            switch id {
            case 0, 13, 15, 16, 19:
                length = 1
            case 1:
                length = 4
            case 2:
                length = 8
            case 4:
                guard i + 2 <= p.count else { return nil }
                length = Int(p[i]) | Int(p[i + 1]) << 8
                i += 2
            case 7:
                guard i + 4 <= p.count else { return nil }
                length = Int(p[i]) | Int(p[i + 1]) << 8 | Int(p[i + 2]) << 16 | Int(p[i + 3]) << 24
                i += 4
            default:
                guard i < p.count else { return nil }
                length = Int(p[i])
                i += 1
            }
            guard i + length <= p.count else { return nil }
            out.append((id, Array(p[i..<(i + length)])))
            i += length
        }
        return out
    }
    func paramIds(_ p: [UInt8]) -> [Int]? { noteParams(p)?.map { $0.id } }
    func param(_ p: [UInt8], _ id: Int) -> [UInt8]? { noteParams(p)?.first(where: { $0.id == id })?.value }
    func paramText(_ p: [UInt8], _ id: Int) -> String? { param(p, id).map { String(decoding: $0, as: UTF8.self) } }
    func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        guard !needle.isEmpty, hay.count >= needle.count else { return nil }
        return (0...(hay.count - needle.count)).first { Array(hay[$0..<($0 + needle.count)]) == needle }
    }
    func ack(_ version: Int, _ ok: Bool) -> [UInt8] { [0x3e, UInt8((version << 3) | (ok ? 1 : 0)), 12, 0, 0, 0] }
    func iconRequest(_ url: String, _ size: Int) -> [UInt8] { [3, 9, UInt8(url.utf8.count)] + Array(url.utf8) + [35, UInt8(size)] }
    /// The end of the answer that tells the band there is no icon: an empty image, then the size.
    func emptyIconTail(_ size: Int) -> [UInt8] { [7, 0, 0, 0, 0, 35, UInt8(size), 0, 0, 0] }

    // MARK: Apps and their ids

    do {
        let apps = ForwardedApp.allCases
        let ids = apps.map(\.appId)
        check(apps.count == 20 && Set(ids).count == ids.count, "20 apps, every app id different (\(ids))")
        check(apps.allSatisfy { ForwardedApp.app(forAppId: $0.appId) == $0 }, "app(forAppId:) finds every app by its id")
        check([0, 19, 40, 226, 45305].allSatisfy { ForwardedApp.app(forAppId: $0) == nil }, "unknown ids find no app")
        check([ForwardedApp.test, .phone, .messages, .mail, .other].map(\.appId) == [20, 21, 22, 23, 24],
              "Tether's first five apps keep ids 20...24")
        // Small fixed ids, as Fit3-App's client sends them; pinned so they never move.
        let pinned: [ForwardedApp: Int] = [
            .whatsapp: 25, .whatsappBusiness: 26, .instagram: 27, .facebook: 28, .messenger: 29, .snapchat: 30,
            .x: 31, .linkedin: 32, .telegram: 33, .signal: 34, .discord: 35, .slack: 36, .teams: 37, .gmail: 38,
            .outlook: 39,
        ]
        check(pinned.count == 15 && pinned.allSatisfy { $0.key.appId == $0.value }, "the other apps keep ids 25...39")
        check(ids.allSatisfy { (20...39).contains($0) }, "every id is small, from 20 up (\(ids))")

        let named: [ForwardedApp] = [.whatsapp, .whatsappBusiness, .x, .linkedin, .teams, .other, .test]
        check(named.map(\.displayName) == ["WhatsApp", "WhatsApp Business", "X", "LinkedIn", "Teams", "iPhone", "Tether"],
              "display names")
        let packaged: [ForwardedApp] = [.whatsapp, .slack, .mail, .gmail, .signal, .telegram]
        check(packaged.map(\.packageName) == ["com.whatsapp", "com.Slack", "com.samsung.android.email.provider",
                                              "com.google.android.gm", "org.thoughtcrime.securesms", "org.telegram.messenger"],
              "Android packages")
        let sorted: [ForwardedApp] = [.whatsapp, .teams, .outlook, .mail, .instagram, .phone, .test, .other]
        check(sorted.map(\.category) == ["msg", "msg", "email", "email", "social", "call", nil, nil], "Android categories")
        check(apps.allSatisfy { !$0.displayName.isEmpty && $0.displayName.utf8.count <= 60 && $0.packageName.utf8.count <= 60 },
              "names and packages fit the band's 60 bytes")
        let json = (try? JSONEncoder().encode([ForwardedApp.whatsappBusiness, .x])).flatMap { String(data: $0, encoding: .utf8) }
        check(json == "[\"whatsappBusiness\",\"x\"]", "apps encode by name (got \(json ?? "nil"))")
    }

    // MARK: Text cuts

    do {
        func cut(_ s: String, _ limit: Int, body: Bool = false) -> String {
            String(decoding: NotificationCodec.bandText(s, maxBytes: limit, keepNewlines: body), as: UTF8.self)
        }
        let ellipsis = "\u{2026}"
        let sixty = String(repeating: "a", count: 60)
        check(NotificationCodec.bandText(sixty, maxBytes: 60) == Array(sixty.utf8), "exactly 60 bytes stay whole, no ellipsis")
        let cut61 = NotificationCodec.bandText(sixty + "b", maxBytes: 60)
        check(cut61 == Array((String(repeating: "a", count: 57) + ellipsis).utf8) && cut61.count == 60,
              "61 bytes become 57 and an ellipsis: 60 in all")
        let smile = "\u{1F600}"
        check(cut(String(repeating: smile, count: 15), 60) == String(repeating: smile, count: 15), "15 emoji are exactly 60 bytes and stay whole")
        check(cut(String(repeating: smile, count: 16), 60) == String(repeating: smile, count: 14) + ellipsis,
              "16 emoji: 14 and an ellipsis, none split")
        let india = "\u{1F1EE}\u{1F1F3}"
        let flags = cut(String(repeating: india, count: 8), 60)
        check(flags == String(repeating: india, count: 7) + ellipsis, "flags are never split (got \(flags.utf8.count) bytes)")
        check(flags.unicodeScalars.filter { (0x1f1e6...0x1f1ff).contains($0.value) }.count == 14, "no lone half of a flag")
        let accented = "e\u{301}"
        let accents = cut(String(repeating: accented, count: 30), 60)
        check(accents == String(repeating: accented, count: 19) + ellipsis && accents.utf8.count == 60,
              "a letter keeps its combining accent")
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        check(family.utf8.count == 25 && cut(String(repeating: family, count: 3), 60) == family + family + ellipsis,
              "an emoji family (joined with ZWJ) stays whole")
        check(cut("Hi\tthere\u{7}!\u{7f}", 60) == "Hi there ! ", "control characters become spaces")
        check(cut("one\ntwo\r\nthree\rfour\u{2028}five\u{85}six", 100, body: true) == "one\ntwo\nthree\nfour\nfive\nsix",
              "a body keeps its line breaks, one each")
        check(cut("one\ntwo\r\nthree", 60) == "one two three", "a title turns line breaks into spaces")
        check(cut(String(repeating: "a", count: 56) + " bbbbbbbbbb", 60) == String(repeating: "a", count: 56) + ellipsis,
              "no space left before the ellipsis")
        check(NotificationCodec.bandText("abcdef", maxBytes: 2).isEmpty, "no room even for an ellipsis gives nothing")

        // The old long-text check, made real: Hindi cut between characters, inside the limits.
        let hindi = String(repeating: "\u{928}\u{92E}\u{938}\u{94D}\u{924}\u{947} ", count: 50)
        let packet = NotificationCodec.newNotification(sequence: 1, title: hindi, text: hindi, appName: "x", packageName: "y",
                                                       when: Date(), appId: 20)
        let title = param(packet, 3) ?? [], body = param(packet, 4) ?? []
        func keptWhole(_ bytes: [UInt8]) -> Bool {
            guard bytes.suffix(3).elementsEqual(ellipsis.utf8), let text = String(bytes: bytes.dropLast(3), encoding: .utf8) else {
                return false
            }
            return Array(hindi.prefix(text.count)) == Array(text)
        }
        check(title.count <= 60 && title.count > 40 && keptWhole(title), "a long Hindi title is cut between characters (\(title.count) bytes)")
        check(body.count <= 100 && body.count > 80 && keptWhole(body), "a long Hindi body is cut between characters (\(body.count) bytes)")
        check(packet[1] == 10 && noteParams(packet)?.count == 10, "the packet still parses: 10 params")

        // Calls use the same cut: a caller name of 20 flags keeps 15 and an ellipsis, 123 of its 127 bytes.
        let call = CallCodec.contactPacket(name: String(repeating: india, count: 20), number: "1", when: Date(timeIntervalSince1970: 0))
        let shownName = Array((String(repeating: india, count: 15) + ellipsis).utf8)
        check(shownName.count == 123 && find([4, 123] + shownName, in: call) != nil, "a long caller name is cut between whole flags")
    }

    // MARK: The new-notification packet: icon URL, newly added, count byte, order

    do {
        let at = Date(timeIntervalSince1970: 1.234)
        let first = NotificationCodec.newNotification(sequence: 9, title: "T", text: "B", appName: "WhatsApp", packageName: "com.whatsapp",
                                                      when: at, appId: 45305, category: "msg", iconUrl: "APP_ICON_45305",
                                                      iconNewlyAdded: true)
        check(first[0] == 0x80 && first[1] == 13, "count byte: 10 + category + URL + newly added = 13")
        check(paramIds(first) == [0, 1, 6, 2, 3, 4, 14, 15, 16, 12, 9, 19, 18],
              "param order: ... 0f, 10, category, URL, newly added, package last")
        check(noteParams(first)?.count == Int(first[1]), "the count byte counts the params")
        var tail: [UInt8] = [0x0c, 3] + Array("msg".utf8)
        tail += [9, 14] + Array("APP_ICON_45305".utf8)
        tail += [0x13, 1]
        tail += [0x12, 12] + Array("com.whatsapp".utf8)
        check(Array(first.suffix(tail.count)) == tail, "category, URL, newly added and package bytes (got \(first.hex))")
        check(paramText(first, 6) == "45305" && paramText(first, 14) == "WhatsApp", "app id as text and app name")
        let later = NotificationCodec.newNotification(sequence: 10, title: "T", text: "B", appName: "WhatsApp", packageName: "com.whatsapp",
                                                      when: at, appId: 45305, category: "msg", iconUrl: "APP_ICON_45305")
        check(later[1] == 12 && param(later, 19) == nil && paramText(later, 9) == "APP_ICON_45305",
              "after the first time: the URL without newly added, count 12")
        let noUrl = NotificationCodec.newNotification(sequence: 11, title: "T", text: "B", appName: "a", packageName: "b",
                                                      when: at, appId: 22, category: "msg", iconNewlyAdded: true)
        check(noUrl[1] == 11 && param(noUrl, 19) == nil && param(noUrl, 9) == nil, "newly added never goes without a URL")
        let blankCategory = NotificationCodec.newNotification(sequence: 12, title: "T", text: "B", appName: "a", packageName: "b",
                                                              when: at, appId: 22, category: "  ")
        check(blankCategory[1] == 10 && param(blankCategory, 12) == nil, "a blank category is left out")
        let inline = NotificationCodec.newNotification(sequence: 3, title: "a", text: "b", appName: "c", packageName: "d",
                                                       when: at, appId: 20, iconBinary: [0xff, 0x00, 0x80])
        check(inline[1] == 11 && paramIds(inline).map { Array($0.suffix(3)) } == [16, 7, 18] && param(inline, 7) == [0xff, 0x00, 0x80]
              && inline.hex.contains("0703000000ff0080"), "an inline icon is param 7 with a 4-byte length, before the package")
        let reference = NotificationCodec.newNotification(sequence: 1, title: "Title", text: "Body", appName: "Nekogram",
                                                          packageName: "tw.nekomimi.nekogram", when: at, appId: 28,
                                                          iconUrl: "APP_ICON_28", iconNewlyAdded: true)
        check(reference[1] == 12 && paramText(reference, 9) == "APP_ICON_28" && paramIds(reference)?.last == 18,
              "Fit3-App vector: URL in the notification, count 12, package last")
        let multiLine = NotificationCodec.newNotification(sequence: 4, title: "a\nb", text: "c\nd", appName: "e", packageName: "f",
                                                          when: at, appId: 20)
        check(paramText(multiLine, 3) == "a b" && paramText(multiLine, 4) == "c\nd", "title on one line, body keeps its line break")
    }

    // MARK: The band's icon capability, icon requests and the icon answer

    do {
        check(NotificationCodec.parseIconCapability(realCapability) == .init(format: 3, sizes: [52, 112]),
              "the owner's band: format 3, sizes 52 and 112")
        check(NotificationCodec.parseIconCapability([13, 2, 5, 5, 6, 1, 35]) == .init(format: 5, sizes: [35]), "Fit3-App vector")
        check(NotificationCodec.parseIconCapability(NotificationCodec.iconCapabilityRequest) == nil, "our own request is no answer")
        check(NotificationCodec.parseIconCapability(Array(realCapability.prefix(17))) == .init(format: 3, sizes: []),
              "a cut-off reply keeps what arrived")
        check(NotificationCodec.parseIconCapability(h("4d0106053470")) == .init(format: 0, sizes: [52, 112]),
              "a size list longer than the message is clipped")
        check(NotificationCodec.parseIconCapability(h("4e080001")) == nil, "another message id is no capability")

        let url28 = Array("APP_ICON_28".utf8)
        let request = NotificationCodec.parseIconRequest([3, 9, 11] + url28 + [35, 35])
        check(request == .init(url: "APP_ICON_28", size: 35) && request?.appId == 28, "Fit3-App icon request vector")
        check(NotificationCodec.parseIconRequest([3, 9, 11] + url28 + [35, 112])?.size == 112, "a 112 px request stays 112 px")
        check(NotificationCodec.parseIconRequest([3, 9, 11] + url28 + [35, 127]) == nil, "127 px is refused")
        check(NotificationCodec.parseIconRequest([3, 9, 11] + url28 + [35, 15]) == nil, "15 px is refused")
        check(NotificationCodec.parseIconRequest([3, 9, 11] + url28) == .init(url: "APP_ICON_28", size: 35), "no size means 35 px")
        check(NotificationCodec.parseIconRequest([3, 35, 52, 9, 14] + Array("APP_ICON_45305".utf8))?.size == 52, "size first works too")
        check(NotificationCodec.parseIconRequest([3, 9, 5] + Array("HELLO".utf8) + [35, 52]) == nil, "only APP_ICON_ URLs")
        check(NotificationCodec.parseIconRequest([0x43, 9, 11] + url28 + [35, 52]) == nil, "a response is no request")
        check(NotificationCodec.parseIconRequest([3, 9, 20] + url28) == nil, "a URL running past the end is refused")
        let odd = NotificationCodec.parseIconRequest(iconRequest("APP_ICON_x", 52))
        check(odd != nil && odd?.appId == nil, "a URL without a number parses but names no app")

        let answer = NotificationCodec.iconResponse(url: "APP_ICON_28", image: [1, 2, 3], size: 35)
        let expected: [UInt8] = [0x43, 9, 11] + url28 + [7, 3, 0, 0, 0, 1, 2, 3, 35, 35, 0, 0, 0]
        check(answer == expected, "icon answer: 43, URL, pixels with a 4-byte length, size as 4 bytes (got \(answer?.hex ?? "nil"))")
        check(NotificationCodec.iconResponse(url: "u", image: [UInt8](repeating: 0, count: 65_536), size: 112) == nil,
              "an image over 65535 bytes is refused")
    }

    // MARK: Icons: band pixel formats and resizing

    do {
        let tiny = NotificationIcon(size: 2, rgba: [255, 0, 0, 255, 0, 255, 0, 128, 0, 0, 255, 0, 255, 255, 255, 64])
        check(tiny?.bandPixels(format: 3) == [255, 0, 0, 0, 0, 255, 0, 127, 0, 0, 0, 255, 255, 255, 255, 191],
              "format 3: red, green, blue, 255 - alpha, rows top to bottom; a clear pixel is black")
        check(tiny?.bandPixels(format: 2) == [0x00, 0xf8, 0xe0, 0x07, 0x00, 0x00, 0xff, 0xff], "format 2: RGB565, low byte first")
        check(tiny?.bandPixels(format: 5) == [0x00, 0xf8, 0x00, 0x00, 0x07, 0xe0, 0xff, 0x00, 0x00, 0xff, 0xff, 0xff],
              "format 5: transparency byte, then RGB565 high byte first")
        check(tiny?.bandPixels(format: 1) == [0x80, 0x00], "format 1: one bit per pixel over half alpha, high bit first")
        let rows = Array([[UInt8]](repeating: [0xff, 0x80], count: 9).joined())
        check(solidIcon(9, [0, 0, 0, 255])?.bandPixels(format: 1) == rows, "format 1 pads each row to whole bytes")
        check(tiny?.bandPixels(format: 0) == nil && tiny?.bandPixels(format: 4) == nil, "unknown formats give nothing")
        check(NotificationIcon(size: 0, rgba: []) == nil && NotificationIcon(size: 2, rgba: [0, 0, 0]) == nil
              && NotificationIcon(size: 257, rgba: [UInt8](repeating: 0, count: 257 * 257 * 4)) == nil
              && NotificationIcon(size: 256, rgba: [UInt8](repeating: 0, count: 256 * 256 * 4)) != nil,
              "icons must be 1...256 px with exactly size * size * 4 bytes")

        var halves: [UInt8] = []
        for _ in 0..<4 { for x in 0..<4 { halves += x < 2 ? [200, 0, 0, 255] : [0, 0, 200, 255] } }
        let halved: [UInt8] = [200, 0, 0, 255, 0, 0, 200, 255, 200, 0, 0, 255, 0, 0, 200, 255]
        check(NotificationIcon(size: 4, rgba: halves)?.resized(to: 2)?.rgba == halved, "shrinking averages each block")
        let corner = NotificationIcon(size: 2, rgba: [255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        check(corner?.resized(to: 1)?.rgba == [255, 255, 255, 64], "clear pixels don't darken the colour, only lower the alpha")
        let repeated = Array([[UInt8]](repeating: [10, 20, 30, 40], count: 9).joined())
        check(NotificationIcon(size: 1, rgba: [10, 20, 30, 40])?.resized(to: 3)?.rgba == repeated, "growing repeats the pixel")
        var columns: [UInt8] = []
        for _ in 0..<3 { for v in [0, 90, 180] as [UInt8] { columns += [v, v, v, 255] } }
        let blended: [UInt8] = [30, 30, 30, 255, 150, 150, 150, 255, 30, 30, 30, 255, 150, 150, 150, 255]
        check(NotificationIcon(size: 3, rgba: columns)?.resized(to: 2)?.rgba == blended, "a pixel covered in part counts in part (3 px to 2)")
        check(tiny?.resized(to: 2) == tiny && tiny?.resized(to: 0) == nil && tiny?.resized(to: 257) == nil, "resize limits")
        check(solidIcon(112, brand)?.resized(to: 52) == solidIcon(52, brand), "a solid 112 px icon shrinks to the same solid 52 px")
    }

    // MARK: The chunked sender (Fit3NotificationIconSender)

    do {
        let size52 = 52 * 52 * 4 + 22
        let bytes52 = (0..<size52).map { (i: Int) -> UInt8 in UInt8(i % 251) }
        let sender = NotificationIconSender()
        let batch = sender.enqueue(key: "icon", payload: bytes52).batch
        let packets = batch?.packets ?? []
        check(packets.count == 12 && NotificationIconSender.packetCount(for: bytes52.count) == 12, "52 px RGBA goes in 12 chunks")
        let headersRight = packets.enumerated().allSatisfy { i, p in
            let flag = i == 0 ? 0 : (i == packets.count - 1 ? 2 : 1)
            let number = SAMessage.readLEInt32(p, 2)
            return p[0] == 0x3f && Int(p[1] >> 3) == batch?.version && Int(p[1] & 3) == flag && number == Int32(i)
        }
        check(headersRight, "chunk headers: 3F, version and first/middle/last flag, chunk number")
        check(packets.dropLast().allSatisfy { $0.count == 980 } && packets.last?.count == 6 + bytes52.count - 11 * 974,
              "974 bytes per chunk, the rest in the last")
        check(Array(packets.map { $0.dropFirst(6) }.joined()) == bytes52, "the chunks put back together are the payload")
        let frameCounts = packets.map { (try? SapCodec.encodeMessage(service: 7, message: $0, transportMtu: 500, maxFrame: 180))?.count ?? 99 }
        check(frameCounts.allSatisfy { $0 <= 6 }, "each chunk fits 6 frames of 180 bytes (\(frameCounts))")
        check(batch?.attempt == 0 && batch?.key == "icon" && sender.isCurrent(batch?.version ?? -1), "the first try is running")
        check(sender.acknowledge(ack(batch?.version ?? 0, true)).acceptedKey == "icon" && sender.count == 0,
              "the band's answer for this version completes it")

        let size112 = 112 * 112 * 4 + 22
        let bytes112 = (0..<size112).map { (i: Int) -> UInt8 in UInt8(i % 251) }
        let large = sender.enqueue(key: "large", payload: bytes112).batch
        check(large?.packets.count == 52 && Array((large?.packets ?? []).map { $0.dropFirst(6) }.joined()) == bytes112,
              "112 px RGBA goes in 52 chunks and keeps every pixel")
        sender.reset()
        check(!sender.isCurrent(large?.version ?? -1) && sender.count == 0, "reset stops the running transfer")

        let retry = NotificationIconSender()
        let try1 = retry.enqueue(key: "icon", payload: [UInt8](repeating: 0, count: 5000)).batch
        let v1 = try1?.version ?? 0
        check(retry.acknowledge(ack((v1 + 1) % 32, true)) == .init(), "an answer for another version is ignored")
        let try2 = retry.timeout(v1).batch
        check(try2?.attempt == 1 && try2?.version != v1 && try2?.packets.first?[1] == UInt8((try2?.version ?? 0) << 3),
              "no answer: the same icon again with a new version")
        check(retry.acknowledge(ack(v1, true)).acceptedKey == nil, "a late answer for the old try is ignored")
        let try3 = retry.acknowledge(ack(try2?.version ?? 0, false)).batch
        check(try3?.attempt == 2, "a refusal also brings another try")
        check(retry.timeout(try3?.version ?? 0).failedKey == "icon", "after three tries it has failed")
        check(retry.timeout(try3?.version ?? 0) == .init() && retry.count == 0, "nothing more after the third try")

        let queue = NotificationIconSender()
        let a = queue.enqueue(key: "a", payload: [UInt8](repeating: 1, count: 5000)).batch
        check(queue.enqueue(key: "b", payload: [UInt8](repeating: 2, count: 5000)).batch == nil
              && queue.enqueue(key: "b", payload: [UInt8](repeating: 2, count: 5000)) == .init() && queue.count == 2,
              "one transfer at a time; the same key twice waits once")
        let next = queue.acknowledge(ack(a?.version ?? 0, true))
        check(next.acceptedKey == "a" && next.batch?.key == "b", "the next transfer starts when the band answers the first")
        queue.reset()
        check(queue.timeout(next.batch?.version ?? 0) == .init() && queue.count == 0, "reset drops the waiting ones too")
        check(queue.enqueue(key: "small", payload: [UInt8](repeating: 0, count: 980)).failedKey == "small",
              "980 bytes or less is not chunked")
        let full = NotificationIconSender()
        for i in 0...32 { _ = full.enqueue(key: "k\(i)", payload: [UInt8](repeating: 0, count: 1000)) }
        check(full.count == 33 && full.enqueue(key: "k33", payload: [UInt8](repeating: 0, count: 1000)).failedKey == "k33",
              "at most 32 wait behind the running one")
        let wrap = NotificationIconSender()
        var versions: [Int] = []
        for i in 0..<33 {
            let b = wrap.enqueue(key: "w\(i)", payload: [UInt8](repeating: 0, count: 1000)).batch
            versions.append(b?.version ?? -1)
            _ = wrap.acknowledge(ack(b?.version ?? 0, true))
        }
        check(versions.first == 1 && versions[31] == 0 && versions.last == 1, "versions count 1...31, then 0, and wrap")
    }

    // MARK: Session: the icon capability is asked up to three times

    do {
        let (silent, clock, wire) = makeSession()
        silent.receive(handshake)
        clock.advance(10)
        let asks = sent(wire).filter { $0.service == SapService.notifications && $0.message == [0x0d] }
        check(asks.count == 3, "no answer: the icon capability is asked three times (\(asks.count))")
        let gaps = zip(asks.dropFirst(), asks).map { $0.at.timeIntervalSince($1.at) }
        check(gaps.allSatisfy { abs($0 - 3) < 0.001 }, "3 s apart")
        let (answered, clock2, wire2) = makeSession()
        bringUp(answered, clock2)
        clock2.advance(10)
        check(sent(wire2).filter { $0.service == SapService.notifications && $0.message == [0x0d] }.count == 1, "answered at once: asked once")
        check(answered.iconFormat == 3 && answered.iconSizes == [52, 112], "the session keeps the band's icon format and sizes")
        check(wire2.logs.contains("notification icons: format 3, sizes 52 and 112"), "the capability is logged")
    }

    // MARK: Session: notifications carry the icon URL; the band asks; chunks, pacing and the answer

    do {
        let (session, clock, wire) = makeSession()
        check(!session.clearBandNotifications(), "clearing the band before it is ready does nothing")
        bringUp(session, clock)
        clock.advance(2)
        let start = wire.frames.count
        let note1 = session.sendNotification(title: "Secret title", text: "Secret body", app: .whatsapp)
        let note2 = session.sendNotification(title: "Again", text: "x", app: .whatsapp)
        _ = session.sendNotification(title: "Hi", text: "y", app: .telegram)
        let notes = notiSent(wire, from: start)
        check(note1 != nil && note2 != nil && notes.count == 3, "three notifications sent")
        if notes.count == 3 {
            check(notes[0][1] == 13 && paramText(notes[0], 9) == "APP_ICON_25" && param(notes[0], 19) == [1],
                  "WhatsApp's first notification: its icon URL, newly added, count 13")
            check(notes[1][1] == 12 && paramText(notes[1], 9) == "APP_ICON_25" && param(notes[1], 19) == nil,
                  "its second: the URL only, count 12")
            check(paramText(notes[2], 9) == "APP_ICON_33" && param(notes[2], 19) == [1] && paramText(notes[2], 14) == "Telegram",
                  "Telegram: its own URL, newly added and name")
            check(paramText(notes[2], 12) == "msg" && paramText(notes[2], 18) == "org.telegram.messenger", "Telegram's category and package")
        }
        check(!wire.logs.joined(separator: "\n").contains("Secret"), "titles and text never reach the log")

        // The band asks for WhatsApp's icon at 52 px.
        let before = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_25", 52))
        check(wire.asked.last.map { $0.0 == .whatsapp && $0.1 == 52 } == true, "the provider is asked for WhatsApp at 52 px")
        let atOnce = notiSent(wire, from: before)
        check(atOnce.count == 1 && atOnce.first?.first == 0x3f && atOnce.first.map { $0[1] & 3 } == 0,
              "only the first chunk goes out at once")
        _ = session.sendNotification(title: "Now", text: "z", app: .messages)
        check(notiSent(wire, from: before).map { $0.first ?? 0 } == [0x3f, 0x80],
              "a notification sent during an icon goes right after the current chunk")
        clock.advance(10)
        let all = iconChunks(wire, from: before)
        check(all.count == 12, "12 chunks for 52 px (\(all.count))")
        let payload = Array(all.map { $0.message.dropFirst(6) }.joined())
        let pixels = solidIcon(52, brand)?.bandPixels(format: 3) ?? []
        check(pixels.count == 52 * 52 * 4 && payload == NotificationCodec.iconResponse(url: "APP_ICON_25", image: pixels, size: 52),
              "the chunks carry the answer: URL, 52 x 52 format-3 pixels, size 52")
        let head: [UInt8] = [0x43, 9, 11] + Array("APP_ICON_25".utf8) + [7] + SAMessage.le(UInt32(52 * 52 * 4))
        let end: [UInt8] = [0x25, 0xd3, 0x66, 0x00, 35, 52, 0, 0, 0]
        check(Array(payload.prefix(head.count)) == head && Array(payload.suffix(end.count)) == end,
              "answer layout, and the brand colour with its alpha inverted")
        if let first = all.first, let last = all.last {
            check(last.at.timeIntervalSince(first.at) >= 11 * 6 * BandSession.iconFrameInterval - 0.001,
                  "the chunks are paced, not written all at once (\(last.at.timeIntervalSince(first.at)) s)")
        }
        check(!wire.logs.contains { $0.hasPrefix("TX NOTI 3f") }, "chunks aren't logged one by one")
        let version = Int((all.first?.message[1] ?? 0) >> 3)
        fromBand(session, SapService.notifications, ack(version, true))
        let iconLines = wire.logs.filter { $0.hasPrefix("icon for WhatsApp") }
        check(iconLines == ["icon for WhatsApp, 52 px, 12 chunks: sending", "icon for WhatsApp, 52 px, 12 chunks: the band took it"],
              "one log line at the start of the transfer and one at the end (\(iconLines))")
        let afterAck = wire.frames.count
        clock.advance(30)
        check(iconChunks(wire, from: afterAck).isEmpty, "nothing is sent again after the band took it")

        // Two requests: the second waits for the first.
        let twoStart = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_25", 112))
        fromBand(session, SapService.notifications, iconRequest(NotificationCodec.iconUrl(appId: ForwardedApp.instagram.appId), 52))
        clock.advance(40)
        let firstRun = iconChunks(wire, from: twoStart)
        let firstVersion = firstRun.first.map { $0.message[1] >> 3 }
        check(firstRun.count == 52 && firstRun.allSatisfy { $0.message[1] >> 3 == firstVersion },
              "one transfer at a time: only the 112 px icon so far (\(firstRun.count) chunks)")
        let midway = wire.frames.count
        fromBand(session, SapService.notifications, ack(Int(firstVersion ?? 0), true))
        clock.advance(10)
        let secondRun = iconChunks(wire, from: midway)
        check(secondRun.count == 12 && secondRun.first.map { $0.message[1] >> 3 } != firstVersion,
              "the waiting icon starts when the band answers the first, with a new version")
        check(wire.logs.contains("icon for Instagram, 52 px, 12 chunks: sending"), "and it is named in the log")

        // Clearing from the phone; the next notification announces the icon again.
        let clearStart = wire.frames.count
        check(session.clearBandNotifications() && notiSent(wire, from: clearStart) == [[0x08]], "clearing the band sends 08")
        _ = session.sendNotification(title: "After", text: "clear", app: .whatsapp)
        check(notiSent(wire, from: clearStart).last.flatMap { param($0, 19) } == [1], "after a clear the icon is newly added again")
    }

    // MARK: Session: no answer to an icon, three tries, then it gives up

    do {
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(2)
        let start = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest(NotificationCodec.iconUrl(appId: ForwardedApp.gmail.appId), 52))
        clock.advance(6.65)
        var chunks = iconChunks(wire, from: start)
        check(chunks.count == 12, "the first try's 12 chunks are out (\(chunks.count))")
        clock.advance(BandSession.iconAckTimeout - 0.1)
        check(iconChunks(wire, from: start).count == 12, "still waiting just before 15 s")
        clock.advance(0.2)
        chunks = iconChunks(wire, from: start)
        check(chunks.count == 13 && chunks[12].message[1] & 3 == 0 && SAMessage.readLEInt32(chunks[12].message, 2) == 0
              && chunks[12].message[1] >> 3 != chunks[0].message[1] >> 3,
              "15 s without an answer: the second try starts over with a new version")
        clock.advance(50)
        chunks = iconChunks(wire, from: start)
        check(chunks.count == 36 && Set(chunks.map { $0.message[1] >> 3 }).count == 3, "three tries in all (\(chunks.count) chunks)")
        check(wire.logs.filter { $0.contains("Gmail") } == ["icon for Gmail, 52 px, 12 chunks: sending",
                                                           "icon for Gmail, 52 px, 12 chunks: the band didn't take it in 3 tries"],
              "one line when it starts, one when it gives up")
        clock.advance(60)
        check(iconChunks(wire, from: start).count == 36, "then it stops")
    }

    // MARK: Session: no icon to give, no provider, no capability yet

    do {
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(2)
        var start = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_24", 52))       // the provider has none for .other
        let none: [UInt8] = [0x43, 9, 11] + Array("APP_ICON_24".utf8) + emptyIconTail(52)
        check(notiSent(wire, from: start) == [none], "no icon: one answer with an empty image, as Fit3-App does")
        check(wire.logs.contains("icon for iPhone, 52 px: none to give, said so"), "and the log says so")
        start = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_99", 112))       // an id Tether never uses
        check(notiSent(wire, from: start).map { Array($0.suffix(10)) } == [emptyIconTail(112)], "an unknown app id gets the empty answer too")
        start = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_25", 127))    // not a size the band uses
        check(notiSent(wire, from: start).isEmpty, "an out-of-range request gets no answer")

        let (plain, clock2, wire2) = makeSession(icons: false)
        bringUp(plain, clock2)
        clock2.advance(2)
        let plainStart = wire2.frames.count
        _ = plain.sendNotification(title: "a", text: "b", app: .messages)
        fromBand(plain, SapService.notifications, iconRequest("APP_ICON_22", 52))
        let plainSent = notiSent(wire2, from: plainStart)
        check(plainSent.first.map { $0[1] == 11 && param($0, 9) == nil } == true, "without a provider no URL is offered")
        check(plainSent.count == 2 && Array(plainSent[1].suffix(10)) == emptyIconTail(52), "and a request still gets an answer")

        let (early, clock3, wire3) = makeSession()
        bringUp(early, clock3, answerIcons: false)
        clock3.advance(2)
        let earlyStart = wire3.frames.count
        _ = early.sendNotification(title: "a", text: "b", app: .whatsapp)
        check(notiSent(wire3, from: earlyStart).first.map { $0[1] == 11 && param($0, 9) == nil } == true,
              "before the band names its icon format no URL is offered")
        fromBand(early, SapService.notifications, iconRequest("APP_ICON_25", 52))
        check(notiSent(wire3, from: earlyStart).last.map { Array($0.suffix(10)) } == emptyIconTail(52) && wire3.asked.isEmpty,
              "a request before then gets the empty answer, without drawing")
    }

    // MARK: Session: an icon waits for a health transfer the band is sending

    do {
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(2)
        fromBand(session, SapService.health, [0x3f, 0x08, 0, 0, 0, 0, 0x82, 3, 0xe0, 5, 0, 149, 0])
        check(session.health.isTransferring, "a health transfer is arriving")
        let start = wire.frames.count
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_25", 52))
        clock.advance(3)
        check(iconChunks(wire, from: start).isEmpty, "the icon doesn't start during the health transfer")
        fromBand(session, SapService.health, [0x3f, 0x0a, 1, 0, 0, 0, 1, 2, 3])
        check(!session.health.isTransferring, "the health transfer ended")
        clock.advance(1.1)
        check(iconChunks(wire, from: start).count == 1, "then the icon starts")
    }

    // MARK: Session: battery pushes and replies

    do {
        check(BatteryCodec.parse([0x02, 0x06, 0x01, 0x05, 0x23]) == .init(percent: 35, charging: true),
              "the band's push while charging: 02 06 01 05 23 (.debug/band-log.txt:5712)")
        check(BatteryCodec.parse([0x02, 0x05, 0x2b, 0x06, 0x01]) == .init(percent: 43, charging: true), "a push in the other order")
        check(BatteryCodec.parse([0x42, 0x06, 0x00, 0x05, 0x4d]) == .init(percent: 77, charging: false), "the reply 42 06 00 05 4d")
        check(BatteryCodec.parse([0x02]) == nil && BatteryCodec.parse([0x02, 0x06, 0x01]) == nil,
              "our own request, or a push without a level, is no reading")
        check(BatteryCodec.parse([0xc2, 2, 5, 50, 6, 0]) == nil && BatteryCodec.parse([0x03, 0x00, 0x00]) == nil
              && BatteryCodec.parse([0x23, 0x20, 0x01]) == nil, "other settings messages are no reading")

        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(1)
        check(session.batteryAt == nil, "no battery time before a reading")
        let infos = wire.infos
        let start = wire.frames.count
        fromBand(session, SapService.settings, [0x02, 0x06, 0x01, 0x05, 0x23])
        check(session.battery == .init(percent: 35, charging: true) && session.batteryAt == clock.now && wire.infos == infos + 1,
              "a push updates the battery and its time")
        check(wire.frames.count == start, "the push gets no answer")
        clock.advance(26)
        fromBand(session, SapService.settings, [0x02, 0x06, 0x01, 0x05, 0x23])
        check(session.batteryAt == clock.now, "the same level again still updates the time")
        fromBand(session, SapService.settings, [0x42, 0x05, 0x24, 0x06, 0x00])
        check(session.battery == .init(percent: 36, charging: false), "a reply updates it too")
    }

    // MARK: Session: the wearer clears or deletes notifications on the band

    do {
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(2)
        let a = session.sendNotification(title: "a", text: "1", app: .messages)
        let b = session.sendNotification(title: "b", text: "2", app: .messages)
        let c = session.sendNotification(title: "c", text: "3", app: .messages)
        let start = wire.frames.count
        if let b { fromBand(session, SapService.notifications, [0x02, 0x01] + SAMessage.le(UInt32(bitPattern: b))) }
        check(wire.results.count == 1 && wire.results.first?.0 == b && wire.results.first?.1 == true,
              "a note deleted on the band is answered: the band had it")
        // As captured: 09, then a delete for each note the band held, by its sequence.
        fromBand(session, SapService.notifications, [0x09])
        for held in 1...0x19 { fromBand(session, SapService.notifications, [0x02, 0x01, UInt8(held), 0, 0, 0]) }
        check(wire.cleared == 1, "clear-all on the band is reported once")
        check(Set(wire.results.map { $0.0 }) == Set([a, b, c].compactMap { $0 }) && wire.results.count == 3
              && wire.results.allSatisfy { $0.1 == true }, "every waiting note is answered exactly once")
        check(wire.frames.count == start, "the band's commands get no reply")
        clock.advance(BandSession.noteTimeout + 1)
        check(wire.results.count == 3, "and the timeouts add nothing")
        check(NotificationCodec.parseBandCommand([0x02, 0x01, 3, 0, 0, 0]) == .delete(sequence: 3)
              && NotificationCodec.parseBandCommand([0x09]) == .clearAll, "the band's delete and clear-all")
        check(NotificationCodec.parseBandCommand(h("9001060131")) == nil
              && NotificationCodec.parseBandCommand(h("161500160017001801190120012100")) == nil,
              "the band's other notification messages are no commands")
        check(NotificationCodec.clearAllFromMobileRequest == [0x08] && NotificationCodec.deleteFromMobileRequest(sequence: 7) == [1, 1, 7, 0, 0, 0],
              "phone-side clear and delete packets")
    }

    // MARK: Session: the band's answer to a new notification

    do {
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(2)
        let note = session.sendNotification(title: "a", text: "b", app: .messages)
        clock.advance(0.5)
        // As captured (2026-12-14): 02 01 and the band's own number, not Tether's sequence.
        fromBand(session, SapService.notifications, h("0201bc2e0000"))
        check(note != nil && note != 0x2ebc && wire.results.count == 1 && wire.results.first?.0 == note
              && wire.results.first?.1 == true, "the band's answer to a new notification confirms it")
        fromBand(session, SapService.notifications, h("0201bd2e0000"))
        clock.advance(BandSession.noteTimeout + 1)
        check(wire.results.count == 1, "with nothing waiting, another one changes nothing, and no timeout follows")
        let first = session.sendNotification(title: "c", text: "d", app: .messages)
        let second = session.sendNotification(title: "e", text: "f", app: .messages)
        fromBand(session, SapService.notifications, h("0201be2e0000"))
        check(wire.results.count == 2 && wire.results.last?.0 == first, "two waiting: the older one is answered first")
        fromBand(session, SapService.notifications, h("0201bf2e0000"))
        check(wire.results.count == 3 && wire.results.last?.0 == second && wire.results.last?.1 == true, "then the newer one")
    }

    // MARK: Session: a second handshake on the same link starts the session over

    do {
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(2)
        let note = session.sendNotification(title: "a", text: "b", app: .whatsapp)
        fromBand(session, SapService.notifications, iconRequest("APP_ICON_25", 112))
        clock.advance(0.5)
        check(session.health.syncing, "a health sync is running")
        let start = wire.frames.count
        session.receive(handshake)
        check(wire.frames.count > start && wire.frames[start].count == 105 && wire.frames[start][1] == 0x15,
              "the new handshake is answered first")
        check(wire.results.count == 1 && wire.results.first?.0 == note && wire.results.first?.1 == nil,
              "the waiting note is answered as unconfirmed")
        check(wire.phases == [.setup, .ready, .setup] && session.phase == .setup, "the session runs setup again")
        check(!session.health.syncing && wire.outcomes == [.linkLost], "the running sync ends as link lost")
        check(session.iconFormat == 0 && session.iconSizes.isEmpty, "the icon format is forgotten until the band answers again")
        clock.advance(0.7)
        let again = sent(wire, from: start)
        check(again.contains { $0.service == SapService.oobe && $0.message == SapCodec.watchInfoRequest }
              && again.contains { $0.service == SapService.notifications && $0.message == [0x0d] },
              "watch info and the icon capability are asked again")
        clock.advance(20)
        check(iconChunks(wire, from: start).isEmpty, "the old icon transfer stopped")
        check(wire.results.count == 1, "the old link's timers are gone")
        check(session.phase == .ready && wire.phases.last == .ready, "a band that doesn't answer setup still ends ready (stall timer)")
        fromBand(session, SapService.notifications, realCapability)
        let next = wire.frames.count
        _ = session.sendNotification(title: "c", text: "d", app: .whatsapp)
        check(notiSent(wire, from: next).first.flatMap { param($0, 19) } == [1], "icons are announced as new again")
        check(wire.logs.contains("handshake again on the same link: starting over"), "the restart is logged")

        let (fresh, clock2, wire2) = makeSession()
        fresh.receive(handshake)
        fresh.receive(handshake)
        clock2.advance(1)
        let infoAsks = sent(wire2).filter { $0.service == SapService.oobe && $0.message == SapCodec.watchInfoRequest }.count
        check(wire2.phases == [.setup, .setup] && infoAsks == 1, "a second handshake during setup starts setup over once")
    }

    // MARK: Services Tether doesn't answer yet: named in the log, no reply

    do {
        check([4, 8, 15, 18, 19, 24, 30].map(SapService.name) == ["LOCATION", "CALENDAR", "TILES", "QUICK_REPLIES", "QUICK_PANEL", "APPS", "UPDATE"],
              "service names")
        check(SapService.name(7) == "NOTI" && SapService.name(2) == "SVC2", "named and unnamed services")
        let (session, clock, wire) = makeSession()
        bringUp(session, clock)
        clock.advance(3)
        let start = wire.frames.count
        fromBand(session, SapService.location, [0x86, 0x00])
        fromBand(session, SapService.calendar, [0x0c])
        fromBand(session, SapService.widgets, h("00011403170201031c0202031d020303"))
        fromBand(session, SapService.apps, h("c00201030a0001010100"))
        check(wire.frames.count == start, "no reply to location, calendar, tiles or apps")
        check(["RX LOCATION 8600", "RX CALENDAR 0c", "RX TILES 00011403170201031c0202031d020303", "RX APPS c00201030a0001010100"]
              .allSatisfy { wire.logs.contains($0) }, "their messages are logged by name")
    }

    // MARK: Session: weather (service 5)

    do {
        let (session, clock, wire) = makeSession()
        var requests: [WeatherCodec.Request] = []
        session.onWeatherRequest = { requests.append($0) }
        let report = WeatherReport(city: "Testville", region: "", country: "", timeZoneId: "Asia/Kolkata",
                                   updated: clock.now, wmoCode: 2, isDay: true, temperature: 24, feelsLike: 25,
                                   high: 30, low: 18, yesterdayHigh: nil, yesterdayLow: nil, sunrise: nil, sunset: nil,
                                   hours: [], fahrenheit: false)
        check(!session.sendWeather(report), "no weather before the band is ready")
        bringUp(session, clock)
        clock.advance(3)
        fromBand(session, SapService.weather, [0x00])
        fromBand(session, SapService.weather, [0x01, 0x00, 0x01])
        fromBand(session, SapService.weather, [0x40])
        check(requests == [.current, .refresh], "the band's weather requests reach the app, other messages don't")
        let start = wire.frames.count
        check(session.sendWeather(report), "weather sent once the band is ready")
        let out = sent(wire, from: start)
        check(out.count == 1 && out.first?.service == SapService.weather && out.first?.message == WeatherCodec.packet(report),
              "the forecast goes out on the weather service as one message")
        check(!wire.logs.contains { $0.contains(Array("Testville".utf8).hex) }, "the place's name isn't written to the log")
    }

    // MARK: Session: watch faces (service 6)

    do {
        let (session, clock, wire) = makeSession()
        var lists: [WatchFaceCodec.FacesInfo] = []
        var answers: [(id: Int, sampler: Int, confirmed: Bool)] = []
        session.onFaces = { lists.append($0) }
        session.onFaceSelected = { answers.append(($0.id, $0.sampler, $1)) }
        check(!session.requestFaces(), "no face list asked before the band is ready")
        bringUp(session, clock)
        clock.advance(3)
        var start = wire.frames.count
        check(session.requestFaces(), "the face list is asked once the band is ready")
        check(sent(wire, from: start).map { [UInt8($0.service)] + $0.message } == [[6, 0x00]],
              "the face list request goes out on service 6")
        // The owner's band: six faces, Photos (254) current.
        fromBand(session, SapService.watchface, hx("""
            c000fe010a02060306
            180a04fe05053130303030060e77665f6e616d652d303032353400080009000a000b010c000d011e04
            1808041905053130303032060e77665f6e616d652d303030323500080309010a030b000c00
            1808045905053430303030060e77665f6e616d652d303030383900080209020a020b000c00
            1808045705053430303030060e77665f6e616d652d303030383700080109030a010b000c00
            1808041605053430303031060e77665f6e616d652d303030323200080009040a000b000c00
            1808041c05053130303034060e77665f6e616d652d303030323800080009050a000b000c00
            """))
        let faces = session.faces?.faces ?? []
        check(lists.count == 1 && faces.count == 6 && session.faces?.current?.id == 254, "the band's six faces, Photos current")
        check(wire.logs.contains("faces: 6 on the band, 6 can be picked"), "the face count is logged")

        start = wire.frames.count
        check(faces.count == 6 && session.selectFace(faces[1]), "a face from the band's list can be picked")
        check(sent(wire, from: start).map(\.message) == [h("0304191d03")], "the select message names Animals and its style")
        check(!session.selectFace(faces[2]), "one face change at a time")
        fromBand(session, SapService.watchface, h("c304191d03"))
        check(answers.count == 1 && answers[0].id == 25 && answers[0].sampler == 3 && answers[0].confirmed,
              "the band's answer confirms the face")
        check(session.faces?.current?.id == 25 && session.faces?.faces.filter(\.current).count == 1 && lists.count == 2,
              "the list moves its mark to Animals")

        check(session.selectFace(faces[2]), "the next change once the band has answered")
        clock.advance(BandSession.faceTimeout + 0.1)
        check(answers.count == 2 && answers[1].id == 89 && !answers[1].confirmed, "no answer in time: not confirmed")
        check(wire.logs.contains("faces: the band didn't confirm the new face"), "the missing answer is logged")

        check(session.selectFace(faces[3]), "a change after a missing answer")
        fromBand(session, SapService.watchface, h("c304161d00"))
        check(answers.count == 3 && answers[2].id == 87 && !answers[2].confirmed && session.faces?.current?.id == 22,
              "the band names another face: not confirmed, and the list shows the band's face")
        fromBand(session, SapService.watchface, h("4204fe1d00"))
        check(session.faces?.current?.id == 254 && answers.count == 3, "a current-face reply moves the mark without an answer")
        check(!session.selectFace(WatchFaceCodec.Face(id: 30, wireId: 30, sampler: 0, name: nil, current: false)),
              "a face the band doesn't have isn't sent")
        check(!session.selectFace(WatchFaceCodec.Face(id: 25, wireId: 25, sampler: 1, name: nil, current: false)),
              "a style the band doesn't have isn't sent")

        check(session.selectFace(faces[4]), "a change just before the link goes")
        session.reset()
        check(answers.count == 4 && answers[3].id == 22 && !answers[3].confirmed, "the link went away: not confirmed")
        clock.advance(10)
        check(answers.count == 4, "and reported only once")
        check(session.faces?.faces.count == 6 && !session.requestFaces(), "the list stays, but nothing is asked without a link")
    }

    // MARK: Session: the band's settings (service 11)

    do {
        let (session, clock, wire) = makeSession()
        var reports: [BandSettings] = []
        session.onSettings = { reports.append($0) }
        check(!session.requestSettings() && !session.changeSetting(.alwaysOnDisplay(true)),
              "no settings traffic before the band is ready")
        bringUp(session, clock)
        clock.advance(3)
        var start = wire.frames.count
        check(session.requestSettings(), "the settings are asked once the band is ready")
        check(sent(wire, from: start).map { [UInt8($0.service)] + $0.message } == [[11, 0x20]],
              "the full-settings request goes out on service 11")
        // Fit3SettingsCodecTest's capture from an AZA3 band.
        fromBand(session, SapService.settings, hx("""
            60 16 00 00 01 00 02 00 03 01 04 01 05 01 00 06 01 00 07 0A 08 01 09 00 0A 01 0B 00 0C 00 0D 01
            0E 3C 00 0F 14 00 10 00 00 11 01 00 12 00 00 13 01 14 00 15 01
            """))
        check(reports.count == 1 && session.bandSettings.brightness == 10 && session.bandSettings.alwaysOnDisplay == false &&
              session.bandSettings.screenTimeout == 60, "the full settings reach the app")
        check(wire.logs.contains("settings: 22 from the band"), "the settings count is logged")

        start = wire.frames.count
        check(session.changeSetting(.alwaysOnDisplay(true)), "a switch is written")
        clock.advance(0.3)
        check(sent(wire, from: start).map(\.message) == [[0x06, 0x09, 0x01]], "on the display message, nothing read back yet")
        clock.advance(0.4)
        check(sent(wire, from: start).map(\.message) == [[0x06, 0x09, 0x01], [0x20]], "then the full settings are read back")
        fromBand(session, SapService.settings, [0x46, 0x09, 0x01])
        check(reports.count == 2 && session.bandSettings.alwaysOnDisplay == true && session.bandSettings.brightness == 10,
              "the band's answer merges over what it reported")

        start = wire.frames.count
        check(session.changeSetting(.screenTimeout(15)), "the screen timeout is written")
        clock.advance(1)
        check(sent(wire, from: start).map(\.message) == [[0x07, 0x0e, 0x0f, 0x00], [0x07]], "and read back on its own")
        start = wire.frames.count
        check(!session.changeSetting(.screenTimeout(60)) && !session.changeSetting(.brightness(11)) &&
              wire.frames.count == start, "values the band doesn't take aren't sent")

        fromBand(session, SapService.settings, [0x42, 0x05, 0x24, 0x06, 0x00])
        check(session.battery?.percent == 36 && reports.count == 2, "battery replies stay battery readings")

        check(session.changeSetting(.raiseToWake(false)), "a change just before the link goes")
        session.reset()
        start = wire.frames.count
        clock.advance(1)
        check(wire.frames.count == start, "no read-back after the link went")
    }

    // MARK: Session: music (service 9)

    do {
        let (session, clock, wire) = makeSession()
        var requests: [MediaCodec.Request] = []
        session.onMediaRequest = { requests.append($0) }
        let now = MediaCodec.NowPlaying(appId: "com.apple.Music", title: "Secret Song Name", artist: "Someone",
                                        durationMs: 200_000, positionMs: 0, playback: .playing)
        check(!session.sendMedia(MediaCodec.metadata(now)), "no music replies before the band is ready")
        bringUp(session, clock)
        clock.advance(3)
        fromBand(session, SapService.media, [1, 1, 1])
        fromBand(session, SapService.media, [4, 1, 2, 2, 2])
        fromBand(session, SapService.media, [4, 1, 2, 2, 1])
        fromBand(session, SapService.media, [7, 1, 2])
        fromBand(session, SapService.media, [0x57, 1, 1, 1])
        check(requests == [.screen(1), .remote(.playPause, pressed: true), .remote(.playPause, pressed: false),
                           .volume(.up, value: nil)], "the band's music requests reach the app, replies don't")
        let start = wire.frames.count
        check(session.sendMedia(MediaCodec.metadata(now)), "music replies go out once the band is ready")
        let out = sent(wire, from: start)
        check(out.count == 1 && out.first?.service == SapService.media && out.first?.message == MediaCodec.metadata(now),
              "the track goes out on the music service as one message")
        check(!wire.logs.contains { $0.contains(Array("Secret".utf8).hex) }, "the song's title isn't written to the log")
        check(wire.logs.contains { $0.contains("[playPause pressed]") } && wire.logs.contains { $0.contains("[track]") },
              "music messages are labelled in the log")
    }
}
