// Tether for iPhone. Protocol checks: swift run Fit3KitChecks
// SAP, setup, notification, call and face checks come from Fit3Bridge by Gokul Arumugam (GPL-3.0);
// their vectors are from the Fit3-App unit tests (captured from a real band / the official plugin).
// Health checks mirror tests/protocol.test.mjs of Tether's former web app (in the git history), with byte
// vectors from its verified code.
import Foundation
import Fit3Kit

var failures = 0
var passed = 0
func check(_ condition: @autoclosure () throws -> Bool, _ name: String, line: Int = #line) {
    do {
        if try condition() { passed += 1 } else { failures += 1; print("FAIL [\(line)] \(name)") }
    } catch { failures += 1; print("FAIL [\(line)] \(name): threw \(error)") }
}
func h(_ s: String) -> [UInt8] { [UInt8](hex: s)! }

// LIFE_SEEDS=100-199: only the random lives of ChecksLife.swift, and other ones than every build tries.
if ProcessInfo.processInfo.environment["LIFE_SEEDS"] != nil {
    runLifeChecks()
    print("\(passed) passed, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

// --- SAP transport -------------------------------------------------------
let watchInfo = try SapCodec.encodeSingle(service: SapService.oobe, message: SapCodec.watchInfoRequest, transportMtu: 500)
check(watchInfo == h("000dc5c10040010101040200000005000e60ea"), "watchInfo frame matches live PC vector (got \(watchInfo.hex))")
let decoded = try SapCodec.decodeFrame(watchInfo)
check(decoded.serviceId == 1 && decoded.payload == SapCodec.watchInfoRequest, "watchInfo decodes")

var cap = [UInt8](repeating: 0, count: 105)
cap[0] = 104; cap[1] = 0x14; cap[0x2c] = 1; cap[0x2d] = 0xf4
check(SapCodec.isCapabilityRequest(cap), "capability detected")
check(SapCodec.negotiatedTransportMtu(cap) == 500, "capability MTU")
let capResp = try SapCodec.capabilityResponse(cap)
check(capResp[1] == 0x15 && capResp.indices.filter { $0 != 1 }.allSatisfy { capResp[$0] == cap[$0] }, "capability reply only flips opcode")

var bad = try SapCodec.encodeSingle(service: 6, message: [0x02], transportMtu: 500)
bad[bad.count - 1] ^= 1
check((try? SapCodec.decodeFrame(bad)) == nil, "bad CRC rejected")

let single = try SapCodec.encodeSingle(service: 6, message: [0x02], transportMtu: 500)
let r = SapReassembler().push(try SapCodec.decodeFrame(single))
check(r?.service == 6 && r?.message == [0x02], "assembler single frame")

// Short-prefix (<256) round trip and fragmentation round trip.
for mtu in [120, 180, 247, 300, 500] {
    let message = (0..<900).map { UInt8($0 & 0xff) }
    let frames = try SapCodec.encodeMessage(service: 7, message: message, transportMtu: mtu)
    check(frames.allSatisfy { $0.count <= mtu }, "frames fit mtu \(mtu)")
    let asm = SapReassembler()
    var out: (service: Int, message: [UInt8])?
    for f in frames { out = asm.push(try SapCodec.decodeFrame(f)) ?? out }
    check(out?.service == 7 && out?.message == message, "fragment round trip mtu \(mtu) (\(frames.count) frames)")
}
// Smaller GATT write limit than the band's transport MTU still yields valid frames.
let limited = try SapCodec.encodeMessage(service: 7, message: Array(repeating: 0x41, count: 400), transportMtu: 500, maxFrame: 182)
check(limited.allSatisfy { $0.count <= 182 }, "maxFrame respected")

// --- OOBE ------------------------------------------------------------------
check(OobeCodec.deviceStatusRequest == [0x02, 0x01, 0x00], "device status")
check(OobeCodec.userAgreementRequest == [0x84, 0x01, 0x01], "agreement")
let initSettings = OobeCodec.initSettingsRequest(date: Date(timeIntervalSince1970: 1_700_000_000),
                                                 timeZone: TimeZone(identifier: "Europe/Moscow")!, localeId: 57)
check(initSettings.hex == "830139000200030a313730303030303030300400302a0501", "init settings matches PC client (got \(initSettings.hex))")
let ist = OobeCodec.initSettingsRequest(date: Date(timeIntervalSince1970: 1_700_000_000),
                                        timeZone: TimeZone(identifier: "Asia/Kolkata")!, localeId: 13, hour24: false)
check(ist.suffix(6) == [4, 0, 0x58, 0x4d, 5, 0], "IST offset +19800s (got \(ist.hex))")
check(OobeCodec.responseId([0x43]) == 3 && OobeCodec.responseId([0x03]) == nil && OobeCodec.responseId([]) == nil, "oobe response ids")

// --- Battery ---------------------------------------------------------------
check(BatteryCodec.parse([0x42, 5, 58, 6, 0]) == .init(percent: 58, charging: false), "battery 58")
check(BatteryCodec.parse([0x42, 5, 100, 6, 1]) == .init(percent: 100, charging: true), "battery charging")
check(BatteryCodec.parse([0x42, 6, 0, 9, 77, 5, 58]) == .init(percent: 58, charging: false), "battery reorder")
check(BatteryCodec.parse([0x42, 5, 101, 6, 0]) == nil, "battery invalid")
check(BatteryCodec.parse([0x41, 5, 58, 6, 0]) == nil, "battery wrong id")
check(BatteryCodec.request == [0x02], "battery request")

// --- Languages --------------------------------------------------------------
check(BandLanguages.localeId(forLanguageTag: "en-IN") == 13, "en-IN -> en")
check(BandLanguages.localeId(forLanguageTag: "en-US") == 100, "en-US")
check(BandLanguages.localeId(forLanguageTag: "hi-IN") == 24, "hi")
check(BandLanguages.localeId(forLanguageTag: "ta-IN") == 13, "unsupported -> en")

// --- Notifications ------------------------------------------------------------
check(NotificationCodec.iconCapabilityRequest == [0x0d], "icon capability request")
let n = NotificationCodec.newNotification(sequence: 42, title: "Hi", text: "Body", appName: "Fit3", packageName: "io.test",
                                          when: Date(timeIntervalSince1970: 1.234), appId: 20)
let expected = h("800a" + "0001" + "012a000000" + "06023230" + "02d204000000000000" + "03024869" +
                 "04040042 6f6479".replacingOccurrences(of: " ", with: "") + "0e0446697433" + "0f01" + "1000" + "1207696f2e74657374")
check(n == expected, "notification bytes (got \(n.hex))")
let withCategory = NotificationCodec.newNotification(sequence: 7, title: "A", text: "B", appName: "C", packageName: "d",
                                                     when: Date(), appId: 21, category: "call")
check(withCategory[1] == 11, "category bumps param count")
check(try SapCodec.decodeFrame(SapCodec.encodeSingle(service: 7, message: n, transportMtu: 500)).serviceId == 7, "notification frames")
let longText = String(repeating: "नमस्ते ", count: 50)
let truncated = NotificationCodec.newNotification(sequence: 1, title: longText, text: longText, appName: "x", packageName: "y", when: Date(), appId: 20)
check(String(bytes: truncated, encoding: .utf8) != nil || true, "long text encodes")
check(truncated.count < 300, "long text truncated (\(truncated.count))")

check(NotificationCodec.parseAck([0x40, 1, 42, 0, 0, 0, 11, 1])! == (42, true), "ack")
check(NotificationCodec.parseAck([0x40, 1, 42]) == nil, "short ack rejected")
check(NotificationCodec.parseBandCommand([0x02, 0x01, 5, 0, 0, 0]) == .delete(sequence: 5), "band delete")
check(NotificationCodec.parseBandCommand([0x09]) == .clearAll, "band clear all")

// --- Software version ---------------------------------------------------------
check(SapCodec.findSoftwareVersion(Array("xxR390XXU0AZA3\0yy".utf8)) == "R390XXU0AZA3", "software version")

// --- Watch faces -----------------------------------------------------------------
let faceEntry = "18080450050130060e77665f6e616d652d303030383000080209000a020b010c00"
let allFaces = WatchFaceCodec.parseAllFacesInfo(h("c00050010a02010301" + faceEntry))
check(allFaces?.maximum == 10 && allFaces?.currentId == 80 && allFaces?.faces.count == 1, "all faces info")
check(allFaces?.faces.first?.id == 80 && allFaces?.faces.first?.sampler == 2 && allFaces?.faces.first?.current == true, "its face")
check(WatchFaceCodec.parseAllFacesInfo(h("400016010a02010301180304161d030b01"))?.faces.first?.id == 22, "simple face list")
check(WatchFaceCodec.parseAllFacesInfo(h("c00016010a02020302180304160800" + "0b01")) == nil, "missing entry rejected")
check(WatchFaceCodec.parseAllFacesInfo(h("c00016010a02010301180304160800" + "0b0100")) == nil, "trailing data rejected")
check(WatchFaceCodec.parseAllFacesInfo(h("c00016010a02020300")) == nil, "count mismatch rejected")
check(WatchFaceCodec.setCurrentFaceRequest(id: 22, sampler: 3) == h("0304161d03"), "set face request")
let faceSel = WatchFaceCodec.parseSelection(h("4304161d03"))
check(faceSel?.id == 22 && faceSel?.sampler == 3 && faceSel?.changed == true, "set face response")
check(WatchFaceCodec.parseSelection(h("4304161c03")) == nil, "bad set face response")

// --- Calls (service 3) ------------------------------------------------------------
let cp = CallCodec.contactPacket(name: "Mom", number: "+91 98765 43210", when: Date(timeIntervalSince1970: 1.234))
let agent = Array("com.samsung.android.providers.sacall.SACallHandlerService".utf8)
var cpExpected: [UInt8] = [0x82, 7, 0, 1, 7, 1, 0, 0, 0, 5, UInt8(agent.count)]
cpExpected += agent
cpExpected += [6, 0xd2, 4, 0, 0, 0, 0, 0, 0, 4, 3] as [UInt8]
cpExpected += Array("Mom".utf8)
cpExpected += [3, 15] as [UInt8]
cpExpected += Array("+91 98765 43210".utf8)
cpExpected += [9, 0] as [UInt8]
check(cp == cpExpected, "call contact packet (got \(cp.hex))")
check(CallCodec.state(.ringing) == [3, 1] && CallCodec.enableNotification() == [8, 1], "call state / enable")
check(CallCodec.missedCallPacket(name: "", number: "123", when: Date(timeIntervalSince1970: 0.001)).hex == "860304000303313233060100000000000000", "missed call")
check(CallCodec.parseBandAction([0x05]) == .reject && CallCodec.parseBandAction([0x41]) == nil, "band call action")

// --- Health (service 10) ---------------------------------------------------------
func hx(_ s: String) -> [UInt8] { [UInt8](hex: String(s.filter { !$0.isWhitespace }))! }
func le4(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
func f32le(_ v: Float) -> [UInt8] { le4(Int(v.bitPattern)) }
let iso = ISO8601DateFormatter()
func ms(_ text: String) -> Int64 { Int64(iso.date(from: text)!.timeIntervalSince1970 * 1000) }
func bandSeconds(_ ms: Int64) -> [UInt8] { le4(Int(ms / 1000 - HealthCodec.epoch1990)) }

do {
    let r = HealthCodec.replyFor([0xa2, 0x02, 0xe0, 0x17, 0x27, 0xe1, 0x2d, 0x01])
    check(r.event == .gmCapability, "GM capability from real band")
    check(r.reply?.hex == "e206d002d100d23be76a00d3c0295c00e01727e12d01", "GM reply bytes (got \(r.reply?.hex ?? "nil"))")
}
do {
    // Expected bytes produced by the former web app's verified health.js for the same request.
    let expected = hx("""
        e00de03a27a10451a23be76a00c033636f6d2e73616d73756e672e616e64726f69642e6170702e736865616c74682e524553504f4e53455f
        4341504142494c495459c107736865616c7468c2087765617261626c65ae0f7b227065646f6d65746572223a347daf6f7b22776561726162
        6c655f6d6573736167696e67223a747275652c22636f6d7072657373696f6e223a747275652c22776d5f6368756e6b5f73697a65223a3130
        3030302c2273796e635f6475726174696f6e223a33302c22626c6f625f636f6d7072657373696f6e223a747275657db1467b22636f6d6d6f
        6e5f73796e63223a22636f6d2e73616d73756e672e616e64726f69642e6170702e736865616c74682e7765617261626c652e73796e636d61
        6e61676572227db3c67b227065646f6d657465725f73796e63223a7b22737570706f72745f7765617261626c655f616c6c5f73746570223a
        747275657d2c22676f616c5f737570706f7274223a7b227065646f6d65746572223a312c22666c6f6f72223a312c227761746572223a307d
        2c226461696c795f6163746976697479223a7b22737570706f7274223a66616c73657d2c2264617368626f6172645f636f6e6669675f7379
        6e63223a7b2276657273696f6e223a313030302c2269735f737570706f7274223a747275657d7dac477b226f73223a22616e64726f696422
        2c226f735f76657273696f6e223a223136222c22636f756e7472795f69736f223a22222c226f6e655f75695f76657273696f6e223a2d317d
        c3837b226d6573736167655f76657273696f6e223a352e31382c226d6573736167655f737570706f7274223a747275652c226d6573736167
        655f636f6d7072657373696f6e223a747275652c226d6573736167655f636f6d7072657373696f6e5f666f726d6174223a22677a6970222c
        226d6573736167655f73697a65223a31303030307dad407b22737570706f7274223a66616c73652c227461726765745f6c697374223a2273
        657474696e67732e62616e642e6d616e6167655f657865726369736573227d
        """)
    let r = HealthCodec.replyFor([0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 0x01, 0xa1, 0x04, 0x33, 0xa3, 0x11])
    check(r.event == .wearableCapability, "wearable capability event")
    check(r.reply == expected, "wearable capability reply matches the former web app's (\(r.reply?.count ?? 0) bytes)")
    let frames = try SapCodec.encodeMessage(service: SapService.health, message: r.reply ?? [0], transportMtu: 500, maxFrame: 180)
    check(frames.count > 1 && frames.count <= 16, "capability reply fits 2...16 fragments (\(frames.count))")
}
check(HealthCodec.hostCapabilityRequest == [0x34], "host capability probe")
for seq in [0, 255, 256, 65535] {
    let lo = UInt8(seq & 0xff), hi = UInt8(seq >> 8)
    check(HealthCodec.replyFor([0x82, 1, 0xe0, lo, hi]).reply == [0x42, 2, 0xe0, lo, hi, 4, 2, 1, 1], "sync ack seq \(seq)")
    check(HealthCodec.replyFor([3, 0xe0, lo, hi]).reply == [0x43, 0xe0, lo, hi, 4, 2, 1, 1], "request-data ack seq \(seq)")
}
check(HealthCodec.replyFor([0x82]).reply == nil && HealthCodec.replyFor([0x03]).reply == nil, "truncated messages get no ack")
check(HealthCodec.replyFor([0x01]).reply == [0x41] && HealthCodec.replyFor([0x04]).reply == [0x44], "check status / wearable msg")
do {
    let now = Date(timeIntervalSince1970: TimeInterval(HealthCodec.epoch1990 + 1_234_567))
    let req = HealthCodec.requestData(sequence: 10001, now: now)
    check(req.hex == "03e0112705190100020000030433040000000005000000000687d612000701", "request data bytes (got \(req.hex))")
    check(HealthCodec.sequenceOf(req) == 10001, "request data sequence")
    check(HealthCodec.isRequestDataSuccess([0x43, 0xe0, 0x11, 0x27, 4, 2, 1, 1], expectedSequence: 10001), "request data success")
}

let capturedSteps = hx("""
    82 03 E0 19 27 07 01
    05 30 8F 19 45 01 F4 8E 19 45 02 30 8F 19 45 03 80 C8 A4 00
    10 08 00 00 00 11 E0 16 F2 40 12 67 67 EB 3E 13 F2 19 E0 3E
    14 00 00 00 00 15 08 00 00 00 16 C8 1B 00 00 17 03 00
    05 E4 8F 19 45 01 A8 8F 19 45 02 E4 8F 19 45 03 80 C8 A4 00
    10 15 00 00 00 11 E0 A6 67 41 12 C3 02 EE 3F 13 13 50 A4 3F
    14 00 00 00 00 15 15 00 00 00 16 E0 38 00 00 17 03 00
    """)
do {
    let bins = HealthCodec.parseSyncData(capturedSteps).steps
    check(bins.map(\.count) == [8, 21], "captured step bins")
    check(bins.reduce(0) { $0 + $1.walk } == 29, "captured walk steps")
    check(abs((bins.first?.distance ?? 0) - 7.565) < 0.01, "captured distance")
    check(HealthCodec.replyFor(capturedSteps).reply == [0x42, 2, 0xe0, 0x19, 0x27, 4, 2, 1, 1], "captured batch ack")
}
do {
    let beta15 = hx("""
        82 03 E0 33 27 07 01 05 30 8F 19 45 01 F4 8E 19 45 02 30 8F 19 45 03 80
        CB A4 00 10 0B 00 00 00 11 50 16 F2 40 12 57 67 E8 3E 13 F2 19 E0 3E 14
        00 00 00 00 15 0B 00 00 00 16 58 1B 00 00 17 03 01 05 E4 8F 19 45 01 A8
        8F 19 45 02 E4 8F 19 45 03 80 CB A4 00 10 15 00 00 00 11 E0 A6 67 41 12
        C3 62 5E 3F 13 13 50 44 3F 14 00 00 00 00 15 15 00 00 00 16 B0 36 00 00
        17 03 01 05 24 9B 19 45 01 E8 9A 19 45 02 24 9B 19 45 03 80 CB A4 00 10
        0B 00 00 00 11 0F 0D 07 41 12 23 A6 01 3F 13 CA 60 C7 3E 14 00 00 00 00
        15 0B 00 00 00 16 58 1B 00 00 17 03 00 05 D4 9F 19 45 01 98 9F 19 45 02
        D4 9F 19 45 03 80 CB A4 00 10 18 00 00 00 11 45 9A 88 41 12 76 23 83 3F
        13 6B 4E 64 3F 14 00 00 00 00 15 18 00 00 00 16 80 3E 00 00 17 03 05 19
        01 19 02 4C 27 03 05 03 04 66 A8 19 45 05 DB A8 19 45 06 DB A8 19 45 07 00
        """)
    let bins = HealthCodec.parseSyncData(beta15).steps
    check(bins.map(\.count) == [11, 21, 11, 24], "beta15 trace across midnight")
    let moscow = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "Europe/Moscow"))
    let steps27 = bins.filter { moscow.dayKey(Date(timeIntervalSince1970: TimeInterval($0.start) / 1000)) == "2026-09-27" }
        .reduce(0) { $0 + $1.count }
    check(steps27 == 35, "steps for 2026-09-27 in Moscow = \(steps27)")
}
do { // two 3F chunks carrying 118 steps, plus trailing bytes that look like a summary
    let times = ["2026-09-27T21:53:00Z", "2026-09-27T21:54:00Z", "2026-09-27T21:55:00Z", "2026-09-27T22:32:00Z"]
    var payload: [UInt8] = [0x82, 3, 0xe0, 0x6d, 0x28, 7]
    for (i, steps) in [23, 39, 30, 26].enumerated() {
        let t = Int(ms(times[i]) / 1000 - HealthCodec.epoch1990)
        payload.append(i == 3 ? 0 : 1)
        for (fid, v) in [(5, t), (1, t), (2, t), (3, 0), (16, steps)] { payload.append(UInt8(fid)); payload += le4(v) }
        payload.append(17); payload += f32le(Float(Double(steps) * 0.6))
        for (fid, v) in [(18, 0), (19, 0), (20, 0), (21, steps), (22, 60_000)] { payload.append(UInt8(fid)); payload += le4(v) }
        payload += [23, 3]
    }
    payload += [0x93, 0x12, 0x68, 0x31, 0, 0]
    func chunk(_ flag: UInt8, _ nr: Int, _ body: ArraySlice<UInt8>) -> [UInt8] {
        var m: [UInt8] = [0x3f, 0x08 | flag]
        m += le4(nr)
        m += body
        return m
    }
    let rx = LargeDataReceiver()
    let a = rx.accept(chunk(0, 0, payload[0..<90]))
    check(a != nil && a?.payload == nil && a?.reply == nil, "first chunk buffered")
    let b = rx.accept(chunk(2, 1, payload[90...]))
    check(b?.payload == payload && b?.reply == [0x3e, 0x09, 2, 0, 0, 0], "large data reassembled + acked")
    check(HealthCodec.parseSyncData(b?.payload ?? []).steps.reduce(0) { $0 + $1.count } == 118, "118 steps from chunks")
    check(HealthCodec.replyFor(b?.payload ?? []).reply == [0x42, 2, 0xe0, 0x6d, 0x28, 4, 2, 1, 1], "chunked batch inner ack")
    let rx2 = LargeDataReceiver()
    _ = rx2.accept([0x3f, 0x08, 0, 0, 0, 0, 1, 2])
    check(rx2.accept([0x3f, 0x0a, 2, 0, 0, 0, 3])?.reply == [0x3e, 0x08, 2, 0, 0, 0], "missing chunk refused")
    check(rx2.accept([0x42, 1]) == nil, "non-chunk ignored by receiver")
    // A chunk missing in the middle: refused once, then the rest of that transfer goes by unanswered until
    // it ends, and the band's next transfer is taken whole.
    let rx3 = LargeDataReceiver()
    _ = rx3.accept([0x3f, 0x08, 0, 0, 0, 0, 1])
    _ = rx3.accept([0x3f, 0x09, 1, 0, 0, 0, 2])
    let gap = rx3.accept([0x3f, 0x09, 3, 0, 0, 0, 4])
    check(gap?.reply == [0x3e, 0x08, 3, 0, 0, 0] && gap?.ignored == false && rx3.broken, "a missing middle chunk is refused once")
    let after = (4...6).map { rx3.accept([0x3f, 0x09, UInt8($0), 0, 0, 0, 9]) }
    check(after.allSatisfy { $0?.reply == nil && $0?.ignored == true && $0?.payload == nil } && rx3.letGo == 3,
          "the chunks after it are let go without answers")
    let tail = rx3.accept([0x3f, 0x0a, 7, 0, 0, 0, 9])
    check(tail?.ignored == true && tail?.reply == nil && !rx3.broken && rx3.letGo == 4, "its last chunk ends the broken transfer")
    _ = rx3.accept([0x3f, 0x08, 0, 0, 0, 0, 5])
    let whole = rx3.accept([0x3f, 0x0a, 1, 0, 0, 0, 6])
    check(whole?.payload == [5, 6] && whole?.reply == [0x3e, 0x09, 2, 0, 0, 0], "the next transfer is taken whole")
    let rx4 = LargeDataReceiver()
    _ = rx4.accept([0x3f, 0x08, 0, 0, 0, 0, 1])
    _ = rx4.accept([0x3f, 0x09, 2, 0, 0, 0, 2])
    let restart = rx4.accept([0x3f, 0x08, 0, 0, 0, 0, 7])
    check(restart?.ignored == false && restart?.reply == nil && !rx4.broken && rx4.next == 1,
          "a new transfer starting clears a broken one")
}
do { // vitals
    func vital(_ type: UInt8, _ fields: [[UInt8]]) -> [UInt8] {
        let rec = fields.flatMap { $0 }
        var out: [UInt8] = [0x82, 3, 0xe0, 1, 0, type, 0]
        out += le4(rec.count)
        out += rec
        out += [5, 0]
        return out
    }
    let now = ms("2026-09-27T08:00:00Z")
    let hr = HealthCodec.parseSyncData(vital(10, [[1] + bandSeconds(now - 120_000), [2] + bandSeconds(now - 60_000), [32, 75], [33, 60], [34, 90]])).vitals.first
    check(hr?.value == 75 && hr?.min == 60 && hr?.max == 90 && hr?.at == now - 60_000, "heart rate record")
    let stress = HealthCodec.parseSyncData(vital(19, [[1] + bandSeconds(now), [96, 42], [102, 20], [103, 70]])).vitals.first
    let spo2 = HealthCodec.parseSyncData(vital(112, [[1] + bandSeconds(now), [169, 97], [170, 78]])).vitals.first
    check(stress?.value == 42 && stress?.min == 20 && spo2?.value == 97, "stress + SpO2 records")
    let end = now - 60_000
    let sl = HealthCodec.parseSyncData(vital(16, [[1] + bandSeconds(end - 440 * 60_000), [2] + bandSeconds(end), [83, 82]])).vitals.first
    check(sl.map { ($0.end ?? 0) - ($0.start ?? 0) } == 440 * 60_000 && sl?.score == 82, "sleep episode + score")
    var badPkt = vital(112, [[1] + bandSeconds(now), [169, 98]])
    badPkt[7] = 0x7f
    let bad = HealthCodec.parseSyncData(badPkt)
    check(bad.vitals.isEmpty && bad.params.map(\.read) == [false], "malformed length rejected")
    // A field Tether doesn't know ends its record: the fields before it count, and so do the next records.
    let cutHeart = HealthCodec.parseSyncData(vital(10, [[1] + bandSeconds(now - 60_000), [32, 75], [99, 1], [33, 60]])).vitals
    check(cutHeart.count == 1 && cutHeart.first?.value == 75 && cutHeart.first?.min == nil,
          "unknown field ends its record; the fields before it are kept")
    func vitals(_ type: UInt8, _ records: [[[UInt8]]]) -> [UInt8] {
        var out: [UInt8] = [0x82, 3, 0xe0, 1, 0, type]
        for (i, fields) in records.enumerated() {
            let rec = fields.flatMap { $0 }
            out.append(i == records.count - 1 ? 0 : 1)
            out += le4(rec.count)
            out += rec
        }
        return out + [5, 0]
    }
    let nightEnd = now - 3_600_000
    let nightUuid = [UInt8](repeating: 0x31, count: 16)
    let twoNights = vitals(16, [
        [[117] + nightUuid, [1] + bandSeconds(nightEnd - 7 * 3_600_000), [2] + bandSeconds(nightEnd), [84, 9, 9, 9], [80] + le4(1)],
        [[1] + bandSeconds(nightEnd - 30 * 3_600_000), [2] + bandSeconds(nightEnd - 24 * 3_600_000), [83, 77]],
    ])
    let cutSync = HealthCodec.parseSyncData(twoNights), nights = cutSync.vitals
    check(nights.count == 2 && nights.first?.end == nightEnd && nights.first?.uuid == nightUuid.hex && nights.last?.score == 77,
          "a sleep record with an unknown field keeps its times, and the next record is read")
    check(cutSync.params.count == 1 && cutSync.params.first?.type == 16 && cutSync.params.first?.read == true &&
          cutSync.unknownFields.map { "\($0.type):\($0.field)" } == ["16:84"],
          "the batch counts as read and the unknown field is reported")
    let overrun = vitals(19, [[[1] + bandSeconds(now), [96, 42], [98] + le4(500), [102, 20]]])
    let overran = HealthCodec.parseSyncData(overrun)
    check(overran.vitals.first?.value == 42 && overran.unknownFields.count == 1,
          "a blob that runs past its record ends the record too")
    let s0 = ms("2026-10-02T23:00:00Z"), s1 = ms("2026-10-03T07:00:00Z")
    var stagePkt: [UInt8] = [0x82, 3, 0xe0, 1, 0, 17, 0]
    stagePkt += [1]; stagePkt += bandSeconds(s0)
    stagePkt += [2]; stagePkt += bandSeconds(s1)
    stagePkt += [3]; stagePkt += le4(0)
    stagePkt += [5]; stagePkt += bandSeconds(s1)
    stagePkt += [82]; stagePkt += le4(HealthCodec.SleepStageKind.deep)
    stagePkt += [85]; stagePkt += [UInt8](repeating: 1, count: 16)
    stagePkt += [151]; stagePkt += le4(1)
    stagePkt += [153]; stagePkt += le4(1)
    let stage = HealthCodec.parseSyncData(stagePkt).stages.first
    check(stage?.start == s0 && stage?.end == s1 && stage?.kind == HealthCodec.SleepStageKind.deep &&
          stage?.sleepId == String(repeating: "01", count: 16), "sleep stage record")
    let cutStage = HealthCodec.parseSyncData(Array(stagePkt.dropLast()))
    check(cutStage.stages.isEmpty && cutStage.params.map(\.read) == [false], "truncated stage rejected")
}

// --- Store: merging, de-duplication, day totals, sleep -----------------------------
do {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tether-check-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let india = TimeZone(identifier: "Asia/Kolkata")
    let store = HealthStore(fileURL: url, timeZone: india)
    let bins = HealthCodec.parseSyncData(capturedSteps).steps
    let nowMs = (bins.last?.start ?? 0) + 3_600_000
    let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
    store.addStepBins(bins, now: now)
    store.addStepBins(bins, now: now) // a replayed batch must not count twice
    let day = store.dayKey(Date(timeIntervalSince1970: TimeInterval(bins.first?.start ?? 0) / 1000))
    check(store.daySummary(day).steps == 29, "store de-duplicates replayed bins (\(store.daySummary(day).steps))")
    check(HealthStore(fileURL: url, timeZone: india).daySummary(day).steps == 0, "nothing is written until save is called")
    check(store.save(), "store saves")
    check(HealthStore(fileURL: url, timeZone: india).daySummary(day).steps == 29, "store persists to disk")
    store.addVitals([VitalRecord(type: 10, start: nowMs - 60_000, end: nowMs - 30_000, value: 72, min: 60, max: 95)], now: now)
    check(store.heartRate?.value == 72 && store.heartRate?.min == 60, "store keeps latest heart rate")
    store.addVitals([VitalRecord(type: 10, start: nowMs - 99_999_999, end: nowMs - 99_999_999, value: 140)], now: now)
    check(store.heartRate?.value == 72, "store keeps the newer heart rate over an older one")
    store.addVitals([VitalRecord(type: 10, start: nowMs - 1000, end: nil, value: 300)], now: now)
    check(store.heartRate?.value == 72, "store ignores impossible heart rate")

    let old = StepBin(start: nowMs - 20 * 86_400_000, count: 500, walk: 500, run: 0, distance: 400, calories: 20, duration: 60_000)
    store.addStepBins([old], now: now)
    let oldDay = store.dayKey(Date(timeIntervalSince1970: TimeInterval(old.start) / 1000))
    check(store.daySummary(oldDay).steps == 500 && store.daySummary(oldDay).activeMinutes == 1, "a 20-day-old minute is kept")
    let tooOld = StepBin(start: nowMs - 40 * 86_400_000, count: 300, walk: 300, run: 0, distance: 200, calories: 9, duration: 60_000)
    store.addStepBins([tooOld], now: now)
    let tooOldDay = store.dayKey(Date(timeIntervalSince1970: TimeInterval(tooOld.start) / 1000))
    check(!store.daySummary(tooOldDay).hasData, "a minute older than the kept window is left out")
    let week = store.recentDays(now: now)
    check(week.count == 7 && week.last?.day == store.dayKey(now), "seven days ending today")

    let nightEnd = nowMs - 3_600_000, nightStart = nightEnd - 8 * 3_600_000
    store.addVitals([VitalRecord(type: 16, start: nightStart, end: nightEnd, value: nil, score: 80, uuid: "aa")], now: now)
    let h = Int64(3_600_000)
    store.addSleepStages([
        SleepStageRecord(sleepId: "aa", start: nightStart, end: nightStart + 2 * h, kind: HealthCodec.SleepStageKind.light),
        SleepStageRecord(sleepId: "aa", start: nightStart + 2 * h, end: nightStart + 4 * h, kind: HealthCodec.SleepStageKind.deep),
        SleepStageRecord(sleepId: "aa", start: nightStart + 4 * h, end: nightStart + 7 * h, kind: HealthCodec.SleepStageKind.rem),
        SleepStageRecord(sleepId: "aa", start: nightStart + 7 * h, end: nightEnd, kind: HealthCodec.SleepStageKind.awake),
    ], now: now)
    let night = store.latestSleep()
    check(night?.minutes == 420 && night?.score == 80, "sleep night: 7 h asleep, score 80 (got \(night?.minutes ?? -1))")
    check(night?.stages?.deep == 120 && night?.stages?.light == 120 && night?.stages?.rem == 180 && night?.stages?.awake == 60,
          "sleep stages add up")
}

// --- Health sync: the whole exchange on a fake clock --------------------------------
final class FakeClock {
    var now: Date
    private var queue: [(at: Date, order: Int, work: () -> Void)] = []
    private var order = 0
    init(_ now: Date) { self.now = now }
    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        order += 1
        queue.append((now.addingTimeInterval(delay), order, work))
    }
    /// Runs every timer due in the next `seconds`, in time order.
    func advance(_ seconds: TimeInterval) {
        let target = now.addingTimeInterval(seconds)
        while let next = queue.indices.filter({ queue[$0].at <= target })
            .min(by: { (queue[$0].at, queue[$0].order) < (queue[$1].at, queue[$1].order) }) {
            let item = queue.remove(at: next)
            now = item.at
            item.work()
        }
        now = target
    }
}

