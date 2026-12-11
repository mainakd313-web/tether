// Tether: page wiring. Renders saved data, drives the Band and keeps the band drawing live.

import { Band, STATE } from "./band.js";
import { HealthStore, localDayKey } from "./store.js";

const $ = (id) => document.getElementById(id);
const params = new URLSearchParams(location.search);
const demo = params.has("demo");

// --- environment ---------------------------------------------------------------
const ua = navigator.userAgent;
const isIOS = /iPhone|iPad|iPod/.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);

let bluetooth = navigator.bluetooth || null;
if (demo) {
  const { demoBluetooth } = await import("./mock-band.js");
  bluetooth = demoBluetooth;
}

function memoryStorage() {
  const m = new Map();
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) };
}
function safeLocalStorage() {
  try { localStorage.setItem("tether.probe", "1"); localStorage.removeItem("tether.probe"); return localStorage; }
  catch { return memoryStorage(); }
}
const storage = demo ? memoryStorage() : safeLocalStorage();
const store = new HealthStore(storage);
const band = new Band({ bluetooth, store });

// --- formatting ------------------------------------------------------------------
const nf = new Intl.NumberFormat();
const nf1 = new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 });
const timeFmt = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });
const dateFmt = new Intl.DateTimeFormat(undefined, { weekday: "short", day: "numeric" });
const weekdayLong = new Intl.DateTimeFormat(undefined, { weekday: "long" });
const weekdayNarrow = new Intl.DateTimeFormat(undefined, { weekday: "narrow" });
const rtf = typeof Intl.RelativeTimeFormat === "function" ? new Intl.RelativeTimeFormat(undefined, { numeric: "auto" }) : null;

function ago(ms) {
  const diff = Math.round((ms - Date.now()) / 1000);
  const abs = Math.abs(diff);
  if (!rtf) return timeFmt.format(ms);
  if (abs < 45) return "just now";
  if (abs < 3600) return rtf.format(Math.round(diff / 60), "minute");
  if (abs < 86400) return rtf.format(Math.round(diff / 3600), "hour");
  return rtf.format(Math.round(diff / 86400), "day");
}
const shortDate = new Intl.DateTimeFormat(undefined, { day: "numeric", month: "short" });
/** "3 hours ago" for the last week, then the date: "on 21 Nov". */
function when(ms) {
  return Date.now() - ms < 7 * 86_400_000 ? ago(ms) : `on ${shortDate.format(ms)}`;
}
function minutesText(min) {
  const h = Math.floor(min / 60), m = min % 60;
  return h ? `${h} h ${m} min` : `${m} min`;
}
function distanceText(m) {
  if (m >= 1000) return `${nf1.format(m / 1000)} km`;
  return `${nf.format(Math.round(m))} m`;
}
const dayFromKey = (key) => { const [y, mo, d] = key.split("-").map(Number); return new Date(y, mo - 1, d, 12); };
// The band's clock face: 24-hour digits without am/pm read like the band itself.
function bandClock(date) {
  const h24 = !new Intl.DateTimeFormat(undefined, { hour: "numeric" }).resolvedOptions().hour12;
  const h = h24 ? date.getHours() : (date.getHours() % 12 || 12);
  return `${h24 ? String(h).padStart(2, "0") : h}:${String(date.getMinutes()).padStart(2, "0")}`;
}

// --- settings ----------------------------------------------------------------------
const GOAL_KEY = "tether.goal";
let goal = Number(storage.getItem(GOAL_KEY)) || 6000;

// --- toast ---------------------------------------------------------------------------
let toastTimer;
function toast(text) {
  const t = $("toast");
  t.textContent = text;
  t.dataset.show = "true";
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.dataset.show = "false"; }, 2800);
}

