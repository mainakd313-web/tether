// Checks for the band-feature codecs: settings, tiles, quick panel, apps, watch faces, weather and goals.
// main.swift calls this just before it prints the totals. Vectors come from the Fit3-App unit tests
// (yuriyurin/Fit3-App, GPL-3.0) and from protocol bytes the owner's band sent (its tile, app and watch-face
// lists, which carry no personal data).
import Foundation
import Fit3Kit

func runFeatureChecks() {
    settingsChecks()
    orderChecks()
    faceChecks()
    weatherChecks()
    goalChecks()
    mediaChecks()
}

// MARK: - Band settings (service 11)

private func settingsChecks() {
    // Full-settings reply captured from an AZA3 band (Fit3SettingsCodecTest.parsesCapturedAza3FullSettingsResponse).
    let captured = hx("""
        60 16 00 00 01 00 02 00 03 01 04 01 05 01 00 06 01 00 07 0A 08 01 09 00 0A 01 0B 00 0C 00 0D 01
        0E 3C 00 0F 14 00 10 00 00 11 01 00 12 00 00 13 01 14 00 15 01
        """)
    let s = BandSettingsCodec.parseFullSettings(captured)
    check(s?.raw.count == 22, "full settings: 22 parameters")
    check(s?.brightness == 10 && s?.autoBrightness == true && s?.alwaysOnDisplay == false, "full settings: display")
    check(s?.raiseToWake == true && s?.touchToWake == false && s?.autoMedia == false, "full settings: wake and media")
    check(s?.screenTimeout == 60, "full settings: 16-bit timeout 3C 00 reads as 60 s")
    check(s?.doublePress == 1 && s?.statusIndicator == 0 && s?.vibration == 0, "full settings: raw advanced values")
    check(s?.wristRight == false && s?.buttonRight == true && s?.syncSleepMode == true, "full settings: wearing")
    check(s?.showLastApp == 20 && s?.disconnectAlert == 0, "full settings: raw 16-bit parameters 15 and 16")
    check(s?.sleepModeOn == nil && s?.theatreModeOn == nil, "full settings: mode state comes from its own read")
    check(BandSettingsCodec.parseFullSettings(Array(captured.dropLast())) == nil, "truncated full settings refused")
    check(BandSettingsCodec.parseFullSettings(captured + [0]) == nil, "full settings with extra bytes refused")
    var badCount = captured
    badCount[1] = 0x17
    check(BandSettingsCodec.parseFullSettings(badCount) == nil, "full settings missing a parameter refused")
    badCount[1] = 0
    check(BandSettingsCodec.parseFullSettings(badCount) == nil, "full settings with no parameters refused")
    var repeated = captured
    repeated[4] = 0   // second pair claims id 0 again
    check(BandSettingsCodec.parseFullSettings(repeated) == nil, "full settings with a repeated id refused")
    check(BandSettingsCodec.parseFullSettings([0x20] + captured.dropFirst()) == nil, "full settings request form refused")

    // Writes: the exact shapes from Fit3SettingsCodec(Test).
    func req(_ change: BandSettingChange) -> [UInt8]? { BandSettingsCodec.request(for: change) }
    check(req(.brightness(10)) == [0x05, 0x07, 0x0a] && req(.brightness(1)) == [0x05, 0x07, 0x01], "brightness write")
    check(req(.brightness(0)) == nil && req(.brightness(11)) == nil && req(.brightness(-1)) == nil, "brightness out of range")
    check(req(.autoBrightness(true)) == [0x06, 0x08, 0x01] && req(.alwaysOnDisplay(true)) == [0x06, 0x09, 0x01],
          "display switches go on message 6")
    check(req(.raiseToWake(false)) == [0x06, 0x0a, 0x00] && req(.touchToWake(true)) == [0x06, 0x0b, 0x01] &&
          req(.autoMedia(false)) == [0x06, 0x0c, 0x00], "wake and media switches")
    check(req(.screenTimeout(30)) == [0x07, 0x0e, 0x1e, 0x00] && req(.screenTimeout(4)) == [0x07, 0x0e, 0x04, 0x00],
          "screen timeout written as 16 bits on message 7")
    check(BandSettingsCodec.screenTimeoutChoices == [4, 7, 10, 15, 30], "timeout choices")
    check(req(.screenTimeout(60)) == nil && req(.screenTimeout(5)) == nil && req(.screenTimeout(0)) == nil,
          "timeouts no reference writes are refused (60 s included)")
    check(req(.wristRight(true)) == [0x0a, 0x14, 0x01] && req(.buttonRight(false)) == [0x0a, 0x15, 0x00],
          "wrist and button use message 10")
    check(req(.sleepMode(true)) == [0x4b, 0x16, 0x01] && req(.sleepMode(false)) == [0x4b, 0x16, 0x00] &&
          req(.theatreMode(true)) == [0x4d, 0x1b, 0x01] && req(.theatreMode(false)) == [0x4d, 0x1b, 0x00],
          "sleep and theatre mode sent as responses")
    check(req(.language(localeId: 100)) == SettingsCodec.languagePacket(localeId: 100) &&
          req(.language(localeId: 13)) == [0x01, 0x04, 0x0d, 0x00], "language write matches the setup codec")
    check(req(.language(localeId: 3)) == nil && req(.language(localeId: 70_000)) == nil &&
          req(.language(localeId: -1)) == nil, "unknown language ids refused")

    // Replies to single settings messages.
    check(BandSettingsCodec.parseChangeReply([0x47, 0x0e, 0x3c]) == [14: 60], "timeout reply is one byte")
    check(BandSettingsCodec.parseChangeReply([0x48, 0x11, 0x02, 0x12, 0x01]) == [17: 2, 18: 1], "advanced reply")
    check(BandSettingsCodec.parseChangeReply([0x45, 0x07, 0x07]) == [7: 7], "brightness reply")
    check(BandSettingsCodec.parseChangeReply([0x46, 0x08, 0x01, 0x09, 0x00]) == [8: 1, 9: 0], "display reply")
    check(BandSettingsCodec.parseChangeReply([0x4a, 0x14, 0x01, 0x15, 0x00]) == [20: 1, 21: 0], "orientation reply")
    check(BandSettingsCodec.parseChangeReply([0x43, 0x02, 0x01]) == [2: 1], "vibration reply")
    check(BandSettingsCodec.parseChangeReply([0x42, 0x05, 0x3a, 0x06, 0x00]) == nil, "battery is not a settings reply")
    check(BandSettingsCodec.parseChangeReply([0x07, 0x0e, 0x3c]) == nil, "request form is not a reply")
    check(BandSettingsCodec.parseChangeReply(captured) == nil && BandSettingsCodec.parseChangeReply([0x47]) == nil,
          "full settings and empty replies are not change replies")
    check(BandSettingsCodec.parseChangeReply([0x62, 0x21, 0x01]) == nil, "the band's own message 34 is ignored")
    check(BandSettingsCodec.parseSleepMode([0x4b, 0x16, 0x01]) == true && BandSettingsCodec.parseTheatreMode([0x4d, 0x1b, 0x00]) == false,
          "mode replies")
    for on in [false, true] {
        check(BandSettingsCodec.parseSleepMode(req(.sleepMode(on)) ?? []) == on, "sleep mode write reads back as \(on)")
        check(BandSettingsCodec.parseTheatreMode(req(.theatreMode(on)) ?? []) == on, "theatre mode write reads back as \(on)")
    }
    check(BandSettingsCodec.parseSleepMode([0x4d, 0x1b, 0x01]) == nil && BandSettingsCodec.parseTheatreMode([0x0d]) == nil,
          "mode replies need the right message")
    check(BandSettingsCodec.fullSettingsRequest == [0x20] && BandSettingsCodec.sleepModeRequest == [0x0b] &&
          BandSettingsCodec.theatreModeRequest == [0x0d] && BandSettingsCodec.screenTimeoutRequest == [0x07], "reads")
    check(BandSettingsCodec.readBack(after: .brightness(5)) == [0x20] && BandSettingsCodec.readBack(after: .wristRight(true)) == [0x20] &&
          BandSettingsCodec.readBack(after: .screenTimeout(10)) == [0x07] && BandSettingsCodec.readBack(after: .sleepMode(true)) == [0x0b] &&
          BandSettingsCodec.readBack(after: .theatreMode(false)) == [0x0d] && BandSettingsCodec.readBack(after: .language(localeId: 13)) == nil,
          "read-back after each write, as Fit3-App does")

    // Merging and optimistic updates.
    let full = s ?? BandSettings()
    let merged = full.merging(BandSettingsCodec.parseChangeReply([0x4b, 0x16, 0x01]) ?? [:]).merging([14: 15])
    check(merged.sleepModeOn == true && merged.screenTimeout == 15 && merged.brightness == 10, "replies merge over full settings")
    check(full.applying(.brightness(5)).brightness == 5 && full.applying(.theatreMode(true)).theatreModeOn == true,
          "optimistic update")
    check(full.applying(.brightness(11)) == full && full.applying(.language(localeId: 13)) == full,
          "invalid or unreadable changes leave the settings alone")
    var edited = BandSettings()
    edited.alwaysOnDisplay = true
    check(edited.raw == [9: 1], "setting a switch writes its parameter")
    edited.alwaysOnDisplay = nil
    check(edited.raw.isEmpty, "clearing a switch removes its parameter")

    // Out-of-range writes give nil, and nothing can produce reset (33) or restart (43).
    var all: [BandSettingChange] = []
    for v in -2...70 { all += [.brightness(v), .screenTimeout(v)] }
    for on in [false, true] {
        all += [.autoBrightness(on), .alwaysOnDisplay(on), .raiseToWake(on), .touchToWake(on), .autoMedia(on),
                .wristRight(on), .buttonRight(on), .sleepMode(on), .theatreMode(on)]
    }
    for id in -1...300 { all.append(.language(localeId: id)) }
    let writes = all.compactMap { BandSettingsCodec.request(for: $0) }
    let languages = Set(BandLanguages.ids.values).count
    check(writes.count == 10 + 5 + 18 + languages, "only in-range writes are built (\(writes.count))")
    let produced = writes + all.compactMap { BandSettingsCodec.readBack(after: $0) } +
        [BandSettingsCodec.fullSettingsRequest, BandSettingsCodec.sleepModeRequest, BandSettingsCodec.theatreModeRequest,
         BandSettingsCodec.screenTimeoutRequest]
    check(produced.allSatisfy { !$0.isEmpty && $0[0] & 0x3f != 33 && $0[0] & 0x3f != 43 },
          "no settings API produces reset (33) or restart (43)")
}

