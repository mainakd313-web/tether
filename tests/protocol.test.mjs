// Run with: npm test   (or: node tests/protocol.test.mjs)
// Vectors come from real AZA3 bands via GokulArumugam/Fit3Bridge, yuriyurin/Fit3-App and
// Vinizera-ai/samsung-app-for-ios.
import * as S from "../js/protocol/sap.js";
import * as M from "../js/protocol/messages.js";
import * as H from "../js/protocol/health.js";
import { HealthStore, localDayKey } from "../js/store.js";
import { Band } from "../js/band.js";

let ok = 0, bad = 0;
const check = (cond, name) => (cond ? ok++ : (bad++, console.log("FAIL", name)));
const eq = (a, b) => S.hex(a) === S.hex(b);
const bytes = (s) => S.fromHex(s);

// --- SAP transport ----------------------------------------------------------
const wi = S.encodeMessage(1, M.watchInfoRequest, 500)[0];
check(S.hex(wi) === "000dc5c10040010101040200000005000e60ea", "watchInfo live vector " + S.hex(wi));
const d = S.decodeFrame(wi);
check(d.service === 1 && eq(d.payload, M.watchInfoRequest), "decode watchInfo");
check(S.crc16([..."123456789"].map((c) => c.charCodeAt(0))) === 0xbb3d, "CRC-16/ARC check value");

const cap = new Array(105).fill(0); cap[0] = 104; cap[1] = 0x14; cap[0x2c] = 1; cap[0x2d] = 0xf4;
check(S.isCapabilityRequest(cap) && S.negotiatedTransportMtu(cap) === 500, "capability request");
check(S.capabilityResponse(cap)[1] === 0x15 && S.capabilityResponse(cap).length === 105, "capability response");

for (const mtu of [120, 180, 300, 500]) {
  const msg = Array.from({ length: 900 }, (_, i) => i & 0xff);
  const frames = S.encodeMessage(7, msg, mtu);
  const r = new S.Reassembler(); let out = null;
  for (const f of frames) out = r.push(S.decodeFrame(f)) || out;
  check(frames.every((f) => f.length <= mtu) && out && out.service === 7 && eq(out.message, msg), "fragments mtu " + mtu);
}
{ // MTU 500 with the 180-byte frame cap used on iPhone
  const msg = Array.from({ length: 700 }, (_, i) => (i * 7) & 0xff);
  const frames = S.encodeMessage(10, msg, 500, 180);
  const r = new S.Reassembler(); let out = null;
  for (const f of frames) out = r.push(S.decodeFrame(f)) || out;
  check(frames.length > 1 && frames.every((f) => f.length <= 180) && out && eq(out.message, msg), "fragments with frame cap");
}
{ // out-of-order fragment is dropped, not glued together
  const frames = S.encodeMessage(7, Array.from({ length: 400 }, (_, i) => i & 0xff), 500, 180);
  const r = new S.Reassembler();
  r.push(S.decodeFrame(frames[0]));
  check(r.push(S.decodeFrame(frames[2])) === null && r.service === null, "out-of-order fragment resets");
}

// --- Setup, battery, notifications -------------------------------------------
const init = M.initSettingsRequest(new Date(1_700_000_000_000), 3 * 3600, 57);
check(S.hex(init) === "830139000200030a313730303030303030300400302a0501", "init settings vector " + S.hex(init));
const n = M.newNotification({ sequence: 42, title: "Hi", text: "Body", appName: "Fit3", packageName: "io.test", whenMillis: 1234, appId: 20 });
check(S.hex(n) === "800a0001012a0000000602323002d20400000000000003024869040400426f64790e04466974330f0110001207696f2e74657374", "notification vector");
check(M.parseBattery([0x42, 5, 58, 6, 0]).percent === 58 && M.parseBattery([0x41, 5, 58, 6, 0]) === null, "battery");
check(M.parseBattery([0x42, 5, 80, 6, 1]).charging === true, "battery charging");
check(M.parseNotificationAck([0x40, 1, 42, 0, 0, 0, 11, 1]).sequence === 42, "notification ack");
check(M.findSoftwareVersion([..."xxR390XXU0AZA3\0"].map((c) => c.charCodeAt(0))) === "R390XXU0AZA3", "firmware version");
check(M.bandLanguageId("en-IN") === 13 && M.bandLanguageId("en-US") === 100 && M.bandLanguageId("hi-IN") === 24, "language en/hi");
check(M.bandLanguageId("pt-BR") === 82 && M.bandLanguageId("ar-AE") === 0 && M.bandLanguageId("zz") === 13, "language pt/ar/fallback");
check(M.bandLanguageId("zh-Hans-CN") === 96, "language zh prefix");