// --- band drawing ------------------------------------------------------------------------
let liveHr = null;
function renderBandScreen() {
  const now = new Date();
  $("bTime").textContent = bandClock(now);
  $("bDate").textContent = dateFmt.format(now);
  const today = store.daySummary(localDayKey(now.getTime()));
  $("bSteps").textContent = nf.format(today.steps);
  const pct = Math.min(100, Math.round((today.steps / goal) * 100));
  $("bRing").setAttribute("stroke-dasharray", `${pct} 100`);
  const hr = liveHr && Date.now() - liveHr.at < 8000 ? liveHr.bpm : store.data.heartRate && store.data.heartRate.value;
  $("bHr").textContent = hr || "--";
  $("band").dataset.live = String(!!(liveHr && Date.now() - liveHr.at < 8000));
}

// --- data panels -----------------------------------------------------------------------------
function renderToday() {
  const today = store.daySummary(localDayKey(Date.now()));
  $("stepsVal").textContent = nf.format(today.steps);
  $("goalVal").textContent = nf.format(goal);
  $("goalFill").style.width = `${Math.min(100, (today.steps / goal) * 100)}%`;
  $("distVal").textContent = today.hasData ? distanceText(today.distance) : "--";
  $("calVal").textContent = today.hasData ? `${nf.format(Math.round(today.calories))} kcal` : "--";
  $("activeVal").textContent = today.hasData ? minutesText(today.activeMinutes) : "--";
}

function renderSyncFoot(text) {
  if (text) { $("syncStatus").textContent = text; return; }
  const last = store.data.lastSync;
  if (last) $("syncStatus").textContent = `Last synced ${ago(last)}.`;
  else $("syncStatus").textContent = band.ready ? "Not synced yet. Tap Sync." : "Connect your band to get today's data.";
}

function renderHeart() {
  const live = liveHr && Date.now() - liveHr.at < 8000;
  const hr = store.data.heartRate;
  if (live) {
    $("hrVal").textContent = liveHr.bpm;
    $("hrSub").textContent = "Live from the band";
  } else if (hr) {
    $("hrVal").textContent = hr.value;
    const range = hr.min && hr.max ? `Range ${hr.min}–${hr.max} bpm. ` : "";
    $("hrSub").textContent = `${range}Measured ${when(hr.at)}.`;
  } else {
    $("hrVal").textContent = "--";
    $("hrSub").textContent = band.ready ? "No heart rate from the band yet." : "Heart rate shows after the first sync.";
  }
}

const STAGES = [
  ["deep", "Deep", "s-deep"], ["light", "Light", "s-light"], ["rem", "REM", "s-rem"], ["awake", "Awake", "s-awake"],
];
function renderSleep() {
  const s = store.latestSleep();
  const bar = $("stageBar"), legend = $("stageLegend");
  if (!s) {
    $("sleepHeading").textContent = "Sleep";
    $("sleepVal").textContent = "--";
    $("sleepScore").hidden = true;
    bar.hidden = legend.hidden = true;
    $("sleepSub").textContent = "Wear the band to bed. Sleep shows here after the next sync.";
    return;
  }
  const todayKey = localDayKey(Date.now());
  $("sleepHeading").textContent = s.day === todayKey ? "Last night" : `Sleep, ${weekdayLong.format(dayFromKey(s.day))}`;
  $("sleepVal").textContent = minutesText(s.minutes);
  $("sleepScore").hidden = s.score == null;
  $("sleepScore").textContent = s.score != null ? `Score ${s.score}` : "";
  $("sleepSub").textContent = `${timeFmt.format(s.start)} to ${timeFmt.format(s.end)}`;
  if (s.stages) {
    const total = STAGES.reduce((a, [k]) => a + s.stages[k], 0) || 1;
    bar.replaceChildren(...STAGES.filter(([k]) => s.stages[k] > 0).map(([k, , cls]) => {
      const seg = document.createElement("span");
      seg.className = cls;
      seg.style.flex = `${s.stages[k] / total} 1 0`;
      return seg;
    }));
    legend.replaceChildren(...STAGES.map(([k, label, cls]) => {
      const li = document.createElement("li");
      li.innerHTML = `<i class="${cls}"></i>${label}<b>${minutesText(s.stages[k])}</b>`;
      return li;
    }));
    bar.setAttribute("role", "img");
    bar.setAttribute("aria-label", STAGES.map(([k, label]) => `${label} ${minutesText(s.stages[k])}`).join(", "));
    bar.hidden = legend.hidden = false;
  } else {
    bar.hidden = legend.hidden = true;
  }
}