// MARK: - Tiles, quick panel, apps (services 15, 19, 24)

private func orderChecks() {
    // Sent by the owner's band on every connect.
    let tilesMessage = h("00011403170201031c0202031d02030308020403040205030102060319020703160208031e02090315020a0302020b" +
                         "0306020c030302ff030702ff030902ff031402ff031802ff031a02ff031b02ff031f02ff")
    let appsMessage = h("c00201030a0001010100020102000301030004010400050105000701060008010700090108000c01090006010a")

    let tiles = OrderCodec.parse(.tiles, tilesMessage)
    check(tiles?.items.count == 20, "tiles: 20 listed")
    check(tiles?.shown.map(\.id) == [23, 28, 29, 8, 4, 1, 25, 22, 30, 21, 2, 6], "tiles: 12 shown, in order")
    check(tiles?.shown.map(\.order) == Array(1...12), "tiles: positions 1-12")
    check(tiles?.items.filter { !$0.visible }.map(\.id) == [3, 7, 9, 20, 24, 26, 27, 31], "tiles: order 0xff is not shown")
    check(tiles?.shown.map(\.name) == ["Activity", "Sleep", "Health", "Events", "Timer", "Alarm", "Heart rate", "Stress",
                                       "Blood oxygen", "Exercise", "Weather", "Music"], "tile names")
    check(tiles?.items.last?.name == "Together" && tiles?.items.last?.order == BandOrder.notShown, "hidden tiles last")
    check(tiles.flatMap { OrderCodec.setRequest($0) } == [0x01, 0x01, 0x0c] + Array(tilesMessage[3..<51]),
          "tiles: setting the same list sends the 12 shown tiles")

    let apps = OrderCodec.parse(.apps, appsMessage)
    check(apps?.items.map(\.id) == [1, 2, 3, 4, 5, 7, 8, 9, 12, 6] && apps?.items.map(\.order) == Array(1...10),
          "apps: 10 in order")
    check(apps?.items.map(\.name) == ["Timer", "Media controller", "Find my phone", "Weather", "Calendar", "Alarm",
                                      "Stopwatch", "World clock", "Calculator", "Camera"], "app names")
    check(apps.flatMap { OrderCodec.setRequest($0) } == [0x01] + Array(appsMessage.dropFirst()),
          "apps: the set message mirrors the band's list (01 02 01 03 n, then 00 id 01 position)")

    let two = tiles?.reordered([28, 23])
    check(two?.shown.map(\.id) == [28, 23] && two?.shown.map(\.order) == [1, 2] && two?.items.count == 20, "tiles reordered")
    check(two.flatMap { OrderCodec.setRequest($0) } == h("010102031c020103170202"), "two-tile set message")
    check(tiles?.reordered([28, 3])?.shown.map(\.id) == [28, 3], "a listed but hidden tile can be shown")
    check(tiles?.reordered([99]) == nil && tiles?.reordered([28, 28]) == nil && tiles?.reordered([]) == nil,
          "unknown, repeated or no tiles refused")
    check(tiles?.reordered(Array([23, 28, 29, 8, 4, 1, 25, 22, 30, 21, 2, 6, 3])) == nil, "more than 12 tiles refused")
    let appsMoved = apps?.reordered([6, 1, 2, 3, 4, 5, 7, 8, 9, 12])
    check(appsMoved.flatMap { OrderCodec.setRequest($0) }.map { Array($0.prefix(9)) } == h("010201030a00060101"),
          "apps reordered")
    check(apps?.reordered([1, 2]) == nil, "apps can't be hidden")

    let panel = OrderCodec.parse(.quickPanel, h("00 0103 0301 0201 030f 0202 0311 02ff"))
    check(panel?.items.map(\.name) == ["Always on display", "Torch", "Airplane mode"] && panel?.shown.count == 2,
          "quick panel uses the tile layout")
    check(panel.flatMap { OrderCodec.setRequest($0) } == h("010102 03010201 030f0202"), "quick panel set message")
    check(OrderCodec.parse(.tiles, h("0001020305020203060201"))?.items.map(\.id) == [6, 5], "list sorted by position")
    check(OrderCodec.parse(.tiles, [0x00]) == nil, "a bare header is not a list")
    check(OrderCodec.parse(.tiles, h("000102")) == nil, "a count with no entries is refused")
    check(OrderCodec.parse(.tiles, h("000100"))?.items.isEmpty == true, "an empty list is a list")
    check(OrderCodec.parse(.tiles, h("01011403170201")) == nil, "other message ids are not lists")

    func synthetic(_ ids: [Int], orders: [Int]? = nil) -> BandOrder {
        BandOrder(kind: .tiles, items: ids.enumerated().map { BandOrder.Item(id: $1, order: orders?[$0] ?? $0 + 1, name: "") })
    }
    check(OrderCodec.setRequest(synthetic(Array(1...12))) != nil && OrderCodec.setRequest(synthetic(Array(1...13))) == nil,
          "at most 12 tiles are set")
    check(OrderCodec.setRequest(synthetic([4, 4])) == nil && OrderCodec.setRequest(synthetic([0])) == nil &&
          OrderCodec.setRequest(synthetic([256])) == nil, "repeated or impossible ids refused")
    check(OrderCodec.setRequest(synthetic([4, 5], orders: [1, 1])) == nil, "repeated positions refused")
    check(OrderCodec.setRequest(synthetic([4, 5], orders: [0xff, 0xff])) == nil, "a list with nothing shown refused")
    check(OrderCodec.request(.tiles) == [0x00] && OrderCodec.request(.apps) == [0x00], "list requests")
    check(BandOrder.Kind.tiles.service == 15 && BandOrder.Kind.quickPanel.service == 19 && BandOrder.Kind.apps.service == 24,
          "services")
    check(OrderCodec.name(kind: .tiles, id: 99) == "Tile 99" && OrderCodec.name(kind: .quickPanel, id: 99) == "Quick setting 99" &&
          OrderCodec.name(kind: .apps, id: 99) == "App 99", "unknown entries keep their number")
}