// --- Watch faces ----------------------------------------------------------------
const entry = "18080450050130060e77665f6e616d652d303030383000080209000a020b010c00";
const inst = M.parseInstalledFaces(bytes("c10301" + entry));
check(inst && inst.length === 1 && inst[0].id === 80 && inst[0].sampler === 2 && inst[0].current, "installed faces");
const all = M.parseAllFacesInfo(bytes("c00050010a02010301" + entry));
check(all && all.maximum === 10 && all.currentId === 80 && all.faces.length === 1, "all faces info");
check(M.parseInstalledFaces(bytes("c10302180204160800")) === null, "missing face entry rejected");
check(S.hex(M.setCurrentFaceRequest(22, 3)) === "0304161d03", "set face");
const sel = M.parseFaceSelection(bytes("4304161d03"));
check(sel && sel.id === 22 && sel.sampler === 3 && sel.confirmedChange, "set face response");

// --- Calls (used for "Find my band") --------------------------------------------
const sacall = [..."com.samsung.android.providers.sacall.SACallHandlerService"].map((c) => c.charCodeAt(0));
const cp = M.callContactPacket({ name: "Mom", number: "+91 98765 43210", whenMillis: 1234 });
const cpExpected = [0x82, 7, 0, 1, 7, 1, 0, 0, 0, 5, sacall.length, ...sacall, 6, 0xd2, 4, 0, 0, 0, 0, 0, 0,
  4, 3, ...[..."Mom"].map((c) => c.charCodeAt(0)), 3, 15, ...[..."+91 98765 43210"].map((c) => c.charCodeAt(0)), 9, 0];
check(S.hex(cp) === S.hex(cpExpected), "call contact packet");
check(S.hex(M.callStatePacket(M.CallState.RINGING)) === "0301" && S.hex(M.callEnableNotification(true)) === "0801", "ringing");
check(M.parseCallFromBand([0x05]).action === "reject" && M.parseCallFromBand([0x01]).action === "silence", "band call buttons");

// --- Health handshake -------------------------------------------------------------
{
  const r = H.replyFor([0xa2, 0x02, 0xe0, 0x17, 0x27, 0xe1, 0x2d, 0x01]);
  check(r.event === "gm_capability" && r.reply[0] === 0xe2 && r.reply[1] === 6, "GM capability from real band");
  check(S.hex(r.reply.slice(-6)) === "e01727e12d01", "GM reply echoes seq + proto");
  check(S.hex(r.reply) === "e206d002d100d23be76a00d3c0295c00e01727e12d01", "GM reply bytes " + S.hex(r.reply));
}
{
  const r = H.replyFor([0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 0x01, 0xa1, 0x04, 0x33, 0xa3, 0x11]);
  check(r.event === "wearable_capability" && r.reply[0] === 0xe0 && r.reply[1] === 13, "wearable capability header");
  check(S.hex(r.reply.slice(2, 5)) === "e03a27", "wearable capability echoes seq");
  check(r.reply.length > 500 && S.encodeMessage(10, r.reply, 500, 180).length > 1, "capability needs fragmentation");
  check(S.encodeMessage(10, r.reply, 500, 180).length <= 16, "capability fits 16 fragments");
  check(H.capabilityStrings.every((s) => new TextEncoder().encode(s).length <= 255), "capability strings fit 1-byte length");
}
check(eq(H.hostCapabilityRequest, [0x34]), "host capability probe");
for (const seq of [0, 255, 256, 65535]) {
  const lo = seq & 0xff, hi = seq >> 8;
  check(eq(H.replyFor([0x82, 1, 0xe0, lo, hi]).reply, [0x42, 2, 0xe0, lo, hi, 4, 2, 1, 1]), "sync ack seq " + seq);
  check(eq(H.replyFor([3, 0xe0, lo, hi]).reply, [0x43, 0xe0, lo, hi, 4, 2, 1, 1]), "request-data ack seq " + seq);
}
check(H.replyFor([0x82]).reply === null && H.replyFor([0x03]).reply === null, "truncated messages get no ack");
check(eq(H.replyFor([0x01]).reply, [0x41]) && eq(H.replyFor([0x04]).reply, [0x44]), "check status / wearable msg");
{
  const now = (H.EPOCH_1990 + 1_234_567) * 1000;
  const req = H.requestData(10001, now);
  check(req.length === 31, "request data is 31 bytes");
  check(S.hex(req.slice(0, 14)) === S.hex([3, 0xe0, 0x11, 0x27, 5, 25, 1, 0, 2, 0, 0, 3, 4, 51]), "request data prefix");
  check((req[25] | (req[26] << 8) | (req[27] << 16) | (req[28] << 24)) === 1_234_567, "request data end time");
  check(H.sequenceOf(req) === 10001, "request data sequence");
  check(H.isRequestDataSuccess([0x43, 0xe0, 0x11, 0x27, 4, 2, 1, 1], 10001), "request data success");
}