// The band records stress and blood oxygen when they're measured on it, so a reading can be old.
function renderVitals() {
  const o = store.data.spo2, st = store.data.stress;
  const stale = (r) => Date.now() - r.at > 2 * 86_400_000 ? " Measure on the band for a new one." : "";
  const none = "Measure it on the band. It shows here after the next sync.";
  $("spo2Val").textContent = o ? o.value : "--";
  $("spo2Sub").textContent = o ? `Measured ${when(o.at)}.${stale(o)}` : none;
  $("stressVal").textContent = st ? st.value : "--";
  $("stressSub").textContent = st
    ? `${st.value < 30 ? "Low" : st.value < 60 ? "Medium" : "High"}, measured ${when(st.at)}.${stale(st)}` : none;
}

function renderWeek() {
  const days = store.recentDays(Date.now(), 7);
  const max = Math.max(goal, ...days.map((d) => d.steps), 1) * 1.08;
  const week = $("week");
  week.style.setProperty("--goal", ((goal / max) * 100).toFixed(1));
  const todayKey = localDayKey(Date.now());
  week.replaceChildren(...days.map((d) => {
    const li = document.createElement("li");
    const date = dayFromKey(d.day);
    li.dataset.today = String(d.day === todayKey);
    li.dataset.met = String(d.steps >= goal);
    li.style.setProperty("--h", `${((d.steps / max) * 100).toFixed(1)}%`);
    li.innerHTML = `<span class="bar"></span><span class="day" aria-hidden="true">${weekdayNarrow.format(date)}</span>` +
      `<span class="sr-only">${weekdayLong.format(date)}: ${nf.format(d.steps)} steps</span>`;
    return li;
  }));
  const withData = days.filter((d) => d.hasData);
  $("weekAvg").textContent = withData.length ? `Average ${nf.format(Math.round(withData.reduce((a, d) => a + d.steps, 0) / withData.length))}` : "";
}

function renderData() {
  renderBandScreen();
  renderToday();
  renderHeart();
  renderSleep();
  renderVitals();
  renderWeek();
  renderSyncFoot();
}

// --- connection state -------------------------------------------------------------------------
const STATUS = {
  [STATE.IDLE]: ["Not connected", "off"],
  [STATE.CHOOSING]: ["Choosing band", "busy"],
  [STATE.CONNECTING]: ["Connecting", "busy"],
  [STATE.HANDSHAKE]: ["Connecting", "busy"],
  [STATE.SETUP]: ["Setting up", "busy"],
  [STATE.READY]: ["Connected", "on"],
  [STATE.DISCONNECTED]: ["Disconnected", "off"],
  [STATE.ERROR]: ["Not connected", "error"],
};