// MARK: - Watch faces (service 6)

private func faceChecks() {
    // The owner's band: six faces, Photos (254) current.
    let list = hx("""
        c000fe010a02060306
        180a04fe05053130303030060e77665f6e616d652d303032353400080009000a000b010c000d011e04
        1808041905053130303032060e77665f6e616d652d303030323500080309010a030b000c00
        1808045905053430303030060e77665f6e616d652d303030383900080209020a020b000c00
        1808045705053430303030060e77665f6e616d652d303030383700080109030a010b000c00
        1808041605053430303031060e77665f6e616d652d303030323200080009040a000b000c00
        1808041c05053130303034060e77665f6e616d652d303030323800080009050a000b000c00
        """)
    let info = WatchFaceCodec.parseAllFacesInfo(list)
    let faces = info?.faces ?? []
    check(info?.currentId == 254 && info?.maximum == 10 && faces.count == 6, "owner's face list")
    check(faces.map(\.id) == [254, 25, 89, 87, 22, 28] && faces.map(\.sampler) == [0, 3, 2, 1, 0, 0], "face ids and styles")
    check(faces.map(\.label) == ["Photos", "Animals", "Activity bars", "Linked circles", "Dynamic digital", "Info brick"],
          "face names from the catalogue")
    check(info?.current?.id == 254 && faces.filter(\.current).count == 1, "Photos is current")
    check(faces.allSatisfy(\.selectable), "all six can be picked")
    check(faces.count > 1 && WatchFaceCodec.selectRequest(faces[1]) == h("0304191d03"), "select Animals in style 3")
    check(faces.first?.previewURL != nil && faces.count > 1 && faces[1].previewURL?.absoluteString.hasSuffix("_4.png") == true,
          "preview of the current style")
    check(WatchFaceCodec.parseAllFacesInfo([0x40] + list.dropFirst())?.faces.count == 6, "fixed response header accepted")
    check(WatchFaceCodec.parseAllFacesInfo([0x00] + list.dropFirst()) == nil, "request header refused")

    // A face whose full id doesn't fit in a byte shares its low byte with face 22: never picked by it.
    let big = hx("c10301 1804 0416 060e77665f6e616d652d303035333400 0802 0b01")
    let bigFace = WatchFaceCodec.parseInstalledFaces(big)?.first
    check(bigFace?.id == 534 && bigFace?.wireId == 22 && bigFace?.selectable == false, "full id from the name")
    check(bigFace.flatMap { WatchFaceCodec.selectRequest($0) } == nil && bigFace?.label == "Face 534", "large id not selectable")
    check(WatchFaceCodec.parseInstalledFaces(hx("c10301 1803 0416 060e77665f6e616d652d303035333500 0802")) == nil,
          "name and low byte must agree")
    check(WatchFaceCodec.parseInstalledFaces(hx("c10301 1803 0416 060e77665f6e616d652d2b3035333400 0802"))?.first?.id == 22,
          "only five digits count as a face number")
    check(WatchFaceCodec.parseInstalledFaces(hx("c10302 1802 0416 0802 1802 0416 0802")) == nil, "repeated face refused")
    check(WatchFaceCodec.Face(id: 300, wireId: 44, sampler: 0, name: nil, current: false).selectable == false &&
          WatchFaceCodec.Face(id: 22, wireId: 23, sampler: 0, name: nil, current: false).selectable == false &&
          WatchFaceCodec.Face(id: 22, wireId: 22, sampler: 0, name: nil, current: false).selectable, "selectable by full id")
    let pair = [WatchFaceCodec.Face(id: 22, wireId: 22, sampler: 2, name: nil, current: true),
                WatchFaceCodec.Face(id: 534, wireId: 22, sampler: 2, name: "wf_name-00534", current: false)]
    check(WatchFaceCodec.FacesInfo(currentId: 22, maximum: 10, faces: pair).current?.id == 22, "public inits")
    check(WatchFaceCodec.resolveCurrent(wireId: 254, sampler: 0, in: faces).map { $0.id == 254 && $0.sampler == 0 } == true,
          "current face resolved")
    check(WatchFaceCodec.resolveCurrent(wireId: 22, sampler: 2, in: pair) == nil, "ambiguous low byte gives nil")
    check(WatchFaceCodec.resolveCurrent(wireId: 99, sampler: 1, in: pair).map { $0.id == 99 && $0.sampler == 1 } == true,
          "unknown face keeps the reply's values")
    let current = WatchFaceCodec.parseSelection(h("4204fe1d00"))
    check(current?.id == 254 && current?.sampler == 0 && current?.changed == false, "current-face reply")
    let set = WatchFaceCodec.parseSelection(h("c304191d03"))
    check(set?.id == 25 && set?.sampler == 3 && set?.changed == true, "set-face reply")
    check(WatchFaceCodec.parseSelection(h("4304190419")) == nil && WatchFaceCodec.parseSelection(h("0304191d03")) == nil,
          "bad selection replies refused")
}