// --- Health records ----------------------------------------------------------------
const CAPTURED_STEPS = bytes(
  "82 03 E0 19 27 07 01 " +
  "05 30 8F 19 45 01 F4 8E 19 45 02 30 8F 19 45 03 80 C8 A4 00 " +
  "10 08 00 00 00 11 E0 16 F2 40 12 67 67 EB 3E 13 F2 19 E0 3E " +
  "14 00 00 00 00 15 08 00 00 00 16 C8 1B 00 00 17 03 00 " +
  "05 E4 8F 19 45 01 A8 8F 19 45 02 E4 8F 19 45 03 80 C8 A4 00 " +
  "10 15 00 00 00 11 E0 A6 67 41 12 C3 02 EE 3F 13 13 50 A4 3F " +
  "14 00 00 00 00 15 15 00 00 00 16 E0 38 00 00 17 03 00");
{
  const bins = H.parseStepBins(CAPTURED_STEPS);
  check(bins && bins.map((b) => b.count).join() === "8,21", "captured step bins");
  check(bins.reduce((a, b) => a + b.walk, 0) === 29, "captured walk steps");
  check(Math.abs(bins[0].distance - 7.565) < 0.01, "captured distance " + bins[0].distance);
  check(eq(H.replyFor(CAPTURED_STEPS).reply, [0x42, 2, 0xe0, 0x19, 0x27, 4, 2, 1, 1]), "captured batch ack");
}
const BETA15_STEPS = bytes(
  "82 03 E0 33 27 07 01 05 30 8F 19 45 01 F4 8E 19 45 02 30 8F 19 45 03 80 " +
  "CB A4 00 10 0B 00 00 00 11 50 16 F2 40 12 57 67 E8 3E 13 F2 19 E0 3E 14 " +
  "00 00 00 00 15 0B 00 00 00 16 58 1B 00 00 17 03 01 05 E4 8F 19 45 01 A8 " +
  "8F 19 45 02 E4 8F 19 45 03 80 CB A4 00 10 15 00 00 00 11 E0 A6 67 41 12 " +
  "C3 62 5E 3F 13 13 50 44 3F 14 00 00 00 00 15 15 00 00 00 16 B0 36 00 00 " +
  "17 03 01 05 24 9B 19 45 01 E8 9A 19 45 02 24 9B 19 45 03 80 CB A4 00 10 " +
  "0B 00 00 00 11 0F 0D 07 41 12 23 A6 01 3F 13 CA 60 C7 3E 14 00 00 00 00 " +
  "15 0B 00 00 00 16 58 1B 00 00 17 03 00 05 D4 9F 19 45 01 98 9F 19 45 02 " +
  "D4 9F 19 45 03 80 CB A4 00 10 18 00 00 00 11 45 9A 88 41 12 76 23 83 3F " +
  "13 6B 4E 64 3F 14 00 00 00 00 15 18 00 00 00 16 80 3E 00 00 17 03 05 19 " +
  "01 19 02 4C 27 03 05 03 04 66 A8 19 45 05 DB A8 19 45 06 DB A8 19 45 07 00");
{
  const bins = H.parseStepBins(BETA15_STEPS);
  check(bins && bins.map((b) => b.count).join() === "11,21,11,24", "beta15 trace across midnight");
  const moscowDay = (ms) => new Date(ms + 3 * 3600_000).toISOString().slice(0, 10);
  const steps27 = bins.filter((b) => moscowDay(b.start) === "2026-09-27").reduce((a, b) => a + b.count, 0);
  check(steps27 === 35, "steps for 2026-09-27 Moscow = " + steps27);
}
{ // two 3F chunks carrying 118 steps, plus trailing bytes that look like a summary
  const le4 = (v) => [v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff];
  const f32 = (v) => { const b = new Uint8Array(4); new DataView(b.buffer).setFloat32(0, v, true); return [...b]; };
  const times = ["2026-09-27T21:53:00Z", "2026-09-27T21:54:00Z", "2026-09-27T21:55:00Z", "2026-09-27T22:32:00Z"];
  const payload = [0x82, 3, 0xe0, 0x6d, 0x28, 7];
  [23, 39, 30, 26].forEach((steps, i) => {
    const t = Date.parse(times[i]) / 1000 - H.EPOCH_1990;
    payload.push(i === 3 ? 0 : 1);
    for (const [fid, v] of [[5, t], [1, t], [2, t], [3, 0], [16, steps]]) payload.push(fid, ...le4(v));
    payload.push(17, ...f32(steps * 0.6));
    for (const [fid, v] of [[18, 0], [19, 0], [20, 0], [21, steps], [22, 60000]]) payload.push(fid, ...le4(v));
    payload.push(23, 3);
  });
  payload.push(0x93, 0x12, 0x68, 0x31, 0, 0);
  const rx = new H.LargeDataReceiver();
  const chunk = (flag, nr, body) => [0x3f, 0x08 | flag, nr, 0, 0, 0, ...body];
  const a = rx.accept(chunk(0, 0, payload.slice(0, 90)));
  check(a && a.payload === null && a.reply === null, "first chunk buffered");
  const b = rx.accept(chunk(2, 1, payload.slice(90)));
  check(b && eq(b.payload, payload) && eq(b.reply, [0x3e, 0x09, 2, 0, 0, 0]), "large data reassembled + acked");
  check(H.parseStepBins(b.payload).reduce((s, x) => s + x.count, 0) === 118, "118 steps from chunks");
  check(eq(H.replyFor(b.payload).reply, [0x42, 2, 0xe0, 0x6d, 0x28, 4, 2, 1, 1]), "chunked batch inner ack");
  const rx2 = new H.LargeDataReceiver();
  rx2.accept([0x3f, 0x08, 0, 0, 0, 0, 1, 2]);
  check(eq(rx2.accept([0x3f, 0x0a, 2, 0, 0, 0, 3]).reply, [0x3e, 0x08, 2, 0, 0, 0]), "missing chunk refused");
  check(rx2.accept([0x42, 1]) === null, "non-chunk ignored by receiver");
}
{ // vitals
  const le4 = (v) => [v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff];
  const ts = (ms) => le4(Math.floor(ms / 1000) - H.EPOCH_1990);
  const vital = (type, ...fields) => { const rec = fields.flat(); return [0x82, 3, 0xe0, 1, 0, type, 0, ...le4(rec.length), ...rec, 5, 0]; };
  const now = Date.parse("2026-09-27T08:00:00Z");
  const hr = H.parseVitals(vital(10, [1, ...ts(now - 120000)], [2, ...ts(now - 60000)], [32, 75], [33, 60], [34, 90]))[0];
  check(hr.value === 75 && hr.min === 60 && hr.max === 90 && hr.at === now - 60000, "heart rate record");
  const stress = H.parseVitals(vital(19, [1, ...ts(now)], [96, 42], [102, 20], [103, 70]))[0];
  const spo2 = H.parseVitals(vital(112, [1, ...ts(now)], [169, 97], [170, 78]))[0];
  check(stress.value === 42 && stress.min === 20 && spo2.value === 97, "stress + SpO2 records");
  const end = now - 60000;
  const sl = H.parseVitals(vital(16, [1, ...ts(end - 440 * 60000)], [2, ...ts(end)], [83, 82]))[0];
  check((sl.end - sl.start) / 60000 === 440 && sl.score === 82, "sleep episode + score");
  const badPkt = vital(112, [1, ...ts(now)], [169, 98]); badPkt[7] = 0x7f;
  check(H.parseVitals(badPkt) === null, "malformed length rejected");
  const unknown = vital(10, [1, ...ts(now)], [99, 1]);
  check(H.parseVitals(unknown) === null, "unknown field rejected");
  const s0 = Date.parse("2026-10-02T23:00:00Z"), s1 = Date.parse("2026-10-03T07:00:00Z");
  const stagePkt = [0x82, 3, 0xe0, 1, 0, 17, 0, 1, ...ts(s0), 2, ...ts(s1), 3, ...le4(0), 5, ...ts(s1),
    82, ...le4(H.SLEEP_STAGE.DEEP), 85, ...new Array(16).fill(1), 151, ...le4(1), 153, ...le4(1)];
  const stage = H.parseSleepStages(stagePkt)[0];
  check(stage.start === s0 && stage.end === s1 && stage.kind === H.SLEEP_STAGE.DEEP && stage.sleepId === "01".repeat(16), "sleep stage record");
  check(H.parseSleepStages(stagePkt.slice(0, -1)) === null, "truncated stage rejected");
}

