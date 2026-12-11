// Connection manager for one Galaxy Fit3 over Web Bluetooth (Bluefy on iPhone, Chrome/Edge
// on a computer). Emits events; the UI listens. Works the same with the demo band.

import * as S from "./protocol/sap.js";
import * as M from "./protocol/messages.js";
import * as H from "./protocol/health.js";

const MAX_FRAME = 180;            // keep frames small; verified with Bluefy on iPhone
const PACE_MS = 80;               // gap between writes when the band only allows write-without-response
const HANDSHAKE_TIMEOUT = 15_000;
const HEALTH_TIMEOUT = 30_000;
const FIND_RING_MS = 30_000;

export const STATE = {
  IDLE: "idle", CHOOSING: "choosing", CONNECTING: "connecting", HANDSHAKE: "handshake",
  SETUP: "setup", READY: "ready", DISCONNECTED: "disconnected", ERROR: "error",
};

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const DATA_NAMES = {
  [H.DATA.STEPS]: "steps", [H.DATA.HEART_RATE]: "heart rate", [H.DATA.SLEEP]: "sleep",
  [H.DATA.SLEEP_STAGE]: "sleep stage", [H.DATA.STRESS]: "stress", [H.DATA.SPO2]: "blood oxygen",
  [H.DATA.SLEEP_DETAIL]: "sleep detail",
};
const pad2 = (n) => String(n).padStart(2, "0");
const dayLabel = (ms) => { const d = new Date(ms); return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`; };

function describeError(e) {
  if (e == null) return "unknown error";
  if (typeof e !== "object") return String(e);
  return [e.name, e.message, e.code !== undefined ? "code " + e.code : null].filter(Boolean).join(" | ") || String(e);
}

export class Band extends EventTarget {
  constructor({ bluetooth, store }) {
    super();
    this.bluetooth = bluetooth;
    this.store = store;
    this.state = STATE.IDLE;
    this.device = null;
    this.info = { name: null, firmware: null, battery: null };
    this.logLines = [];
    this.seq = (Date.now() % 100000) + 1;
    this.healthSeq = (Date.now() % 50000) + 1;
    this.generation = 0;
    this.resetSession();
  }

  resetSession() {
    this.writeChar = null;
    this.writeWithResponse = true;
    this.mtu = 0;
    this.ready = false;
    this.setupStage = 0;
    this.queue = [];
    this.writing = false;
    this.asm = new S.Reassembler();
    this.large = new H.LargeDataReceiver();
    this.health = { ready: false, probePending: false, pendingSeq: null, pendingAt: 0, lastActivity: 0, requested: false,
      syncing: false, saved: { steps: 0, readings: 0, stages: 0, details: 0 }, unread: 0 };
    this.ringing = false;
    this.pendingNotes = new Map();
    this.hrChar = null;
    this.server = null;
    this.timers = new Set();
  }

  // --- events ----------------------------------------------------------------
  emit(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }
  trace(dir, bytes) { if (this.tracing) this.emit("trace", `${new Date().toISOString().slice(11, 23)}  ${dir} ${bytes.length} ${S.hex(bytes)}`); }
  setState(state, message = "") { this.state = state; this.emit("state", { state, message }); }
  log(line) {
    const stamped = new Date().toISOString().slice(11, 23) + "  " + line;
    this.logLines.push(stamped);
    if (this.logLines.length > 600) this.logLines.splice(0, this.logLines.length - 600);
    this.emit("log", stamped);
  }
  later(ms, fn) {
    const gen = this.generation;
    const t = setTimeout(() => { this.timers.delete(t); if (gen === this.generation) fn(); }, ms);
    this.timers.add(t);
    return t;
  }
  clearTimers() { for (const t of this.timers) clearTimeout(t); this.timers.clear(); }

  get supported() { return !!this.bluetooth; }

  // --- connecting ------------------------------------------------------------
  async connect() {
    if (!this.bluetooth) { this.setState(STATE.ERROR, "This browser can't use Bluetooth."); return; }
    this.log(`connect: ${navigator.userAgent}`);
    this.setState(STATE.CHOOSING, "Pick your Galaxy Fit3 from the list.");
    let device;
    try {
      device = await this.bluetooth.requestDevice({
        acceptAllDevices: true,
        optionalServices: [S.GATT.service, "heart_rate"],
      });
    } catch (e) {
      this.log("requestDevice: " + describeError(e));
      if (e && e.name === "NotFoundError") this.setState(STATE.IDLE, "No band chosen. Tap Connect to try again.");
      else if (e && e.name === "SecurityError") this.setState(STATE.ERROR, "Bluetooth needs a secure link. Open the page from its https:// address.");
      else this.setState(STATE.ERROR, "Couldn't open the Bluetooth list. " + describeError(e));
      return;
    }
    if (this.device && this.device !== device) this.detachDevice();
    this.device = device;
    this.info.name = device.name || "Galaxy Fit3";
    this.emit("info", this.info);
    if (!device.__tetherListening) {
      device.addEventListener("gattserverdisconnected", () => this.onDisconnected(device));
      device.__tetherListening = true;
    }
    await this.openSession();
  }

  /** Reconnect to the band chosen before, without the picker. */
  async reconnect() {
    if (!this.device) return this.connect();
    await this.openSession();
  }

  async openSession() {
    this.generation++;
    this.clearTimers();
    this.resetSession();
    const gen = this.generation;
    this.setState(STATE.CONNECTING, `Connecting to ${this.info.name}…`);
    try {
      const server = await this.retry("connect", () => this.device.gatt.connect());
      const svc = await this.retry("open band service", () => server.getPrimaryService(S.GATT.service));
      const notifyChar = await svc.getCharacteristic(S.GATT.notify);
      this.writeChar = await svc.getCharacteristic(S.GATT.write);
      this.writeWithResponse = !!this.writeChar.properties.write;
      this.log("write mode: " + (this.writeWithResponse ? "with response" : "without response"));
      notifyChar.addEventListener("characteristicvaluechanged", (e) => {
        if (gen !== this.generation) return;
        const v = e.target.value;
        this.onFrame(Array.from(new Uint8Array(v.buffer, v.byteOffset, v.byteLength)));
      });
      // The first subscription can trigger the iPhone pairing prompt; retry after the user accepts.
      await this.retry("subscribe", () => notifyChar.startNotifications(), 4);
      if (gen !== this.generation) return;
      this.server = server;
      this.setState(STATE.HANDSHAKE, "Waiting for the band to answer…");
      this.later(HANDSHAKE_TIMEOUT, () => {
        if (!this.mtu) this.setState(STATE.ERROR, "The band didn't answer. If it was set up with another phone, reset it from the band's own settings, then connect again.");
      });
    } catch (e) {
      if (gen !== this.generation) return;
      this.log("connect failed: " + describeError(e));
      // Seen on a real iPhone: after the band paired with another device, the iPhone's saved pairing
      // no longer works and every attempt fails at once until the iPhone forgets the band.
      this.setState(STATE.ERROR, /iPhone|iPad/.test(navigator.userAgent)
        ? "Couldn't connect. On your iPhone, open Settings, then Bluetooth. If Galaxy Fit3 is listed, tap the info button next to it and choose Forget This Device. Then wake the band's screen and try again."
        : "Couldn't connect. Keep the band close with its screen on, then try again.");
    }
  }

  async retry(name, fn, attempts = 3) {
    for (let i = 1; ; i++) {
      try {
        const r = await fn();
        this.log(`✓ ${name}`);
        return r;
      } catch (e) {
        this.log(`✗ ${name} (try ${i}): ${describeError(e)}`);
        if (this.tracing && typeof e !== "object" && !this.dumpedBrowserCode) {
          // Bluefy reports some failures as a bare number; its own page-side code shows what the number means.
          this.dumpedBrowserCode = true;
          try {
            const gatt = this.device && this.device.gatt;
            const cls = gatt && Object.getPrototypeOf(gatt) && Object.getPrototypeOf(gatt).constructor;
            this.log(`browser code (gatt.connect): ${String(gatt && gatt.connect).replace(/\s+/g, " ").slice(0, 3000)}`);
            this.log(`browser code (gatt class): ${String(cls).replace(/\s+/g, " ").slice(0, 6000)}`);
            this.log(`device id ${this.device.id}, gatt.connected ${gatt && gatt.connected}`);
          } catch (err) { this.log("browser code unavailable: " + describeError(err)); }
        }
        if (i >= attempts) throw e;
        await sleep(2000);
      }
    }
  }

  /** Streams heart rate from the band's standard Heart Rate service (0x180D). */
  async startLiveHeartRate() {
    if (!this.ready || !this.server || this.hrChar) return !!this.hrChar;
    const gen = this.generation;
    try {
      const svc = await this.server.getPrimaryService("heart_rate");
      const ch = await svc.getCharacteristic("heart_rate_measurement");
      if (!ch.__tetherListening) {
        ch.addEventListener("characteristicvaluechanged", (e) => {
          if (this.hrChar !== ch) return;
          const v = e.target.value;
          const flags = v.getUint8(0);
          const bpm = flags & 1 ? v.getUint16(1, true) : v.getUint8(1);
          if (bpm > 0) this.emit("livehr", { bpm, at: Date.now() });
        });
        ch.__tetherListening = true;
      }
      await ch.startNotifications();
      if (gen !== this.generation) return false;
      this.hrChar = ch;
      this.log("✓ live heart rate");
      return true;
    } catch (e) {
      this.log("live heart rate unavailable: " + describeError(e));
      return false;
    }
  }

  async stopLiveHeartRate() {
    const ch = this.hrChar;
    this.hrChar = null;
    if (ch) { try { await ch.stopNotifications(); } catch { /* ignore */ } }
  }

  disconnect() {
    this.generation++;
    this.clearTimers();
    this.closeGatt();
    this.resetSession();
    this.setState(STATE.DISCONNECTED, "Disconnected.");
  }

  detachDevice() { this.closeGatt(); }

  /** Closes the link ourselves. Its disconnect event arrives later and must not end a newer session. */
  closeGatt() {
    try {
      if (!this.device || !this.device.gatt.connected) return;
      this.closing = this.device;
      setTimeout(() => { if (this.closing) this.closing = null; }, 3000);
      this.device.gatt.disconnect();
    } catch { /* ignore */ }
  }

  onDisconnected(device) {
    if (this.closing === device) { this.closing = null; return; }
    if (device && device !== this.device) return;
    if (this.state === STATE.DISCONNECTED) return;
    this.generation++;
    this.clearTimers();
    const wasRinging = this.ringing;
    this.resetSession();
    if (wasRinging) this.emit("find", { ringing: false });
    this.log("== disconnected");
    this.setState(STATE.DISCONNECTED, "The band disconnected. Tap Reconnect.");
  }

  // --- writing ----------------------------------------------------------------
  async pump() {
    if (this.writing || !this.writeChar) return;
    this.writing = true;
    const gen = this.generation;
    try {
      while (this.queue.length && gen === this.generation) {
        const bytes = new Uint8Array(this.queue.shift());
        this.trace("tx", bytes);
        if (this.writeWithResponse) await this.writeChar.writeValueWithResponse(bytes);
        else { await this.writeChar.writeValueWithoutResponse(bytes); await sleep(PACE_MS); }
      }
    } catch (e) {
      this.log("write error: " + describeError(e));
    }
    this.writing = false;
  }

  send(service, msg) {
    if (!this.writeChar || !this.mtu) return false;
    const label = service === S.SERVICE.HEALTH ? H.describe(msg) : "";
    this.log(`TX ${S.SERVICE_NAMES[service] || service} ${S.hex(msg).slice(0, 120)}${msg.length > 60 ? "…" : ""}${label ? "  [" + label + "]" : ""}`);
    this.queue.push(...S.encodeMessage(service, msg, this.mtu, MAX_FRAME));
    this.pump();
    return true;
  }

  // --- receiving --------------------------------------------------------------
  onFrame(data) {
    this.trace("rx", data);
    if (S.isCapabilityRequest(data)) {
      this.mtu = S.negotiatedTransportMtu(data);
      this.log(`handshake: transport MTU ${this.mtu}`);
      this.queue.push(S.capabilityResponse(data));
      this.pump();
      this.setState(STATE.SETUP, "Setting up the band…");
      this.later(220, () => { this.setupStage = 1; this.send(S.SERVICE.OOBE, M.watchInfoRequest); });
      this.later(650, () => this.send(S.SERVICE.NOTIFICATIONS, M.iconCapabilityRequest));
      this.later(9000, () => { if (!this.ready) { this.log("setup stalled; continuing"); this.onReady(); } });
      return;
    }
    let fr;
    try { fr = S.decodeFrame(data); } catch (e) { this.log(`RX undecodable (${e.message}, ${data.length} bytes) ${S.hex(data).slice(0, 80)}`); return; }
    const m = this.asm.push(fr);
    if (this.asm.dropped) { this.log(`RX fragment dropped: ${this.asm.dropped}`); this.asm.dropped = null; }
    if (!m) return;
    const label = m.service === S.SERVICE.HEALTH ? H.describe(m.message) : "";
    this.log(`RX ${S.SERVICE_NAMES[m.service] || m.service} ${S.hex(m.message).slice(0, 120)}${m.message.length > 60 ? "…" : ""}${label ? "  [" + label + "]" : ""}`);
    try {
      this.onMessage(m.service, m.message);
    } catch (e) {
      this.log("handler error: " + describeError(e));
    }
  }

  onMessage(service, msg) {
    switch (service) {
      case S.SERVICE.OOBE: return this.onSetup(msg);
      case S.SERVICE.SETTINGS: {
        const b = M.parseBattery(msg);
        if (b) { this.info.battery = b; this.emit("info", this.info); }
        return;
      }
      case S.SERVICE.NOTIFICATIONS: {
        const ack = M.parseNotificationAck(msg);
        if (ack && this.pendingNotes.has(ack.sequence)) {
          this.pendingNotes.delete(ack.sequence);
          this.emit("note", { accepted: ack.accepted });
        }
        return;
      }
      case S.SERVICE.CALL: {
        const c = M.parseCallFromBand(msg);
        if (c && this.ringing && ["reject", "silence", "rejectWithMessage"].includes(c.action)) this.stopFind("band");
        return;
      }
      case S.SERVICE.FACE: return this.onFaces(msg);
      case S.SERVICE.HEALTH: return this.onHealth(msg);
      default: return;
    }
  }

  onSetup(msg) {
    const v = M.findSoftwareVersion(msg);
    if (v) { this.info.firmware = v; this.emit("info", this.info); }
    const id = M.oobeResponseId(msg);
    if (id === 1 && this.setupStage === 1) { this.setupStage = 2; this.send(S.SERVICE.OOBE, M.deviceStatusRequest); }
    else if (id === 2 && this.setupStage === 2) { this.setupStage = 3; this.send(S.SERVICE.OOBE, this.initSettings()); }
    else if (id === 3 && this.setupStage === 3) { this.setupStage = 4; this.send(S.SERVICE.OOBE, M.userAgreementRequest); }
    else if (id === 4 && this.setupStage === 4) { this.setupStage = 5; this.onReady(); }
  }

  onReady() {
    if (this.ready) return;
    this.ready = true;
    this.setState(STATE.READY, "Connected.");
    this.later(300, () => this.requestBattery());
    this.later(1200, () => this.syncHealth());
  }

  initSettings(now = new Date()) {
    const lang = M.bandLanguageId((navigator.languages && navigator.languages[0]) || navigator.language || "en");
    const hour24 = !new Intl.DateTimeFormat(undefined, { hour: "numeric" }).resolvedOptions().hour12;
    const offset = -now.getTimezoneOffset() * 60;
    return M.initSettingsRequest(now, offset, lang, hour24);
  }

  // --- health -----------------------------------------------------------------
  healthStatus(text, busy = false) { this.emit("healthstatus", { text, busy }); }

  syncHealth() {
    if (!this.ready) return;
    const h = this.health;
    if (h.syncing && Date.now() - h.lastActivity < 20_000) return;
    this.beginHealthSync("Asking the band for your data…");
    h.requested = false;
    if (h.ready) this.requestHealthData();
    else if (!h.probePending) { h.probePending = true; this.send(S.SERVICE.HEALTH, H.hostCapabilityRequest); }
  }

  /** A sync is running, asked for by us or started by the band itself (it pushes its backlog on connect). */
  beginHealthSync(text) {
    const h = this.health;
    if (!h.syncing) { h.syncing = true; h.saved = { steps: 0, readings: 0, stages: 0, details: 0 }; h.unread = 0; }
    this.healthStatus(text, true);
    this.healthActivity();
  }

  /** Gives up only after 30 s with nothing from the band: a month of backlog takes ~25 s to arrive. */
  healthActivity() {
    const h = this.health;
    h.lastActivity = Date.now();
    clearTimeout(h.timeout);
    h.timeout = this.later(HEALTH_TIMEOUT, () => {
      if (!h.syncing) return;
      h.syncing = false; h.probePending = false; h.pendingSeq = null;
      this.log("health sync: band went quiet; " + this.savedSummary());
      this.healthStatus(this.savedCount() ? "Saved what the band sent. Tap Sync for the rest." : "The band didn't send its data. Tap Sync to try again.");
    });
  }

  requestHealthData() {
    const h = this.health;
    this.healthSeq = (this.healthSeq % 0xfffe) + 1;
    h.pendingSeq = this.healthSeq;
    h.pendingAt = Date.now();
    h.requested = true;
    this.send(S.SERVICE.HEALTH, H.requestData(h.pendingSeq, Date.now()));
  }

  savedCount() { const s = this.health.saved; return s ? s.steps + s.readings + s.stages + (s.details || 0) : 0; }
  savedSummary() {
    const s = this.health.saved || { steps: 0, readings: 0, stages: 0, details: 0 };
    return `saved ${s.steps} step minutes, ${s.readings} readings, ${s.stages} sleep stages, ${s.details || 0} nights of sleep detail` +
      (this.health.unread ? `; ${this.health.unread} batch(es) left on the band unread` : "");
  }

  onHealth(msg) {
    const h = this.health;
    const large = this.large.accept(msg);
    if (large && !large.payload) {
      if (large.reply) {
        this.log(`HEALTH transfer refused: ${S.hex(msg.slice(0, 6))}`);
        this.send(S.SERVICE.HEALTH, large.reply);
        return;
      }
      // Part of a long transfer: show progress and keep the sync open until it ends.
      this.beginHealthSync(`Receiving data… ${Math.max(1, Math.round(large.bytes / 1024))} KB`);
      this.scheduleHealthDone();
      return;
    }
    const payload = large ? large.payload : msg;
    if (large) this.log(`HEALTH transfer complete: ${large.chunks} chunks, ${payload.length} bytes`);
    const r = H.replyFor(payload);
    const now = Date.now();
    let reply = r.reply;

    // Store first, then acknowledge: the band deletes a batch once it is acknowledged.
    if (r.event === "sync_data") {
      if (!h.syncing) this.beginHealthSync("Receiving data…");
      this.healthActivity();
      const type = payload[5];
      let changed = false, read = false;
      const bins = H.parseStepBins(payload);
      if (bins) {
        read = true;
        this.store.addStepBins(bins, now); changed = true;
        h.saved.steps += bins.length;
        this.log(`saved ${bins.length} step minutes, ${dayLabel(bins[0].start)} to ${dayLabel(bins[bins.length - 1].start)}`);
      }
      const vitals = H.parseVitals(payload);
      if (vitals) {
        read = true;
        changed = this.store.addVitals(vitals, now) || changed;
        h.saved.readings += vitals.length;
        this.log(`saved ${vitals.length} ${DATA_NAMES[type] || "type " + type} records`);
      }
      const stages = H.parseSleepStages(payload);
      if (stages) {
        read = true;
        changed = this.store.addSleepStages(stages, now) || changed;
        h.saved.stages += stages.length;
        this.log(`saved ${stages.length} sleep stages`);
      }
      if (type === H.DATA.SLEEP_DETAIL) {
        // Sent once per night and gone from the band once confirmed: keep it as it came.
        const info = (H.parseSleepDetail(payload) || [])[0] || {};
        if (this.store.addSleepDetail(payload, info, now)) {
          read = true;
          h.saved.details++;
          this.log(`kept a night's sleep detail (${payload.length} bytes${info.sleepId ? ", night " + info.sleepId.slice(0, 12) : ""})`);
        }
      }
      if (!read && DATA_NAMES[type]) {
        // A kind of data we store but could not read: leave it on the band instead of losing it.
        h.unread++;
        reply = null;
        this.log(`could not read a ${DATA_NAMES[type]} batch (${payload.length} bytes); not confirmed, so the band keeps it`);
      }
      if (!this.large.next) {
        const n = this.savedCount();
        this.healthStatus(n ? `Receiving data… ${n.toLocaleString()} records saved` : "Receiving data…", true);
      }
      if (changed) this.emit("health");
      this.scheduleHealthDone();
    }
    if (large && large.reply && (reply || r.event !== "sync_data")) this.send(S.SERVICE.HEALTH, large.reply);
    if (reply) this.send(S.SERVICE.HEALTH, reply);

    if (r.event === "gm_capability") {
      // Like Fit3-App: probe only once setup is finished; onReady() starts a sync otherwise.
      this.later(650, () => { if (this.ready && !h.ready && !h.probePending) this.syncHealth(); });
    } else if (r.event === "wearable_capability") {
      h.ready = true;
      h.probePending = false;
      // One data request per sync, and none while a transfer is arriving: a second request
      // makes the band start its transfer again.
      this.later(250, () => { if (h.syncing && !h.requested && !this.large.next) this.requestHealthData(); });
    }
    if (h.pendingSeq && H.isRequestDataSuccess(payload, h.pendingSeq)) {
      h.pendingSeq = null;
      this.scheduleHealthDone(1500);
    }
  }

  scheduleHealthDone(ms = 2500) {
    const h = this.health;
    clearTimeout(h.doneTimer);
    h.doneTimer = this.later(ms, () => {
      if (h.pendingSeq && Date.now() - h.pendingAt < 8000) return this.scheduleHealthDone();
      if (this.large.next && Date.now() - h.lastActivity < 8000) return this.scheduleHealthDone();
      if (!h.syncing) return;
      h.syncing = false;
      clearTimeout(h.timeout);
      this.store.markSynced(Date.now());
      this.log("health sync done: " + this.savedSummary());
      this.emit("health");
      const n = this.savedCount();
      this.healthStatus(h.unread ? "Some data couldn't be read. It stays on the band." :
        n ? "Up to date." : "Up to date. No new data on the band.");
    });
  }

  // --- actions ----------------------------------------------------------------
  requestBattery() { this.send(S.SERVICE.SETTINGS, M.batteryRequest); }

  syncTime() { return this.send(S.SERVICE.OOBE, this.initSettings()); }

  sendNote(title, text) {
    const sequence = this.seq++;
    this.pendingNotes.set(sequence, Date.now());
    const sent = this.send(S.SERVICE.NOTIFICATIONS, M.newNotification({
      sequence, title, text, appName: "Tether", packageName: "app.tether.web",
      whenMillis: Date.now(), appId: 20,
    }));
    if (sent) this.later(6000, () => { if (this.pendingNotes.delete(sequence)) this.emit("note", { accepted: null }); });
    return sent;
  }

  findBand() {
    if (!this.ready || this.ringing) return false;
    this.ringing = true;
    this.send(S.SERVICE.CALL, M.callEnableNotification(true));
    this.send(S.SERVICE.CALL, M.callContactPacket({ name: "Find my band", number: "", whenMillis: Date.now() }));
    this.send(S.SERVICE.CALL, M.callStatePacket(M.CallState.RINGING));
    this.emit("find", { ringing: true });
    clearTimeout(this.findTimer);
    this.findTimer = this.later(FIND_RING_MS, () => this.stopFind("timeout"));
    return true;
  }

  stopFind(reason = "user") {
    if (!this.ringing) return;
    this.ringing = false;
    clearTimeout(this.findTimer);
    this.send(S.SERVICE.CALL, M.callStatePacket(M.CallState.IDLE));
    this.emit("find", { ringing: false, reason });
  }

  loadFaces() {
    this.send(S.SERVICE.FACE, M.allFacesInfoRequest);
    clearTimeout(this.faceTimer);
    this.faceTimer = this.later(3000, () => { if (!this.facesLoaded) this.send(S.SERVICE.FACE, M.installedFacesRequest); });
    this.facesLoaded = false;
  }

  selectFace(face) {
    try { return this.send(S.SERVICE.FACE, M.setCurrentFaceRequest(face.wireId, face.sampler)); } catch { return false; }
  }

  onFaces(msg) {
    const all = M.parseAllFacesInfo(msg);
    if (all) { this.facesLoaded = true; this.emit("faces", { faces: all.faces, maximum: all.maximum }); return; }
    const list = M.parseInstalledFaces(msg);
    if (list) { this.facesLoaded = true; this.emit("faces", { faces: list, maximum: null }); return; }
    const sel = M.parseFaceSelection(msg);
    if (sel && sel.confirmedChange) { this.emit("facechanged", sel); this.later(400, () => this.loadFaces()); }
  }
}