// MARK: - Weather (service 5)

/// Splits a weather packet into its parameters, independently of the encoder. Nil unless the count matches
/// and every byte is used.
private func weatherParams(_ p: [UInt8]) -> [(id: Int, value: [UInt8])]? {
    guard p.count >= 3, p[0] == 0xc1 else { return nil }
    let count = Int(p[1]) << 8 | Int(p[2])
    let bytes: Set<Int> = [6, 7, 8, 9, 10, 11, 12, 16, 17, 18, 29, 30, 32, 34, 35, 36, 37, 39, 40, 41]
    let words = Set(20...25).union(44...50).union([33, 42, 43, 52, 54])
    let dwords: Set<Int> = [19, 26, 27, 31, 38]
    let texts: Set<Int> = [13, 14, 15, 28, 51, 53]
    var out: [(id: Int, value: [UInt8])] = []
    var i = 3
    while i < p.count {
        let id = Int(p[i])
        i += 1
        var width = 0
        if bytes.contains(id) {
            width = 1
        } else if words.contains(id) {
            width = 2
        } else if dwords.contains(id) {
            width = 4
        } else if texts.contains(id), i < p.count {
            width = Int(p[i])
            i += 1
        } else {
            return nil
        }
        guard i + width <= p.count else { return nil }
        out.append((id, Array(p[i..<(i + width)])))
        i += width
    }
    return out.count == count ? out : nil
}