// --- Store: merging, de-duplication, day totals -----------------------------------------
{
  const mem = new Map();
  const storage = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) };
  const store = new HealthStore(storage);
  const bins = H.parseStepBins(CAPTURED_STEPS);
  const now = bins[1].start + 3600_000;
  store.addStepBins(bins, now);
  store.addStepBins(bins, now); // replayed batch must not double count
  const day = localDayKey(bins[0].start);
  check(store.daySummary(day).steps === 29, "store de-duplicates replayed bins: " + store.daySummary(day).steps);
  const again = new HealthStore(storage);
  check(again.daySummary(day).steps === 29, "store persists to storage");
  store.addVitals([{ type: 10, start: now - 60000, end: now - 30000, at: now - 30000, value: 72, min: 60, max: 95 }], now);
  check(store.data.heartRate.value === 72, "store keeps latest heart rate");
  store.addVitals([{ type: 10, start: now - 99999999, end: now - 99999999, at: now - 99999999, value: 140 }], now);
  check(store.data.heartRate.value === 72, "store keeps the newer heart rate over an older one");
  store.addVitals([{ type: 10, at: now - 1000, value: 300 }], now);
  check(store.data.heartRate.value === 72, "store ignores impossible heart rate");
}

// --- Store: readings measured by hand weeks ago, sleep detail, nights brought over -------------
{
  const mem = new Map();
  const storage = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) };
  const store = new HealthStore(storage);
  const now = Date.parse("2026-12-11T15:00:00Z"), day = 86_400_000;
  store.addVitals([{ type: 19, at: now - 20 * day, value: 17 }, { type: 112, at: now - 20 * day, value: 98 }], now);
  check(store.data.stress && store.data.stress.value === 17, "stress measured 20 days ago is shown");
  check(store.data.spo2 && store.data.spo2.value === 98, "blood oxygen measured 20 days ago is shown");
  store.addVitals([{ type: 19, at: now - 25 * day, value: 60 }], now);
  check(store.data.stress.value === 17, "an older stress reading doesn't replace a newer one");
  store.addVitals([{ type: 19, at: now + 3600_000, value: 80 }, { type: 112, at: now - 200 * day, value: 91 }], now);
  check(store.data.stress.value === 17 && store.data.spo2.value === 98, "future and very old readings ignored");

  // Sleep detail (type 139): made-up record in the layout a real Fit3 uses.
  const le4 = (v) => [v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff];
  const ts = (ms) => le4(Math.floor(ms / 1000) - H.EPOCH_1990);
  const nightId = new Array(16).fill(0x31), detailId = new Array(16).fill(0x32);
  const minutes = new Array(42 * 3).fill(0).map((_, i) => i & 0xff);
  const rec = [117, ...detailId, 5, ...ts(now - 8 * 3600_000), 151, ...le4(100000), 153, ...le4(100000),
    83, ...nightId, 173, ...le4(minutes.length), ...minutes];
  const detail = [0x82, 3, 0xe0, 7, 0, 139, 0, ...le4(rec.length), ...rec, 5, 25, 1, 25, 2, 0x4c, 0x27];
  const info = H.parseSleepDetail(detail);
  check(info && info.length === 1 && info[0].sleepId === "31".repeat(16) && info[0].uuid === "32".repeat(16) &&
    info[0].at === now - 8 * 3600_000, "sleep detail record");
  check(H.parseSleepDetail(detail.slice(0, 40)) === null, "truncated sleep detail rejected");
  check(H.replyFor(detail).reply !== null, "sleep detail is a batch the band wants confirmed");
  check(store.addSleepDetail(detail, info[0], now) === true, "sleep detail stored");
  const kept = store.sleepDetails()["32".repeat(16)];
  check(kept && Buffer.from(kept.data, "base64").equals(Buffer.from(detail)), "sleep detail kept byte for byte");
  for (let i = 0; i < 40; i++) store.addSleepDetail(detail, { uuid: "n" + i, at: now - i * day }, now);
  check(Object.keys(store.sleepDetails()).length === 30, "sleep detail keeps the latest 30 nights");
  const full = new HealthStore({ getItem: () => null, setItem: () => { throw new Error("quota"); }, removeItem: () => {} });
  check(full.addSleepDetail(detail, info[0], now) === false, "full storage reported, so the batch isn't confirmed");

  // Nights brought over from another copy of Tether.
  const n1 = { start: now - 20 * 3600_000, end: now - 13 * 3600_000 };
  const n2 = { start: now - 44 * 3600_000, end: now - 37 * 3600_000 };
  check(store.importSleep([n1, n2], now) === 2 && store.data.episodes.length === 2, "two nights brought over");
  check(store.importSleep([n1, { start: n1.start + 60_000, end: n1.end }], now) === 0, "same or overlapping night not added twice");
  check(store.importSleep([{ start: now - 60 * day, end: now - 60 * day + 7 * 3600_000 }, { start: 5, end: 1 }], now) === 0,
    "old or broken nights not added");
  check(store.latestSleep().minutes === 420, "night brought over shows as last night: " + store.latestSleep().minutes);
}

