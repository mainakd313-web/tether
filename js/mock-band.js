// Demo band: a simulated Galaxy Fit3 that speaks the same SAP protocol as the real one.
// Used when the page is opened with ?demo, so people can preview it without a band. It also
// exercises the full connection, setup and health exchange in band.js end to end.
// All numbers it sends are made up.

import * as S from "./protocol/sap.js";
import { EPOCH_1990, SLEEP_STAGE } from "./protocol/health.js";

const delay = (ms) => new Promise((r) => setTimeout(r, ms));
const le16 = (v) => [v & 0xff, (v >>> 8) & 0xff];
const le32 = (v) => [v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff];
const f32 = (v) => { const b = new Uint8Array(4); new DataView(b.buffer).setFloat32(0, v, true); return [...b]; };
const bt = (ms) => le32(Math.floor(ms / 1000) - EPOCH_1990);
const ascii = (s) => [...s].map((c) => c.charCodeAt(0) & 0x7f);
const MINUTE = 60_000, HOUR = 3_600_000, DAY = 86_400_000;

function rng(seed) { // mulberry32
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

class FakeCharacteristic extends EventTarget {
  constructor(uuid, properties, onWrite) {
    super();
    this.uuid = uuid;
    this.properties = properties;
    this.onWrite = onWrite;
    this.notifying = false;
    this.value = null;
  }
  async startNotifications() { this.notifying = true; await delay(60); this.onStart && this.onStart(); return this; }
  async stopNotifications() { this.notifying = false; return this; }
  async writeValueWithResponse(bytes) { await delay(6); this.onWrite && this.onWrite(Array.from(bytes)); }
  async writeValueWithoutResponse(bytes) { this.onWrite && this.onWrite(Array.from(bytes)); }
  push(bytes) {
    if (!this.notifying) return;
    this.value = new DataView(new Uint8Array(bytes).buffer);
    this.dispatchEvent(new Event("characteristicvaluechanged"));
  }
}

class FakeBand {
  constructor(device) {
    this.device = device;
    this.mtu = 500;
    this.asm = new S.Reassembler();
    this.battery = 82;
    this.faces = [
      { wire: 80, sampler: 2, name: "wf_name-00080" },
      { wire: 81, sampler: 0, name: "wf_name-00081" },
      { wire: 22, sampler: 3, name: "wf_name-00022" },
    ];
    this.currentFace = 80;
    this.pendingBatches = [];
    this.awaitingAck = null;
    this.healthSeq = 0x2710;
    this.notify = new FakeCharacteristic(S.GATT.notify, { notify: true }, null);
    this.write = new FakeCharacteristic(S.GATT.write, { write: true, writeWithoutResponse: true }, (b) => this.onWrite(b));
    this.notify.onStart = () => setTimeout(() => this.sendCapability(), 350);
    this.hr = new FakeCharacteristic("00002a37-0000-1000-8000-00805f9b34fb", { notify: true }, null);
    this.hr.onStart = () => this.startHeartRate();
  }

  stop() { clearInterval(this.hrTimer); this.notify.notifying = false; this.hr.notifying = false; }

  sendCapability() {
    const cap = new Array(105).fill(0);
    cap[0] = 104; cap[1] = 0x14; cap[0x2c] = this.mtu >> 8; cap[0x2d] = this.mtu & 0xff;
    this.notify.push(cap);
  }

  async send(service, msg, gap = 12) {
    for (const f of S.encodeMessage(service, msg, this.mtu, 244)) {
      await delay(gap);
      this.notify.push(f);
    }
  }

  onWrite(bytes) {
    if (bytes.length === 105 && bytes[1] === 0x15) {
      // handshake done; the band opens the health exchange on its own
      setTimeout(() => this.send(10, [0xa2, 0x02, 0xe0, ...le16(this.healthSeq++), 0xe1, 0x2d, 0x01]), 300);
      return;
    }
    let fr;
    try { fr = S.decodeFrame(bytes); } catch { return; }
    const m = this.asm.push(fr);
    if (m) this.handle(m.service, m.message);
  }

  handle(service, msg) {
    if (service === 1) {
      const replies = { 0x01: [0x41, 0x01, 12, ...ascii("R390XXU0AZA3")], 0x02: [0x42, 0x00], 0x83: [0x43, 0x00], 0x84: [0x44, 0x00] };
      if (replies[msg[0]]) this.send(1, replies[msg[0]], 40);
    } else if (service === 11 && msg[0] === 0x02) {
      this.send(11, [0x42, 5, this.battery, 6, 0]);
    } else if (service === 7 && (msg[0] & 0x80)) {
      this.send(7, [0x40, 1, msg[5], msg[6], msg[7], msg[8], 11, 1], 120);
    } else if (service === 6) {
      this.handleFaces(msg);
    } else if (service === 10) {
      this.handleHealth(msg);
    }
  }

  faceEntry(f) {
    const name = ascii(f.name);
    return [0x18, 0x08, 0x04, f.wire, 0x05, 0x01, 0x30, 0x06, name.length, ...name,
      0x08, f.sampler, 0x09, 0x00, 0x0a, 0x02, 0x0b, f.wire === this.currentFace ? 1 : 0, 0x0c, 0x00];
  }

  handleFaces(msg) {
    if (msg[0] === 0x00) {
      const entries = this.faces.flatMap((f) => this.faceEntry(f));
      this.send(6, [0xc0, 0x00, this.currentFace, 0x01, 10, 0x02, this.faces.length, 0x03, this.faces.length, ...entries]);
    } else if (msg[0] === 0x03 && msg[1] === 0x04) {
      const f = this.faces.find((x) => x.wire === msg[2]);
      if (f) { this.currentFace = f.wire; this.send(6, [0x43, 0x04, f.wire, 0x1d, f.sampler], 250); }
    }
  }

  // --- health -------------------------------------------------------------------
  handleHealth(msg) {
    if (msg[0] === 0x34) {
      // host capability probe -> ask for the phone's Samsung Health capability
      setTimeout(() => this.send(10, [0xa0, 0x03, 0xe0, ...le16(this.healthSeq++), 0xa0, 0x01, 0xa1, 0x04, 0x33]), 200);
    } else if (msg[0] === 0x03 && msg[1] === 0xe0) {
      this.requestSeq = [msg[2], msg[3]];
      this.pendingBatches = this.buildBatches(Date.now());
      this.sendNextBatch();
    } else if (msg[0] === 0x42 && msg[2] === 0xe0 && this.awaitingAck) {
      if (msg[3] === this.awaitingAck[0] && msg[4] === this.awaitingAck[1]) {
        this.awaitingAck = null;
        setTimeout(() => this.sendNextBatch(), 60);
      }
    }
  }

  async sendNextBatch() {
    const batch = this.pendingBatches.shift();
    if (!batch) {
      if (this.requestSeq) this.send(10, [0x43, 0xe0, ...this.requestSeq, 4, 2, 1, 1]);
      this.requestSeq = null;
      return;
    }
    const seq = le16(this.healthSeq++);
    const payload = [0x82, 0x03, 0xe0, ...seq, ...batch];
    this.awaitingAck = seq;
    if (payload.length <= 900) { await this.send(10, payload); return; }
    // large batches travel as 3F chunks, like the real band
    const CHUNK = 450;
    const count = Math.ceil(payload.length / CHUNK);
    for (let i = 0; i < count; i++) {
      const flag = i === 0 ? 0 : i === count - 1 ? 2 : 1;
      await this.send(10, [0x3f, 0x08 | flag, ...le32(i), ...payload.slice(i * CHUNK, (i + 1) * CHUNK)], 6);
    }
  }

  buildBatches(now) {
    const batches = [];
    const bins = [];
    const today = new Date(now); today.setHours(0, 0, 0, 0);
    for (let d = 6; d >= 0; d--) {
      const dayStart = today.getTime() - d * DAY;
      const r = rng(Math.floor(dayStart / DAY) * 7919);
      const target = 4200 + Math.floor(r() * 5200);
      const endHour = d === 0 ? Math.max(8, new Date(now).getHours() + new Date(now).getMinutes() / 60) : 21.5;
      let total = 0;
      for (let t = dayStart + 7 * HOUR; t < dayStart + endHour * HOUR && total < target; t += MINUTE) {
        const hour = (t - dayStart) / HOUR;
        const busy = (hour > 7.5 && hour < 9) || (hour > 12.5 && hour < 13.5) || (hour > 17.5 && hour < 19.5);
        if (r() > (busy ? 0.45 : 0.9)) continue;
        if (t > now - MINUTE) break;
        const count = Math.min(target - total, 60 + Math.floor(r() * 60));
        total += count;
        bins.push({ start: t, count });
      }
    }
    for (let i = 0; i < bins.length; i += 60) {
      const group = bins.slice(i, i + 60);
      const out = [0x07];
      group.forEach((b, j) => {
        out.push(j === group.length - 1 ? 0 : 1);
        out.push(5, ...bt(b.start), 1, ...bt(b.start), 2, ...bt(b.start + MINUTE), 3, ...le32(0));
        out.push(16, ...le32(b.count), 17, ...f32(b.count * 0.72), 18, ...f32(b.count * 0.0005), 19, ...f32(b.count * 0.041));
        out.push(20, ...le32(0), 21, ...le32(b.count), 22, ...le32(MINUTE), 23, 3);
      });
      batches.push(out);
    }

    const r = rng(Math.floor(now / DAY));
    const vital = (type, fields) => { const rec = fields.flat(); return [type, 0, ...le32(rec.length), ...rec]; };
    const hr = 66 + Math.floor(r() * 12);
    batches.push(vital(10, [[1, ...bt(now - 11 * MINUTE)], [2, ...bt(now - 10 * MINUTE)], [32, hr], [33, hr - 9], [34, hr + 21]]));
    batches.push(vital(112, [[1, ...bt(now - 3 * HOUR)], [169, 96 + Math.floor(r() * 3)], [170, 93]]));
    batches.push(vital(19, [[1, ...bt(now - 2 * HOUR)], [96, 28 + Math.floor(r() * 30)], [102, 12], [103, 71]]));

    // last night: 23:10 -> 06:40 with stages
    const sleepStart = today.getTime() - 50 * MINUTE;
    const sleepEnd = today.getTime() + 6 * HOUR + 40 * MINUTE;
    if (sleepEnd < now) {
      const uuid = Array.from({ length: 16 }, (_, i) => (i * 37 + 11) & 0xff);
      batches.push(vital(16, [[117, ...uuid], [1, ...bt(sleepStart)], [2, ...bt(sleepEnd)], [83, 78 + Math.floor(r() * 10)]]));
      const pattern = [[SLEEP_STAGE.LIGHT, 35], [SLEEP_STAGE.DEEP, 55], [SLEEP_STAGE.LIGHT, 60], [SLEEP_STAGE.REM, 30],
        [SLEEP_STAGE.AWAKE, 8], [SLEEP_STAGE.LIGHT, 70], [SLEEP_STAGE.DEEP, 40], [SLEEP_STAGE.REM, 35], [SLEEP_STAGE.LIGHT, 50],
        [SLEEP_STAGE.AWAKE, 5], [SLEEP_STAGE.REM, 32], [SLEEP_STAGE.LIGHT, 30]];
      const stages = [0x11];
      let t = sleepStart;
      pattern.forEach(([kind, mins], i) => {
        const end = i === pattern.length - 1 ? sleepEnd : t + mins * MINUTE;
        stages.push(i === pattern.length - 1 ? 0 : 1);
        stages.push(1, ...bt(t), 2, ...bt(end), 3, ...le32(0), 5, ...bt(end), 82, ...le32(kind), 85, ...uuid, 151, ...le32(1), 153, ...le32(1));
        t = end;
      });
      batches.push(stages);
    }
    return batches;
  }

  startHeartRate() {
    let bpm = 72;
    const r = rng(42);
    clearInterval(this.hrTimer);
    this.hrTimer = setInterval(() => {
      bpm = Math.max(58, Math.min(96, bpm + Math.round((r() - 0.5) * 4)));
      this.hr.push([0x00, bpm]);
    }, 1000);
  }
}

class FakeDevice extends EventTarget {
  constructor() {
    super();
    this.name = "Galaxy Fit3 (Demo)";
    this.id = "demo-band";
    const self = this;
    this.gatt = {
      connected: false,
      async connect() {
        await delay(500);
        self.band && self.band.stop();
        self.band = new FakeBand(self);
        this.connected = true;
        return {
          async getPrimaryService(uuid) {
            const u = String(uuid).toLowerCase();
            if (u === S.GATT.service) {
              return {
                async getCharacteristics() { return [self.band.notify, self.band.write]; },
                async getCharacteristic(c) {
                  if (c === S.GATT.notify) return self.band.notify;
                  if (c === S.GATT.write) return self.band.write;
                  throw new DOMException("No such characteristic", "NotFoundError");
                },
              };
            }
            if (u === "heart_rate" || u === "0000180d-0000-1000-8000-00805f9b34fb") {
              return { async getCharacteristic() { return self.band.hr; } };
            }
            throw new DOMException("No such service", "NotFoundError");
          },
        };
      },
      disconnect() {
        if (!this.connected) return;
        this.connected = false;
        self.band && self.band.stop();
        setTimeout(() => self.dispatchEvent(new Event("gattserverdisconnected")), 30);
      },
    };
  }
}

export const demoBluetooth = {
  device: null,
  async requestDevice() {
    await delay(500);
    this.device = this.device || new FakeDevice();
    return this.device;
  },
};