private func weatherChecks() {
    func param(_ p: [(id: Int, value: [UInt8])]?, _ id: Int) -> [UInt8]? { p?.first { $0.id == id }?.value }
    func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    // The sample from Fit3WeatherCodecTest: one hour and one day.
    let moscow = WeatherReport(
        city: "Москва", region: "", country: "Россия", timeZoneId: "Europe/Moscow", updated: at(1_700_000_000),
        wmoCode: 71, isDay: false, temperature: -3, feelsLike: -6, high: 1, low: -7, yesterdayHigh: 0, yesterdayLow: -5,
        sunrise: at(1_700_000_000), sunset: at(1_700_040_000),
        hours: [.init(time: at(1_700_000_000), temperature: -3, wmoCode: 71, isDay: false, rainChance: 60)],
        fahrenheit: false, days: [.init(date: at(1_700_080_000), wmoCode: 3, high: 1, low: -5)],
        uvIndex: 1, windKph: 12, humidity: 80)
    let packet = WeatherCodec.packet(moscow)
    let expected = hx("""
        c1 0031 0800 0600 0900 0a01 0701 0b01 0c00 1201
        0d0c d09cd0bed181d0bad0b2d0b0 0e00 0f0c d0a0d0bed181d181d0b8d18f
        100d 136553f100 14fdff 150100 16f9ff 17faff 180000 19fbff 1a6553f100 1b65548d40
        1c0d 4575726f70652f4d6f73636f77 1100
        1d01 1e00 2200 1f6553f100 200d 21fdff 233c
        2401 2500 2665552980 2702 2802 2902 2a0100 2bfbff
        2c0000 2d0000 2e0000 2f0000 300000 310000 320100 33034c6f77 340c00 3500 365000
        """)
    check(packet == expected, "weather packet matches the Fit3-App layout byte for byte (got \(packet.hex))")
    check(packet.first == 0xc1 && Int(packet[1]) << 8 | Int(packet[2]) == 6 + 17 + 1 + 6 + 1 + 7 + 11,
          "C1 and a big-endian count of 49")
    if let t = packet.firstIndex(of: 19), t + 7 < packet.count {
        check(packet[t + 1] == 0x65 && Array(packet[(t + 5)...(t + 7)]) == [20, 0xfd, 0xff],
              "time is big-endian, -3 °C is FD FF little-endian")
    } else {
        check(false, "weather time parameter present")
    }
    check(packet.count < 980 && weatherParams(packet)?.count == 49, "weather packet decodes into 49 parameters")
    let frames = (try? SapCodec.encodeMessage(service: 5, message: packet, transportMtu: 120)) ?? []
    check(frames.count > 1, "weather spans several frames at a small MTU")

    var warm = moscow
    warm.temperature = 20
    check(param(weatherParams(WeatherCodec.packet(warm)), 20) == [0x14, 0x00], "20 °C is 14 00, not 00 14 (5120 °C)")
    var shownInF = warm
    shownInF.fahrenheit = true
    check(WeatherCodec.packet(shownInF) == WeatherCodec.packet(warm) && param(weatherParams(WeatherCodec.packet(shownInF)), 6) == [0],
          "the band always gets °C (Fit3-App never sends °F)")
    for (value, wire) in [(20.5, 21), (-2.5, -2), (-2.6, -3), (1e9, 32_767), (-1e9, -32_768), (Double.nan, 0)] {
        warm.temperature = value
        let bits = UInt16(bitPattern: Int16(wire))
        check(param(weatherParams(WeatherCodec.packet(warm)), 20) == [UInt8(bits & 0xff), UInt8(bits >> 8)],
              "temperature \(value) rounds like Kotlin's roundToInt to \(wire)")
    }

    // Missing values.
    let sparse = WeatherReport(city: "Testville", region: "Region", country: "Country", timeZoneId: "Asia/Kolkata",
                               updated: at(1_797_000_000), wmoCode: 2, isDay: true, temperature: 24, feelsLike: 25,
                               high: 30, low: 18, yesterdayHigh: nil, yesterdayLow: nil, sunrise: nil, sunset: nil,
                               hours: [WeatherReport.Hour(time: at(1_797_000_000), temperature: 24, wmoCode: 2, isDay: true)],
                               fahrenheit: false)
    let sp = weatherParams(WeatherCodec.packet(sparse))
    check(param(sp, 24) == param(sp, 21) && param(sp, 25) == param(sp, 22), "no yesterday: today's high and low")
    check(param(sp, 26) == [0, 0, 0, 0] && param(sp, 27) == [0, 0, 0, 0], "no sunrise or sunset: 0")
    check(param(sp, 50) == [0, 0] && param(sp, 51) == [] && param(sp, 52) == [0, 0] && param(sp, 54) == [0, 0] &&
          param(sp, 35) == [0], "no UV, wind, humidity or rain: zero and an empty UV label")
    check(param(sp, 36) == [0] && param(sp, 29) == [1], "no days, one hour")

    // Text cuts: at most 80 bytes, never inside a character.
    func city(_ name: String) -> [UInt8]? {
        var r = sparse
        r.city = name
        return param(weatherParams(WeatherCodec.packet(r)), 13)
    }
    check(city(String(repeating: "\u{e9}", count: 100)) == Array(String(repeating: "\u{e9}", count: 40).utf8), "two-byte letters cut at 80 bytes")
    let flag = "\u{1F1EE}\u{1F1F3}"                                                  // 8 bytes
    let family = "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"     // 25 bytes
    check(city("a" + String(repeating: flag, count: 12)) == Array(("a" + String(repeating: flag, count: 9)).utf8), "flags never split")
    check(city(String(repeating: "e\u{301}", count: 30)) == Array(String(repeating: "e\u{301}", count: 26).utf8), "combining marks kept")
    check(city(String(repeating: family, count: 4)) == Array(String(repeating: family, count: 3).utf8), "family emoji kept whole")
    check(SAParams.utf8Prefix("abc", maxBytes: 2) == [0x61, 0x62] && SAParams.utf8Prefix("\u{e9}", maxBytes: 1).isEmpty &&
          SAParams.utf8Prefix("x", maxBytes: 0).isEmpty, "UTF-8 prefix")

    // The largest packet still fits; with a smaller limit hours go first, then days.
    var big = sparse
    big.city = String(repeating: "x", count: 100)
    big.region = big.city
    big.country = big.city
    big.timeZoneId = big.city
    big.uvIndex = 12
    big.hours = (0..<30).map {
        WeatherReport.Hour(time: at(1_797_000_000 + Double($0) * 3600), temperature: -40, wmoCode: 95, isDay: false, rainChance: 100)
    }
    big.days = (0..<10).map { WeatherReport.Day(date: at(1_797_000_000 + Double($0) * 86_400), wmoCode: 65, high: 45, low: -45) }
    let full = WeatherCodec.packet(big)
    let fp = weatherParams(full)
    check(full.count == 924 && full.count <= WeatherCodec.maxPacketBytes, "largest weather packet is \(full.count) bytes")
    check(fp?.count == 36 + 6 * 24 + 7 * 6 && param(fp, 29) == [24] && param(fp, 36) == [6], "24 hours and 6 days sent")
    check(param(fp, 13)?.count == 80 && param(fp, 51) == Array("Extreme".utf8), "long texts cut, UV label")
    let trimmed = weatherParams(WeatherCodec.packet(big, maxBytes: 600))
    check(WeatherCodec.packet(big, maxBytes: 600).count <= 600 && param(trimmed, 29) == [3] && param(trimmed, 36) == [6],
          "hours dropped first to fit")
    let minimal = WeatherCodec.packet(big, maxBytes: 300)
    check(minimal.count == 426 && param(weatherParams(minimal), 29) == [0] && param(weatherParams(minimal), 36) == [0],
          "then days, down to the fixed part")

    check(WeatherCodec.parseRequest([0x00]) == .current && WeatherCodec.parseRequest([0x01, 0x00, 0x01]) == .refresh,
          "weather requests")
    check(WeatherCodec.parseRequest([0x01, 0x00, 0x00]) == nil && WeatherCodec.parseRequest([0x01]) == nil &&
          WeatherCodec.parseRequest([0x40]) == nil && WeatherCodec.parseRequest([0x02]) == nil &&
          WeatherCodec.parseRequest([]) == nil, "other weather messages ignored")
    check([0, 3, 6, 8, 11].map { WeatherCodec.uvDescription($0) } == ["Low", "Moderate", "High", "Very high", "Extreme"] &&
          WeatherCodec.uvDescription(2.9) == "Low", "UV labels at every boundary")
    let icons: [Int: Int] = [0: 0, 1: 1, 2: 1, 3: 2, 45: 3, 48: 3, 51: 5, 53: 5, 55: 5, 56: 5, 57: 5, 61: 5, 63: 5, 80: 5,
                             81: 5, 65: 21, 82: 21, 66: 16, 67: 16, 71: 13, 73: 13, 75: 13, 77: 13, 85: 13, 86: 13, 95: 8,
                             96: 8, 99: 8, 52: 2, 97: 2, 100: 2, -1: 2]
    check(icons.allSatisfy { WeatherCodec.bandIcon(wmoCode: $0.key, isDay: true) == $0.value &&
                             WeatherCodec.bandIcon(wmoCode: $0.key, isDay: false) == $0.value }, "WMO to band icons")
    check(WeatherCodec.conditionName(wmoCode: 2) == "Partly cloudy" && WeatherCodec.conditionName(wmoCode: 96) == "Thunderstorm with hail",
          "condition names")
    check(WeatherCodec.symbolName(wmoCode: 0, isDay: true) == "sun.max.fill" && WeatherCodec.symbolName(wmoCode: 0, isDay: false) == "moon.stars.fill" &&
          WeatherCodec.symbolName(wmoCode: 95, isDay: true) == "cloud.bolt.rain.fill", "symbol names")
    openMeteoChecks()
}