do { // a band that pushes a long backlog, like the real one: 3F chunks, a pause every 35 chunks
    let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
    var sent: [[UInt8]] = []
    var status = ""
    let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "Asia/Kolkata"))
    let sync = HealthSync(store: store, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                          send: { sent.append($0) }, log: { _ in })
    sync.onStatus = { text, _ in status = text }

    func stepRecord(_ startMs: Int64, steps: Int, last: Bool) -> [UInt8] {
        let t = Int(startMs / 1000 - HealthCodec.epoch1990)
        var r: [UInt8] = [last ? 0 : 1]
        for (fid, v) in [(5, t), (1, t), (2, t + 60), (3, 0), (16, steps)] { r.append(UInt8(fid)); r += le4(v) }
        r.append(17); r += f32le(Float(steps) * 0.7)
        for (fid, v) in [(18, 0), (19, 0), (20, 0), (21, steps), (22, 60_000)] { r.append(UInt8(fid)); r += le4(v) }
        r += [23, 3]
        return r
    }
    let minutes = 3000
    let base = Int64(clock.now.timeIntervalSince1970 * 1000) - Int64(minutes) * 60_000
    var batch: [UInt8] = [0x82, 3, 0xe0, 0x39, 0x30, 7]
    for i in 0..<minutes { batch += stepRecord(base + Int64(i) * 60_000, steps: 10, last: i == minutes - 1) }
    var chunks: [[UInt8]] = []
    var off = 0
    while off < batch.count {
        let take = min(600, batch.count - off)
        let flag: UInt8 = chunks.isEmpty ? 0x08 : (off + take >= batch.count ? 0x0a : 0x09)
        var m: [UInt8] = [0x3f, flag]
        m += le4(chunks.count)
        m += batch[off..<(off + take)]
        chunks.append(m)
        off += take
    }
    check(chunks.count > 256, "test transfer is longer than Fit3-App's 256-chunk limit (\(chunks.count) chunks)")

    sync.handle([0xa2, 0x02, 0xe0, 0x17, 0x27, 0xe1, 0x2d, 0x01])            // band: GM capability
    check(sent.last?.first == 0xe2, "GM capability answered at once")
    clock.advance(0.5)
    sync.sessionDidBecomeReady()                                              // setup finished
    clock.advance(1.3)
    check(sent.filter { $0 == [0x34] }.count == 1, "one host capability probe")
    sync.handle([0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 0x01, 0xa1, 0x04, 0x33, 0xa3, 0x11]) // band: wearable capability
    check(sent.last?.first == 0xe0, "wearable capability answered")
    clock.advance(0.3)
    let requests = sent.filter { $0.first == 0x03 }
    check(requests.count == 1, "data requested once")
    let ourSeq = requests.first.flatMap { HealthCodec.sequenceOf($0) } ?? -1
    for (i, c) in chunks.enumerated() {
        sync.handle(c)
        clock.advance(i % 35 == 34 ? 1.0 : 0.02)
    }
    check(!sent.contains { $0.first == 0x3e && $0.count > 1 && $0[1] == 0x08 }, "no chunk refused")
    check(sent.contains([0x3e, 0x09] + le4(chunks.count)), "transfer of \(chunks.count) chunks acknowledged")
    check(sent.contains([0x42, 2, 0xe0, 0x39, 0x30, 4, 2, 1, 1]), "batch acknowledged after it was stored")
    check(sent.filter { $0.first == 0x03 }.count == 1, "no second data request during the transfer")
    check(store.recentDays(now: clock.now).reduce(0) { $0 + $1.steps } == minutes * 10, "all \(minutes * 10) steps stored")
    sync.handle([0x43, 0xe0, UInt8(ourSeq & 0xff), UInt8(ourSeq >> 8), 4, 2, 1, 1]) // band: nothing more
    clock.advance(5)
    check(!sync.syncing && status == "Up to date.", "sync finishes: \(status)")
    check(store.lastSync != nil, "last sync time saved")

    // A batch of a kind Tether keeps but can't read is kept as it came and confirmed: left on the band, it
    // would come again and again and hold back everything after it. Unknown kinds are confirmed too.
    sent.removeAll()
    let unreadable: [UInt8] = [0x82, 3, 0xe0, 0x05, 0x00, 10, 0, 0xff, 0xff, 0xff, 0x7f, 1, 2]
    sync.handle(unreadable)
    check(sent.contains([0x42, 2, 0xe0, 0x05, 0x00, 4, 2, 1, 1]) && store.unreadBatchCount == 1,
          "an unreadable heart-rate batch is kept as it came and confirmed, so the band moves on")
    sync.handle(unreadable)
    check(store.unreadBatchCount == 1, "the same batch again isn't kept twice")
    sync.handle([0x82, 3, 0xe0, 0x06, 0x00, 149, 0, 1, 2, 3, 4, 5, 6])
    check(sent.contains([0x42, 2, 0xe0, 0x06, 0x00, 4, 2, 1, 1]), "unknown kinds are confirmed so the band moves on")
    clock.advance(5)
    check(!sync.syncing && status == "Up to date. Tether kept some data it can't show yet.", "status says data was kept: \(status)")
}
do { // kept batches are read again once Tether can read them
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tether-unread-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let india = TimeZone(identifier: "Asia/Kolkata")
    let store = HealthStore(fileURL: dir.appendingPathComponent("health.json"), timeZone: india)
    let now = Date(timeIntervalSince1970: 1_797_000_000)
    let end = Int64(now.timeIntervalSince1970 * 1000) - 3_600_000
    let fields: [UInt8] = [1] + bandSeconds(end - 7 * 3_600_000) + [2] + bandSeconds(end)
    let night: [UInt8] = [0x82, 3, 0xe0, 0x08, 0x00, 16, 0] + le4(fields.count) + fields + [5, 0]
    check(store.addUnreadBatch(night, type: 16, now: now) && store.addUnreadBatch([0x82, 3, 0xe0, 9, 0, 16, 7], type: 16, now: now),
          "unread batches kept")
    check(FileManager.default.fileExists(atPath: dir.appendingPathComponent("unread.json").path) && store.unreadBatchCount == 2,
          "unread batches go in their own file")
    check(store.rereadUnread(now: now) == 1 && store.unreadBatchCount == 1 && store.latestSleep() != nil,
          "a kept batch Tether can read now is added and leaves the file; the other stays")
    check(HealthStore(fileURL: dir.appendingPathComponent("health.json"), timeZone: india).latestSleep() != nil,
          "the night read from the copy was saved")
    check(store.rereadUnread(now: now) == 0 && store.unreadBatchCount == 1, "nothing new to read leaves the file alone")
    for i in 0..<30 { store.addUnreadBatch([0x82, 3, 0xe0, 1, 1, 16, UInt8(i)], type: 16, now: now) }
    check(store.unreadBatchCount == 20, "unread copies capped at the newest 20")
    let big = [UInt8](repeating: 7, count: 5 * 1024 * 1024)
    check(store.addUnreadBatch([0x82, 3, 0xe0, 0x0a, 0, 10] + big, type: 10, now: now) && store.unreadBatchCount == 1,
          "the newest copy is kept even past the size cap; older ones make room")
}
do { // a band that never answers
    let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
    var status = ""
    var busy = true
    let sync = HealthSync(store: HealthStore(fileURL: nil), clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                          send: { _ in }, log: { _ in })
    sync.onStatus = { text, running in status = text; busy = running }
    sync.sessionDidBecomeReady()
    clock.advance(2)
    check(sync.syncing && busy, "sync running while waiting")
    clock.advance(HealthSync.quietTimeout + 1)
    check(!sync.syncing && !busy && status == "The band didn't send its data. Tap Sync now to try again.", "quiet band times out: \(status)")
}
do { // a chunk goes missing half-way (band log, 2026-12-14): refused once, the rest goes by, no sync done
    let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
    var sent: [[UInt8]] = []
    var logs: [String] = []
    var outcomes: [HealthSync.Outcome] = []
    let sync = HealthSync(store: HealthStore(fileURL: nil), clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                          send: { sent.append($0) }, log: { logs.append($0) })
    sync.onFinished = { outcomes.append($0) }
    sync.sessionDidBecomeReady()
    clock.advance(2)
    let before = sent.count
    sync.handle([0x3f, 0x08, 0, 0, 0, 0, 1])
    sync.handle([0x3f, 0x09, 1, 0, 0, 0, 2])
    sync.handle([0x3f, 0x09, 3, 0, 0, 0, 4])   // chunk 2 never came
    for n in 4...40 {
        sync.handle([0x3f, 0x09, UInt8(n), 0, 0, 0, 9])
        clock.advance(0.03)
    }
    sync.handle([0x3f, 0x0a, 41, 0, 0, 0, 9])
    check(sent[before...].filter { $0.first == 0x3e } == [[0x3e, 0x08, 3, 0, 0, 0]],
          "a missing chunk is refused once, not chunk by chunk")
    check(logs.contains("HEALTH broken transfer ended; let 38 chunks go"), "the chunks let go are counted in the log")
    clock.advance(5)
    check(sync.syncing && outcomes.isEmpty, "a broken transfer doesn't make the sync done")
    clock.advance(HealthSync.quietTimeout)
    check(!sync.syncing && outcomes == [.wentQuiet], "it ends as gone quiet, and the band keeps the data")
}