// --- Band: sleep detail is saved before the band is told it can delete it ----------------------
{
  const mem = new Map();
  const okStorage = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) };
  const run = (storage) => {
    const store = new HealthStore(storage);
    const band = new Band({ bluetooth: {}, store });
    const sent = [];
    band.mtu = 500;
    band.writeWithResponse = true;
    band.writeChar = { properties: { write: true }, writeValueWithResponse: async (b) => { sent.push(S.hex(Array.from(b))); } };
    const le4 = (v) => [v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff];
    const rec = [117, ...new Array(16).fill(0x32), 83, ...new Array(16).fill(0x31), 173, ...le4(3), 1, 2, 3];
    band.onHealth([0x82, 3, 0xe0, 9, 0, 139, 0, ...le4(rec.length), ...rec]);
    band.clearTimers();
    return { store, acked: sent.some((h) => h.includes("4202e00900")) };
  };
  const good = run(okStorage);
  check(good.acked && Object.keys(good.store.sleepDetails()).length === 1, "sleep detail saved, then confirmed");
  const bad = run({ getItem: () => null, setItem: () => { throw new Error("quota"); }, removeItem: () => {} });
  check(!bad.acked, "sleep detail not confirmed when it couldn't be saved");
}

console.log(`${ok} passed, ${bad} failed`);
process.exit(bad ? 1 : 0);