// MARK: - Open-Meteo: the forecast the band gets

private func openMeteoChecks() {
    let url = OpenMeteo.forecastURL(latitude: 22.572_646, longitude: 88.363_895)?.absoluteString ?? ""
    check(url.hasPrefix("https://api.open-meteo.com/v1/forecast?") && url.contains("latitude=22.57") &&
          url.contains("longitude=88.36") && !url.contains("22.5726") && url.contains("timeformat=unixtime") &&
          url.contains("past_days=1"), "forecast request: rounded coordinates, Unix times, yesterday included")
    check(OpenMeteo.rounded(-0.004) == 0 && OpenMeteo.rounded(12.345_6) == 12.35, "coordinates rounded to 0.01°")

    // India: local midnight is 18:30 UTC and local hours start at half past, as Open-Meteo gives them.
    let midnight = 1_796_668_200                      // 2026-12-08 00:00 IST
    let day = 86_400
    let now = Date(timeIntervalSince1970: TimeInterval(midnight + day + 10 * 3600 + 1200))   // 9 Dec 10:20 IST
    let hourTimes = (0..<72).map { midnight + $0 * 3600 }
    func list(_ values: [String]) -> String { "[" + values.joined(separator: ",") + "]" }
    let temps = hourTimes.indices.map { $0 == 35 ? "null" : String(20 + $0 % 10) }
    let rain = hourTimes.indices.map { $0 < 34 ? "null" : String($0) }
    let json = """
    {"latitude":22.57,"longitude":88.36,"timezone":"Asia/Kolkata","utc_offset_seconds":19800,
     "current":{"time":\(Int(now.timeIntervalSince1970)),"interval":900,"temperature_2m":27.4,"relative_humidity_2m":61,
                "apparent_temperature":29.1,"is_day":1,"weather_code":2,"wind_speed_10m":7.9},
     "hourly":{"time":\(list(hourTimes.map(String.init))),"temperature_2m":\(list(temps)),
               "precipitation_probability":\(list(rain)),"weather_code":\(list(hourTimes.map { _ in "3" })),
               "is_day":\(list(hourTimes.map { ($0 - midnight) % day / 3600 < 18 ? "1" : "0" }))},
     "daily":{"time":[\(midnight),\(midnight + day),\(midnight + 2 * day)],"weather_code":[61,2,null],
              "temperature_2m_max":[25.5,31.2,29.0],"temperature_2m_min":[17.1,18.4,null],
              "sunrise":[\(midnight + 22_000),\(midnight + day + 22_060),\(midnight + 2 * day + 22_120)],
              "sunset":[\(midnight + 62_000),\(midnight + day + 61_990),\(midnight + 2 * day + 61_980)],
              "uv_index_max":[5.1,6.25,null]}}
    """
    let place = WeatherPlace(latitude: 22.57, longitude: 88.36, city: "Kolkata", region: "West Bengal", country: "India")
    guard let r = try? OpenMeteo.report(from: Data(json.utf8), place: place, now: now) else {
        check(false, "an Open-Meteo answer reads")
        return
    }
    let firstHour = Int(r.hours.first?.time.timeIntervalSince1970 ?? 0)
    check(r.city == "Kolkata" && r.region == "West Bengal" && r.country == "India" && r.timeZoneId == "Asia/Kolkata",
          "place names and time zone")
    check(r.temperature == 27.4 && r.feelsLike == 29.1 && r.wmoCode == 2 && r.isDay && r.humidity == 61 && r.windKph == 7.9,
          "current conditions")
    check(r.high == 31.2 && r.low == 18.4 && r.yesterdayHigh == 25.5 && r.yesterdayLow == 17.1 && r.uvIndex == 6.25,
          "today's high, low and UV, and yesterday's high and low")
    check(r.sunrise == Date(timeIntervalSince1970: TimeInterval(midnight + day + 22_060)) &&
          r.sunset == Date(timeIntervalSince1970: TimeInterval(midnight + day + 61_990)), "today's sunrise and sunset")
    check(firstHour == midnight + day + 10 * 3600 && r.hours.count == 24, "24 hours from the current local hour (10:00 IST)")
    check(!r.hours.contains { Int($0.time.timeIntervalSince1970) == midnight + 35 * 3600 }, "an hour without a temperature is left out")
    check(r.hours.first?.rainChance == 34 && r.hours.first?.isDay == true, "rain chance and day or night per hour")
    check(r.days.count == 1 && r.days.first?.high == 31.2 && r.days.first?.wmoCode == 2,
          "days from today; a day with missing values is left out")
    let packet = WeatherCodec.packet(r)
    check(packet.first == 0xc1 && packet.count <= WeatherCodec.maxPacketBytes, "it makes a band packet of \(packet.count) bytes")
    let early = Date(timeIntervalSince1970: TimeInterval(midnight - 60))
    check((try? OpenMeteo.report(from: Data(json.utf8), place: place, now: early)) == nil, "a forecast that starts later than now isn't used")
    check((try? OpenMeteo.report(from: Data("{}".utf8), place: place, now: now)) == nil, "a broken answer isn't used")
}