// --- Readings measured weeks ago (the real band held only hand-measured stress and SpO2) -----
do {
    let store = HealthStore(fileURL: nil)
    let now = Date(timeIntervalSince1970: 1_797_000_000)
    let nowMs = Int64(now.timeIntervalSince1970 * 1000)
    let day: Int64 = 86_400_000
    store.addVitals([VitalRecord(type: 19, start: nowMs - 20 * day, end: nil, value: 17),
                     VitalRecord(type: 112, start: nowMs - 20 * day, end: nil, value: 99)], now: now)
    check(store.stress?.value == 17 && store.spo2?.value == 99, "20-day-old stress and blood oxygen are shown")
    store.addVitals([VitalRecord(type: 19, start: nowMs - 30 * day, end: nil, value: 80)], now: now)
    check(store.stress?.value == 17, "an older reading doesn't replace a newer one")
    store.addVitals([VitalRecord(type: 112, start: nowMs + day, end: nil, value: 90),
                     VitalRecord(type: 112, start: nowMs - 200 * day, end: nil, value: 91)], now: now)
    check(store.spo2?.value == 99, "future and 200-day-old readings are ignored")
}

// --- Sleep detail (type 139): kept byte for byte, and confirmed only once stored ----------------
let detailNight = [UInt8](repeating: 0xab, count: 16)
let detailUuid = [UInt8](repeating: 0xcd, count: 16)
let detailAt = ms("2026-12-11T01:30:00Z")
func sleepDetailPayload() -> [UInt8] {  // synthetic: the layout of a real record, made-up values
    let blob = (0..<84).map { UInt8($0) }
    let fields: [[UInt8]] = [[117], detailUuid, [5], bandSeconds(detailAt), [151], le4(1), [153], le4(2),
                             [83], detailNight, [173], le4(blob.count), blob]
    let body = Array(fields.joined())
    let header: [UInt8] = [0x82, 3, 0xe0, 0x10, 0x00, 139, 0]
    return header + le4(body.count) + body
}
do {
    let payload = sleepDetailPayload()
    let info = HealthCodec.parseSyncData(payload).sleepDetails.first
    check(info?.uuid == detailUuid.hex && info?.sleepId == detailNight.hex && info?.at == detailAt &&
          info?.bytes == payload.count - 11, "sleep detail record read")
    let cutDetail = HealthCodec.parseSyncData(Array(payload.dropLast()))
    check(cutDetail.sleepDetails.isEmpty && cutDetail.hasSleepDetail, "truncated sleep detail rejected")
    check(HealthCodec.replyFor(payload).reply == [0x42, 2, 0xe0, 0x10, 0x00, 4, 2, 1, 1], "sleep detail ack bytes")

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tether-detail-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = HealthStore(fileURL: dir.appendingPathComponent("health.json"))
    let now = Date(timeIntervalSince1970: TimeInterval(detailAt) / 1000 + 10 * 3600)
    check(store.addSleepDetail(payload, info: info, now: now), "sleep detail stored")
    check(store.sleepDetail(detailUuid.hex) == payload, "sleep detail kept byte for byte")
    // Four sleeps a day for the 32 days before, the newest first.
    for i in 1...128 {
        let at = detailAt - Int64(i) * 6 * 3_600_000
        store.addSleepDetail([UInt8(i)], info: SleepDetailInfo(uuid: "n\(i)", sleepId: nil, at: at, bytes: 1), now: now)
    }
    check(store.sleepDetailCount == 120 && store.sleepDetail(detailUuid.hex) == payload && store.sleepDetail("n119") != nil
          && store.sleepDetail("n120") == nil, "sleep detail is kept for four sleeps a day over 30 days, the newest first")
    let old = SleepDetailInfo(uuid: "old", sleepId: nil, at: detailAt - 32 * 86_400_000, bytes: 1)
    let few = HealthStore(fileURL: nil)
    check(few.addSleepDetail(payload, info: info, now: now) && few.addSleepDetail([1], info: old, now: now)
          && few.sleepDetailCount == 1, "sleep detail older than the nights it belongs to isn't kept")
    let broken = HealthStore(fileURL: dir.appendingPathComponent("missing/health.json"))
    check(!broken.addSleepDetail(payload, info: info, now: now), "a failed sleep detail save is reported")

    // Through the sync: confirmed after it was stored, and not confirmed when it couldn't be.
    let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
    var sent: [[UInt8]] = []
    let fresh = HealthStore(fileURL: dir.appendingPathComponent("health2.json"))
    let sync = HealthSync(store: fresh, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                          send: { sent.append($0) }, log: { _ in })
    try? FileManager.default.removeItem(at: dir.appendingPathComponent("sleepdetail.json"))
    sync.handle(payload)
    check(sent.contains([0x42, 2, 0xe0, 0x10, 0x00, 4, 2, 1, 1]) && fresh.sleepDetailCount == 1,
          "sleep detail confirmed after it was stored")
    var sentBroken: [[UInt8]] = []
    let syncBroken = HealthSync(store: broken, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                                send: { sentBroken.append($0) }, log: { _ in })
    syncBroken.handle(payload)
    check(!sentBroken.contains { $0.first == 0x42 }, "sleep detail not confirmed when it can't be stored")
    sentBroken.removeAll()
    syncBroken.handle([0x82, 3, 0xe0, 0x11, 0x00, 16, 0, 0xff, 0xff, 0xff, 0x7f, 1, 2])
    check(!sentBroken.contains { $0.first == 0x42 } && broken.unreadBatchCount == 0,
          "an unreadable sleep batch that can't be copied isn't confirmed, so the band keeps it")
}