function renderState({ state, message }) {
  const [label, tone] = STATUS[state] || STATUS[STATE.IDLE];
  $("statusText").textContent = label;
  $("status").dataset.tone = tone;
  const msg = $("stateMsg");
  msg.textContent = state === STATE.READY ? "" : message || "";
  msg.dataset.tone = state === STATE.ERROR ? "error" : "";

  const busy = tone === "busy";
  const screen = state === STATE.READY ? "on" : busy ? "waking" : "off";
  $("band").dataset.screen = screen;
  $("screenNote").textContent = busy ? "Connecting" : "Not connected";

  const connect = $("connectBtn");
  connect.hidden = state === STATE.READY;
  connect.disabled = busy;
  connect.textContent = busy ? "Connecting…"
    : (state === STATE.DISCONNECTED || state === STATE.ERROR) && band.device ? "Reconnect"
    : state === STATE.ERROR ? "Try again" : "Connect your band";
  $("chooseOtherBtn").hidden = !((state === STATE.DISCONNECTED || state === STATE.ERROR) && band.device);
  $("disconnectBtn").hidden = state !== STATE.READY;

  const ready = state === STATE.READY;
  for (const id of ["syncBtn", "liveBtn", "findBtn", "timeBtn", "noteBtn", "facesBtn"]) $(id).disabled = !ready;
  $("bandFoot").textContent = ready ? `Connected to ${band.info.name || "your band"}.` : "Connect your band to use these.";
  if (!ready) {
    liveHr = null;
    $("liveBtn").setAttribute("aria-pressed", "false");
    setFindUi(false);
  }
  $("bandMeta").hidden = !(band.info.battery || band.info.firmware) || state !== STATE.READY;
  renderSyncFoot();
  renderBandScreen();
}

function renderInfo(info) {
  if (info.battery) $("batteryVal").textContent = `${info.battery.percent}%${info.battery.charging ? ", charging" : ""}`;
  if (info.firmware) $("firmwareVal").textContent = info.firmware;
  $("bandMeta").hidden = !(info.battery || info.firmware) || band.state !== STATE.READY;
}

// --- gate: browsers without Bluetooth ----------------------------------------------------------
function showGate() {
  $("primaryActions").hidden = true;
  $("gate").hidden = false;
  if (!window.isSecureContext) {
    $("gateTitle").textContent = "Open the secure link";
    $("gateText").textContent = "Bluetooth only works on a secure page. Open this page from its https:// address.";
    $("gateSteps").hidden = true;
    $("getBluefy").hidden = true;
  } else if (!isIOS) {
    $("gateTitle").textContent = "Use Chrome or Edge";
    $("gateText").textContent = "This browser can't use Bluetooth. Open the page in Chrome or Edge on a computer, or in Bluefy on iPhone.";
    $("gateSteps").hidden = true;
    $("getBluefy").hidden = true;
  }
  $("statusText").textContent = "Bluetooth unavailable";
}

// --- events from the band ----------------------------------------------------------------------------
band.addEventListener("state", (e) => renderState(e.detail));
band.addEventListener("info", (e) => renderInfo(e.detail));
band.addEventListener("health", () => renderData());
band.addEventListener("healthstatus", (e) => {
  const { text, busy } = e.detail;
  $("syncBtn").dataset.busy = String(!!busy);
  $("syncBtn").textContent = busy ? "Syncing…" : "Sync";
  if (busy) renderSyncFoot(text);
  else { renderData(); if (!/^Up to date/.test(text)) renderSyncFoot(text); }
});
band.addEventListener("livehr", (e) => { liveHr = e.detail; renderBandScreen(); renderHeart(); });
band.addEventListener("find", (e) => {
  setFindUi(e.detail.ringing);
  if (!e.detail.ringing && e.detail.reason === "band") toast("Stopped on the band");
});
band.addEventListener("note", (e) => {
  if (e.detail.accepted === true) toast("Note shown on your band");
  else if (e.detail.accepted === false) toast("The band turned the note down");
  else toast("The band didn't confirm the note");
});
band.addEventListener("faces", (e) => renderFaces(e.detail));
band.addEventListener("facechanged", () => toast("Watch face changed"));
band.addEventListener("log", (e) => {
  if ($("diagnostics").open) appendLog(e.detail);
});