// MARK: - Activity goals (health service 10)

private func goalChecks() {
    // Fit3ActivityGoalCodecTest: sequence 10001, UTC+3, record id 00112233-4455-6677-8899-aabbccddeeff.
    let revision = Date(timeIntervalSince1970: TimeInterval(HealthCodec.epoch1990 + 0x451e_a77e))
    let plus3 = TimeZone(secondsFromGMT: 10_800) ?? TimeZone(identifier: "UTC")!
    let recordId = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    func packet(_ goals: ActivityGoals = ActivityGoals(), sequence: Int = 10001, revision when: Date? = nil,
                timeZone zone: TimeZone? = nil) -> [UInt8]? {
        GoalCodec.packet(goals, sequence: sequence, revision: when ?? revision, timeZone: zone ?? plus3, recordId: recordId)
    }
    let p = packet() ?? []
    check(p.count == 162, "goals packet is 162 bytes (\(p.count))")
    check(Array(p.prefix(44)) == h("8205E01127090075FFEEDDCCBBAA99887766554433221100057EA71E45067EA71E4517701700000380CBA400"),
          "goals packet: reversed record id, no length prefixes")
    check(p.count == 162 && p[44] == 0x7c && p[83] == 0x7d && p[122] == 0xa2, "four records in Samsung's order")
    check(Array(p.suffix(6)) == [0x10, 0, 0x11, 0, 0x12, 0], "A2 record ends with 10 00 11 00 12 00")
    let seen = GoalCodec.observations(p)
    check(seen.map(\.kind) == [.steps, .calories, .activeMinutes] && seen.map(\.value) == [6000, 500, 90] &&
          seen.allSatisfy { $0.updated == revision }, "the packet reads back as goals")

    check(ActivityGoals(steps: 1000, activeMinutes: 30, calories: 100).isValid &&
          ActivityGoals(steps: 50_000, activeMinutes: 360, calories: 5000).isValid, "goal range ends are valid")
    let top = GoalCodec.observations(packet(ActivityGoals(steps: 50_000, activeMinutes: 360, calories: 5000)) ?? [])
    check(top.map(\.value) == [50_000, 5000, 360], "largest goals round-trip")
    for bad in [ActivityGoals(steps: 50_001), ActivityGoals(steps: 999), ActivityGoals(activeMinutes: 361),
                ActivityGoals(activeMinutes: 29), ActivityGoals(calories: 99), ActivityGoals(calories: 5001)] {
        check(!bad.isValid && packet(bad) == nil, "out-of-range goals refused: \(bad)")
    }
    check(packet(sequence: 0) == nil && packet(sequence: 65_536) == nil && packet(sequence: 65_535) != nil, "sequence range")
    check(packet(revision: Date(timeIntervalSince1970: 0)) == nil, "revisions before 1990 refused")
    let plus15 = TimeZone(secondsFromGMT: 15 * 3600) ?? plus3
    let plus14 = TimeZone(secondsFromGMT: 14 * 3600) ?? plus3
    check(packet(timeZone: plus15) == nil && packet(timeZone: plus14) != nil, "UTC offset limited to 14 hours")
    let west = packet(timeZone: TimeZone(secondsFromGMT: -5 * 3600) ?? plus3) ?? []
    check(SAParams.readLE32(west, 40).map { Int32(bitPattern: $0) } == -18_000_000, "negative offset in milliseconds")
    check(ActivityGoals() == ActivityGoals(steps: 6000, activeMinutes: 90, calories: 500), "default goals")
    check((try? JSONDecoder().decode(ActivityGoals.self, from: JSONEncoder().encode(ActivityGoals(steps: 8000)))) ==
          ActivityGoals(steps: 8000), "goals are Codable")

    let reply: [UInt8] = [0x42, 2, 0xe0, 0x11, 0x27, 4, 2, 1, 1]
    func ack(_ m: [UInt8]) -> String { GoalCodec.parseAck(m).map { "\($0.sequence) \($0.ok)" } ?? "nil" }
    check(ack(reply) == "10001 true", "fixed goal ack")
    check(ack([0x42]) == "nil" && ack(Array(reply.prefix(8))) == "nil", "short acks refused")
    var refused = reply
    refused[8] = 2
    check(ack(refused) == "10001 false", "a refusal is not a success")
    var request = reply
    request[0] = 0x82
    check(ack(request) == "nil", "a sync request is not an ack")
    check(ack([0xc2, 2, 0xe0, 0x11, 0x27, 4, 2, 1, 1]) == "10001 true", "short variable ack")
    let aza3 = h("C203E020270402010105190119024C27030503040DB21E450538B21E450638B21E450701")
    check(ack(aza3) == "10016 true", "AZA3's real variable ack with device info")
    check(ack(Array(aza3.dropLast())) == "nil", "truncated device info refused")
    var badTag = aza3
    badTag[9] = 9
    var badLength = aza3
    badLength[10] = 24
    var aza3Refused = aza3
    aza3Refused[8] = 2
    check(ack(badTag) == "nil" && ack(badLength) == "nil" && ack(aza3Refused) == "10016 false", "variable ack checks")

    check(GoalCodec.observations(Array(p.prefix(15))).isEmpty, "truncated goals give nothing")
    var badField = p
    badField[7] = 0x40
    var otherType = p
    otherType[5] = 7
    check(GoalCodec.observations(badField).isEmpty && GoalCodec.observations(otherType).isEmpty,
          "malformed or other health data is not read as goals")
}

// MARK: - Music controller (service 9)