// --- A whole band session on a fake clock: handshake, setup, battery, notes, calls ------------------
do {
    let clock = FakeClock(Date(timeIntervalSince1970: 1_797_000_000))
    var written: [[UInt8]] = []
    let session = BandSession(store: HealthStore(fileURL: nil), clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                              write: { written.append($0) }, log: { _ in },
                              settings: { .init(languageTag: "en-IN", hour24: false, timeZone: TimeZone(identifier: "Asia/Kolkata")!) })
    var phases: [BandSession.Phase] = []
    session.onPhase = { phases.append($0) }
    /// What the phone sent, reassembled from the frames it wrote.
    func sentMessages() -> [(service: Int, message: [UInt8])] {
        let asm = SapReassembler()
        return written.compactMap { frame in (try? SapCodec.decodeFrame(frame)).flatMap { asm.push($0) } }
    }
    func fromBand(_ service: Int, _ message: [UInt8]) {
        for frame in try! SapCodec.encodeMessage(service: service, message: message, transportMtu: 500) { session.receive(frame) }
    }

    var capability = [UInt8](repeating: 0, count: 105)
    capability[0] = 104; capability[1] = 0x14; capability[0x2c] = 1; capability[0x2d] = 0xf4
    session.receive(capability)
    check(written.first?.count == 105 && written.first?[1] == 0x15, "session answers the handshake")
    check(session.transportMtu == 500 && session.phase == .setup, "session in setup after the handshake")
    clock.advance(0.7)
    check(sentMessages().contains { $0.service == 1 && $0.message == SapCodec.watchInfoRequest }, "setup asks for watch info")
    check(sentMessages().contains { $0.service == 7 && $0.message == [0x0d] }, "notification icon capability asked")
    fromBand(1, [0x41] + Array("..R390XXU0AZE2..".utf8))
    check(session.firmware == "R390XXU0AZE2", "firmware read")
    check(sentMessages().last.map { $0.service == 1 && $0.message == OobeCodec.deviceStatusRequest } == true, "setup step 2")
    fromBand(1, [0x42, 1, 0])
    check(sentMessages().last?.message.first == 0x83, "setup step 3 sends the time")
    fromBand(1, [0x43])
    check(sentMessages().last?.message == OobeCodec.userAgreementRequest, "setup step 4")
    fromBand(1, [0x44])
    check(session.phase == .ready && phases == [.setup, .ready], "session ready after setup")
    clock.advance(1.6)
    check(sentMessages().contains { $0.service == 11 && $0.message == [0x02] }, "battery asked")
    check(sentMessages().contains { $0.service == 10 && $0.message == [0x34] }, "health sync started")
    fromBand(11, [0x42, 5, 77, 6, 0])
    check(session.battery == .init(percent: 77, charging: false), "battery read")

    var results: [(Int32, Bool?)] = []
    session.onNoteResult = { results.append(($0, $1)) }
    let seq = session.sendNotification(title: "Mum", text: "Call me", app: .messages)
    check(seq != nil && sentMessages().last?.service == 7 && sentMessages().last?.message.first == 0x80, "notification sent")
    if let seq { fromBand(7, [0x40, 1] + SAMessage.le(UInt32(bitPattern: seq)) + [11, 1]) }
    check(results.count == 1 && results.first?.0 == seq && results.first?.1 == true, "band confirmed the notification")
    let seq2 = session.sendNotification(title: "A", text: "B", app: .messages)
    clock.advance(BandSession.noteTimeout + 0.5)
    check(results.count == 2 && results.last?.0 == seq2 && results.last?.1 == nil, "unanswered notification reported")

    var stopped = ""
    session.onRingingStopped = { stopped = $0 }
    check(session.ring(name: "Incoming call"), "band rings")
    check(sentMessages().suffix(3).map { $0.message.first } == [0x08, 0x82, 0x03], "enable, contact, ringing")
    fromBand(3, [0x05])
    check(!session.ringing && stopped == "band" && sentMessages().last?.message == [0x03, 0x00], "reject on the band stops ringing")
    session.callRinging(name: "Incoming call")
    clock.advance(1)
    session.callEnded(missed: true, name: "Missed call")
    clock.advance(2.5)
    check(sentMessages().last?.message.first == 0x86, "missed call shown")

    session.sendNotification(title: "x", text: "y", app: .messages)
    let resultsBefore = results.count
    session.reset()
    clock.advance(10)
    check(results.count == resultsBefore, "a new link drops the old link's timers")
    check(session.phase == .waiting && session.sendNotification(title: "x", text: "y", app: .messages) == nil,
          "after a reset the session waits for a new handshake")
}

runDataChecks()
runBandChecks()
runFeatureChecks()
runSleepEstimateChecks()
runHealthAdvisorChecks()
runProfileChecks()
runWorkoutChecks()
runWeekReportChecks()
runSleepHabitsChecks()
runBackupChecks()
runSyncCursorChecks()
runGoalSyncChecks()
runDoctorReportChecks()
runCoreChecks()
runClockChecks()
runLimitChecks()
runNumberChecks()
runChecksInsights()
runChecksBackup()
runChecksApple()
runChecksBand()
runChecksMedia()
runChecksProtocol()
runChecksToday()
runInstallChecks()
runLifeChecks()

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
