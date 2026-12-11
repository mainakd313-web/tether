// End-to-end: drives the real Band (js/band.js) against the demo band (js/mock-band.js)
// through handshake, setup, health sync, notes, find my band and watch faces.
// Run with: node tests/demo.test.mjs
import { Band, STATE } from "../js/band.js";
import { HealthStore, localDayKey } from "../js/store.js";
import { demoBluetooth } from "../js/mock-band.js";

let ok = 0, bad = 0;
const check = (cond, name) => (cond ? ok++ : (bad++, console.log("FAIL", name)));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (fn, ms = 8000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (fn()) return true; await sleep(20); } return false; };

const mem = new Map();
const storage = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) };
const store = new HealthStore(storage);
const band = new Band({ bluetooth: demoBluetooth, store });
const events = [];
for (const t of ["state", "info", "health", "healthstatus", "find", "note", "faces", "facechanged", "livehr"]) {
  band.addEventListener(t, (e) => events.push({ t, d: e.detail }));
}

await band.connect();
check(await until(() => band.state === STATE.READY), "reaches ready, state=" + band.state);
check(band.info.firmware === "R390XXU0AZA3", "firmware read during setup");
check(await until(() => band.info.battery && band.info.battery.percent === 82), "battery reported");

check(await until(() => events.some((e) => e.t === "healthstatus" && /^Up to date/.test(e.d.text)), 15000), "health sync completes");
const statuses = events.filter((e) => e.t === "healthstatus").map((e) => e.d.text);
check(statuses.filter((s) => /^Up to date/.test(s)).length === 1, "one sync on connect: " + statuses.join(" | "));
check(band.logLines.filter((l) => /TX HEALTH 03e0/.test(l)).length === 1, "health data requested once on connect");
const today = store.daySummary(localDayKey(Date.now()));
check(Object.keys(store.data.bins).length > 100, "step bins stored: " + Object.keys(store.data.bins).length);
check(store.recentDays(Date.now(), 7).filter((d) => d.hasData).length >= 6, "a week of steps");
check(store.data.heartRate && store.data.heartRate.value >= 60, "heart rate stored");
check(store.data.spo2 && store.data.spo2.value >= 90, "SpO2 stored");
check(store.data.stress && store.data.stress.value > 0, "stress stored");
const sl = store.latestSleep();
const hour = new Date().getHours() + new Date().getMinutes() / 60;
if (hour > 7) check(sl && sl.minutes > 300 && sl.stages && sl.stages.deep > 0, "sleep with stages: " + JSON.stringify(sl));
check(store.data.lastSync && Date.now() - store.data.lastSync < 30000, "marked synced");
const acks = band.logLines.filter((l) => /TX HEALTH 4202e0/.test(l)).length;
const batches = band.logLines.filter((l) => /RX HEALTH (8203e0|3f0a)/.test(l)).length;
check(acks >= 5 && acks === batches, `every batch acknowledged (${acks} acks / ${batches} batches)`);
check(band.logLines.some((l) => /TX HEALTH 3e09/.test(l)), "chunked batches acknowledged with 3E 09");

// a second sync must not double count (the demo band resends the same records)
const before = today.steps;
band.syncHealth();
check(await until(() => events.filter((e) => e.t === "healthstatus" && /^Up to date/.test(e.d.text)).length >= 2, 15000), "second sync completes");
check(store.daySummary(localDayKey(Date.now())).steps === before, "re-sent records not double counted");

// note
band.sendNote("Reminder", "Take the keys");
check(await until(() => events.some((e) => e.t === "note" && e.d.accepted === true)), "note accepted by band");

// find my band
check(band.findBand(), "find starts");
check(band.logLines.some((l) => /TX CALL 0301/.test(l)), "ringing state sent");
band.stopFind();
check(band.logLines.some((l) => /TX CALL 0300/.test(l)) && !band.ringing, "ringing stopped");

// watch faces
band.loadFaces();
check(await until(() => events.some((e) => e.t === "faces")), "faces listed");
const list = events.filter((e) => e.t === "faces").pop().d.faces;
check(list.length === 3 && list.filter((f) => f.current).length === 1, "three faces, one current");
const target = list.find((f) => !f.current);
band.selectFace(target);
check(await until(() => events.some((e) => e.t === "facechanged")), "face change confirmed");
check(await until(() => { const l = events.filter((e) => e.t === "faces").pop().d.faces; return l.find((f) => f.current).wireId === target.wireId; }), "new face is current after reload");

// live heart rate
check(await band.startLiveHeartRate(), "live heart rate starts");
check(await until(() => events.some((e) => e.t === "livehr" && e.d.bpm > 40), 3000), "live heart rate values arrive");
await band.stopLiveHeartRate();

// disconnect + reconnect without the picker
band.disconnect();
check(band.state === STATE.DISCONNECTED, "disconnected");
await band.reconnect();
check(await until(() => band.state === STATE.READY), "reconnects without picker");
await sleep(200);
check(band.state === STATE.READY, "late disconnect event does not end the new session");

// the band drops the link on its own (out of range): the page must notice
const dev = demoBluetooth.device;
dev.gatt.connected = false;
dev.band.stop();
dev.dispatchEvent(new Event("gattserverdisconnected"));
check(band.state === STATE.DISCONNECTED && !band.ready, "band-side disconnect reported");
await band.reconnect();
check(await until(() => band.state === STATE.READY), "reconnects after band-side drop");
band.disconnect();

console.log(`${ok} passed, ${bad} failed`);
process.exit(bad ? 1 : 0);
