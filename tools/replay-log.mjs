// Replays a captured band log (.debug/band-log.txt, written by the local server) through the
// page's own code at the recorded timing, then reports what would be saved and what the page
// would send back to the band. Used to check a fix against real band traffic.
// usage: node tools/replay-log.mjs [log file] [session number, default: last]
import { readFileSync } from "node:fs";
import { Band } from "../js/band.js";
import { HealthStore, localDayKey } from "../js/store.js";
import { hex } from "../js/protocol/sap.js";

const file = process.argv[2] || new URL("../.debug/band-log.txt", import.meta.url);
const sessions = readFileSync(file, "utf8").split("=== page opened").slice(1);
const pick = process.argv[3] ? Number(process.argv[3]) - 1 : sessions.length - 1;
const lines = (sessions[pick] || "").split("\n");
const toMs = (t) => { const [h, m, s] = t.split(":"); return (Number(h) * 3600 + Number(m) * 60) * 1000 + Number(s) * 1000; };
const frames = [];
for (const line of lines) {
  const m = /^(\d\d:\d\d:\d\d\.\d{3})  rx \d+ ([0-9a-f]+)$/.exec(line.trim());
  if (m) frames.push({ at: toMs(m[1]), bytes: m[2].match(/../g).map((b) => parseInt(b, 16)) });
}
if (!frames.length) { console.log(`No raw frames in session ${pick + 1} of ${sessions.length}.`); process.exit(1); }
console.log(`Session ${pick + 1} of ${sessions.length}: ${frames.length} frames from the band over ${((frames.at(-1).at - frames[0].at) / 1000).toFixed(1)} s`);

const mem = new Map();
const store = new HealthStore({ getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) });
const band = new Band({ bluetooth: {}, store });
const sent = [];
band.writeChar = { properties: { write: true }, writeValueWithResponse: async (b) => { sent.push(hex(Array.from(b))); } };
band.writeWithResponse = true;
const statuses = [];
band.addEventListener("healthstatus", (e) => { if (statuses.at(-1) !== e.detail.text) statuses.push(e.detail.text); });

// Recorded timing, except that quiet gaps longer than a second are cut to one second.
const MAX_GAP = 1000;
let prev = frames[0].at;
for (const f of frames) {
  const wait = Math.min(f.at - prev, MAX_GAP);
  prev = f.at;
  if (wait > 0) await new Promise((r) => setTimeout(r, wait));
  band.onFrame(f.bytes);
}
await new Promise((r) => setTimeout(r, 4000));

const interesting = /HEALTH transfer|saved|kept|could not|health sync|handler error|dropped|undecodable|refused/;
console.log("\nPage log:");
for (const l of band.logLines) if (interesting.test(l)) console.log("  " + l.slice(0, 200));
console.log("\nSync status shown: " + statuses.map((s) => `"${s}"`).join(" → "));

console.log("\nConfirmations sent to the band:");
for (const h of sent) {
  const i = h.indexOf("3e09"), j = h.indexOf("4202e0"), k = h.indexOf("3e08");
  if (i >= 0) console.log("  transfer received: " + h.slice(i, i + 12));
  if (k >= 0) console.log("  transfer REFUSED: " + h.slice(k, k + 12));
  if (j >= 0) console.log("  batch saved: " + h.slice(j, j + 18));
}

const d = store.data;
const bins = Object.keys(d.bins).map(Number).sort((a, b) => a - b);
console.log(`\nStored: ${bins.length} step minutes in the 14-day window, ${Object.keys(d.days).length} older days as totals`);
const now = Date.now();
const days = store.recentDays(now, 7);
for (const day of days) console.log(`  ${day.day}  ${day.hasData ? day.steps + " steps" : "no data"}`);
const today = store.daySummary(localDayKey(now));
console.log(`Today: ${today.steps} steps, ${Math.round(today.distance)} m, ${Math.round(today.calories)} kcal`);
console.log("Heart rate:", d.heartRate ? JSON.stringify(d.heartRate) : "none");
console.log("SpO2:", d.spo2 ? JSON.stringify(d.spo2) : "none", " Stress:", d.stress ? JSON.stringify(d.stress) : "none");
console.log("Sleep:", JSON.stringify(store.latestSleep()));
const fmt = (ms) => new Date(ms).toISOString().slice(0, 16).replace("T", " ") + " UTC";
console.log(`Nights: ${d.episodes.length}`);
for (const e of d.episodes) console.log(`  ${fmt(e.start)} to ${fmt(e.end)}  (${Math.round((e.end - e.start) / 60000)} min)`);
const details = store.sleepDetails();
console.log(`Sleep detail kept: ${Object.keys(details).length} nights, ` +
  `${Object.values(details).filter((x) => d.episodes.some((e) => e.id === x.sleepId)).length} matched to a night`);
band.clearTimers();
process.exit(0);