// Diagnostics relay: sends the band log to the computer serving this page, so a problem can be read
// there. Always on for localhost. Through the public link only with the owner's key, which sits in the
// link after "#relay=": the part after # is never sent to any server, only this header is.
const relayMatch = location.hash.match(/relay=([A-Za-z0-9_-]{20,})/);
const relayKey = relayMatch ? relayMatch[1] : null;
if (!demo && (relayKey || /^(localhost|127\.0\.0\.1)$/.test(location.hostname))) {
  const pending = [`=== page opened ${new Date().toString()}`, ua];
  const headers = relayKey ? { "X-Relay-Key": relayKey } : {};
  const flush = () => {
    if (!pending.length) return;
    const body = pending.splice(0).join("\n") + "\n";
    fetch("/__log", { method: "POST", body, headers, keepalive: body.length < 60000 }).catch(() => {});
  };
  band.tracing = true;
  band.addEventListener("log", (e) => pending.push(e.detail));
  band.addEventListener("trace", (e) => pending.push(e.detail));
  setInterval(flush, 1000);
  addEventListener("pagehide", flush);
}
// The owner's link can point the Tether iPhone app's log here too: the link opens the app with this
// address and key, which it keeps until a tether://relay?off link.
if (relayKey) {
  const appLink = document.createElement("a");
  appLink.className = "btn-small";
  appLink.href = `tether://relay?to=${encodeURIComponent(`${location.origin}/__log`)}&key=${relayKey}`;
  appLink.textContent = "Send the iPhone app's log here too";
  document.querySelector("#diagnostics .log-actions")?.append(appLink);
}

function setFindUi(ringing) {
  $("findBtn").dataset.active = String(ringing);
  $("findName").textContent = ringing ? "Ringing… tap to stop" : "Find my band";
  $("findDesc").textContent = ringing ? "Press the band's button to stop it there" : "Rings the band for 30 seconds";
}

// --- actions -------------------------------------------------------------------------------------------
$("connectBtn").addEventListener("click", () => {
  if ((band.state === STATE.DISCONNECTED || band.state === STATE.ERROR) && band.device) band.reconnect();
  else band.connect();
});
$("chooseOtherBtn").addEventListener("click", () => band.connect());
$("disconnectBtn").addEventListener("click", () => band.disconnect());
$("syncBtn").addEventListener("click", () => band.syncHealth());

$("liveBtn").addEventListener("click", async () => {
  const btn = $("liveBtn");
  if (btn.getAttribute("aria-pressed") === "true") {
    await band.stopLiveHeartRate();
    liveHr = null;
    btn.setAttribute("aria-pressed", "false");
    renderHeart(); renderBandScreen();
    return;
  }
  btn.disabled = true;
  const ok = await band.startLiveHeartRate();
  btn.disabled = !band.ready;
  btn.setAttribute("aria-pressed", String(ok));
  if (ok) { $("hrSub").textContent = "Waiting for the band…"; }
  else toast("This band doesn't share live heart rate");
});

$("findBtn").addEventListener("click", () => { if (band.ringing) band.stopFind(); else band.findBand(); });
$("timeBtn").addEventListener("click", () => { if (band.syncTime()) toast("Time and language synced"); });

$("noteBtn").addEventListener("click", () => $("noteDialog").showModal());
$("noteDialog").addEventListener("close", () => {
  const d = $("noteDialog");
  if (d.returnValue !== "send") return;
  const title = $("noteHeading").value.trim() || "Note";
  const text = $("noteText").value.trim();
  if (!text) return;
  if (band.sendNote(title, text)) { toast("Sending to your band…"); $("noteText").value = ""; }
});

$("facesBtn").addEventListener("click", () => {
  $("faceList").replaceChildren();
  $("facesSub").textContent = "Loading the faces on your band…";
  $("facesDialog").showModal();
  band.loadFaces();
});
function renderFaces({ faces, maximum }) {
  $("facesSub").textContent = faces.length
    ? `${faces.length} ${faces.length === 1 ? "face" : "faces"} on the band${maximum ? `, room for ${maximum}` : ""}. Tap one to use it.`
    : "No faces reported by the band.";
  $("faceList").replaceChildren(...faces.map((f, i) => {
    const li = document.createElement("li");
    const b = document.createElement("button");
    b.type = "button";
    b.setAttribute("aria-pressed", String(f.current));
    const name = f.name && !f.name.startsWith("wf_name-") ? f.name : `Face ${i + 1}`;
    b.innerHTML = `<span></span>${f.current ? '<span class="face-state">In use</span>' : ""}`;
    b.firstChild.textContent = name;
    b.disabled = f.wireId < 1 || f.wireId > 255;
    b.addEventListener("click", () => { if (!f.current && band.selectFace(f)) $("facesSub").textContent = "Switching…"; });
    li.appendChild(b);
    return li;
  }));
}