private func mediaChecks() {
    // Wire vectors from Fit3MediaCodecTest (yuriyurin/Fit3-App): Samsung's fixed replies carry a count.
    check(MediaCodec.capability(maxVolume: 160, warningVolume: 106) == [0x54, 2, 1, 0xA0, 0, 0, 0, 2, 0x6A, 0, 0, 0] &&
          MediaCodec.capability(maxVolume: 15, warningVolume: 10) == [0x54, 2, 1, 15, 0, 0, 0, 2, 10, 0, 0, 0],
          "music: volume scale matches the stock reply")
    check(MediaCodec.volumeInfo(80, headphones: true) == [0x55, 2, 1, 80, 0, 0, 0, 2, 2] &&
          MediaCodec.volumeInfo(0, headphones: false) == [0x55, 2, 1, 0, 0, 0, 0, 2, 1], "music: volume reply")
    check((0...2).allSatisfy { MediaCodec.screenEcho($0) == [0x57, 1, 1, UInt8($0)] }, "music: screen state echoed")
    check(MediaCodec.player(appId: "") == [0xD8, 2, 1, 0, 2, 0], "music: no player")
    let present = MediaCodec.player(appId: "com.spotify.music")
    check(Array(present.prefix(6)) == [0xD8, 2, 1, 1, 2, 17] && present.count == 23, "music: a player is announced")

    let now = MediaCodec.NowPlaying(appId: "com.apple.Music", title: "Song", artist: "Singer", durationMs: 90_000,
                                    positionMs: 1_500, playback: .playing)
    let meta = MediaCodec.metadata(now)
    check(Array(meta.prefix(11)) == [0xD1, 5, 1, 0x90, 0x5F, 0x01, 0, 0, 0, 0, 0] &&
          Array(meta[11..<17]) == [2, 4] + Array("Song".utf8) && Array(meta[17..<25]) == [3, 6] + Array("Singer".utf8) &&
          Array(meta[25..<27]) == [4, 0] && Array(meta[27...]) == [5, 15] + Array("com.apple.Music".utf8),
          "music: track metadata, with no artwork")
    let state = MediaCodec.playbackState(now)
    check(Array(state.prefix(4)) == [0xD2, 4, 1, 3] && Array(state[4..<13]) == [2, 0xDC, 0x05, 0, 0, 0, 0, 0, 0] &&
          Array(state[13..<22]) == [4] + [UInt8](repeating: 0xFF, count: 8) && state[22] == 3 && state[23] == 15,
          "music: playback state, position and no queue item")
    check(MediaCodec.playbackState(.nothing)[3] == 1, "music: nothing playing reads as stopped")
    let info = MediaCodec.appInfo(appId: "com.apple.Music", title: "Music")
    check(Array(info.prefix(4)) == [0xD6, 3, 1, 15] && Array(info.suffix(9)) == [2, 5] + Array("Music".utf8) + [3, 0],
          "music: player name, with no icon")
    let queue = MediaCodec.emptyQueue(appId: "a.b", title: "Q")
    check(queue == [0xD9, 4, 1, 3] + Array("a.b".utf8) + [2, 1] + Array("Q".utf8) + [3, 0, 0, 0, 0, 4, 0], "music: empty queue")

    // Long text is cut at a whole character, never inside one.
    let long = MediaCodec.NowPlaying(appId: "x", title: String(repeating: "é", count: 80), artist: "", durationMs: 0,
                                     positionMs: 0, playback: .paused)
    let cut = MediaCodec.metadata(long)
    check(cut[11] == 2 && cut[12] == 100 && String(decoding: cut[13..<113], as: UTF8.self) == String(repeating: "é", count: 50),
          "music: a long title is cut to 100 bytes at a whole character")

    // The band's requests.
    check(MediaCodec.parse([1, 1, 2]) == .screen(2) && MediaCodec.parse([1, 1, 0]) == .screen(0) &&
          MediaCodec.parse([1]) == .screen(1), "music: screen states, and a bare request reads as open")
    check(MediaCodec.parse([2]) == .metadata && MediaCodec.parse([3]) == .playbackState &&
          MediaCodec.parse([5]) == .capability && MediaCodec.parse([6]) == .volumeInfo && MediaCodec.parse([16]) == .skipToItem,
          "music: plain requests")
    check(MediaCodec.parse([4, 1, 2, 2, 2]) == .remote(.playPause, pressed: true) &&
          MediaCodec.parse([4, 1, 4, 2, 1]) == .remote(.next, pressed: false) &&
          MediaCodec.parse([4, 1, 3]) == .remote(.previous, pressed: true) &&
          MediaCodec.parse([0x84, 2, 1, 1, 2, 2]) == .remote(.stop, pressed: true),
          "music: buttons, pressed and released, fixed and variable format")
    check(MediaCodec.parse([4, 2, 2]) == nil && MediaCodec.parse([4, 1, 9, 2, 2]) == nil, "music: a button with no known action is ignored")
    check(MediaCodec.parse([7, 1, 1, 2, 7]) == .volume(.set, value: 7) && MediaCodec.parse([7, 1, 2]) == .volume(.up, value: nil) &&
          MediaCodec.parse([7, 1, 2, 2, 1, 0, 0, 0]) == .volume(.up, value: 1) &&
          MediaCodec.parse([7, 1, 1, 2, 80, 0, 0, 0]) == .volume(.set, value: 80) &&
          MediaCodec.parse([7, 1, 3]) == .volume(.down, value: nil), "music: volume commands (Fit3-App's vectors)")
    check(MediaCodec.parse([7, 1, 9]) == nil && MediaCodec.parse([7, 2, 1]) == nil && MediaCodec.parse([7]) == nil,
          "music: a malformed volume command is ignored")
    let app = Array("org.example.player".utf8)
    check(MediaCodec.parse([9, 1, UInt8(app.count)] + app) == .queue(appId: "org.example.player") &&
          MediaCodec.parse([0x89, 1, 1, UInt8(app.count)] + app) == .queue(appId: "org.example.player") &&
          MediaCodec.parse([0x89, 1, 1, 50]) == .queue(appId: "") &&
          MediaCodec.parse([8, 1, 3] + Array("a.b".utf8)) == .appInfo(appId: "a.b"), "music: queue and player-name requests")
    check(MediaCodec.parse([0x57, 1, 1, 1]) == nil && MediaCodec.parse([0x11]) == nil && MediaCodec.parse([]) == nil &&
          MediaCodec.parse([30]) == nil, "music: replies and unknown ids aren't requests")
    check(MediaCodec.describe([4, 1, 2, 2, 2]) == "playPause pressed" && MediaCodec.describe(meta) == "track" &&
          MediaCodec.describe(present) == "player" && MediaCodec.describe(MediaCodec.player(appId: "")) == "no player",
          "music: log labels")
}