$("goalBtn").addEventListener("click", () => { $("goalInput").value = goal; $("goalDialog").showModal(); });
$("goalDialog").addEventListener("close", () => {
  if ($("goalDialog").returnValue !== "save") return;
  const v = Math.round(Number($("goalInput").value) / 100) * 100;
  if (v >= 1000 && v <= 50000) { goal = v; storage.setItem(GOAL_KEY, String(v)); renderData(); toast(`Goal set to ${nf.format(v)} steps`); }
});

$("clearBtn").addEventListener("click", () => {
  if (!confirm("Delete all steps, heart rate and sleep saved on this device? The band won't send old data again.")) return;
  store.clear();
  renderData();
  toast("Saved data deleted");
});

$("copyLinkBtn").addEventListener("click", async () => {
  // Hands this same page over to Bluefy, with everything after # (a diagnostics key or nights to
  // import), so it works there exactly as it would have here.
  const url = location.href;
  try { await navigator.clipboard.writeText(url); toast("Link copied. Paste it in Bluefy."); }
  catch { prompt("Copy this link:", url); }
});

function appendLog(line) {
  const log = $("log");
  log.textContent = line + "\n" + log.textContent.slice(0, 60_000);
}
$("diagnostics").addEventListener("toggle", () => {
  if ($("diagnostics").open) $("log").textContent = band.logLines.slice().reverse().join("\n");
});
$("copyLogBtn").addEventListener("click", async () => {
  const text = `Tether log\n${navigator.userAgent}\n\n` + band.logLines.join("\n");
  try { await navigator.clipboard.writeText(text); toast("Log copied"); }
  catch { toast("Couldn't copy. Select the log text instead."); }
});

// --- nights brought over from another copy of Tether --------------------------------------------------
// The band sends each night once, to whichever copy syncs first. A link ending in
// #sleep=<base64url: byte 1, then start and end as u32 LE Unix seconds per night> adds them here.
function readSleepImport(hash) {
  const m = /(?:^#|&)sleep=([A-Za-z0-9_-]+)/.exec(hash);
  if (!m) return null;
  try {
    const b = Uint8Array.from(atob(m[1].replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
    if (b[0] !== 1 || b.length < 9 || (b.length - 1) % 8) return null;
    const dv = new DataView(b.buffer);
    const nights = [];
    for (let o = 1; o < b.length; o += 8) nights.push({ start: dv.getUint32(o, true) * 1000, end: dv.getUint32(o + 4, true) * 1000 });
    return nights;
  } catch { return null; }
}
const importNights = bluetooth && !demo ? readSleepImport(location.hash) : null;
if (importNights) {
  const rest = location.hash.slice(1).split("&").filter((p) => p && !p.startsWith("sleep="));
  history.replaceState(null, "", location.pathname + location.search + (rest.length ? "#" + rest.join("&") : ""));
  const added = store.importSleep(importNights, Date.now());
  setTimeout(() => toast(added ? `Added ${added} ${added === 1 ? "night" : "nights"} of sleep` : "Those nights are already here"), 400);
}

// --- start --------------------------------------------------------------------------------------------
if (demo) $("demoBanner").hidden = false;
renderState({ state: STATE.IDLE, message: "" });
if (!bluetooth) showGate();
renderData();
setInterval(() => { renderBandScreen(); if (!band.health.syncing) renderSyncFoot(); }, 15_000);
document.addEventListener("visibilitychange", () => { if (!document.hidden) renderData(); });

// Expose for debugging from the browser console.
window.tether = { band, store };
