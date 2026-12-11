// Samsung SAP transport over BLE GATT, as used by the Galaxy Fit3 (SM-R390).
// Ported from GokulArumugam/Fit3Bridge web/fit3.js, itself derived from
// yuriyurin/Fit3-App (GPL-3.0-only). See NOTICE.md.

export const GATT = {
  service: "00001a1a-0000-1000-8000-00805f9b34fb", // full 128-bit form: Bluefy needs it
  notify: "797ae4e9-2e58-4fe8-b48d-b5c79599fb9b",  // band -> phone
  write: "63e30bad-4206-4596-839f-e47cbf7a4b5d",   // phone -> band
};

export const SERVICE = {
  OOBE: 1, CALL: 3, WEATHER: 5, FACE: 6, NOTIFICATIONS: 7, MEDIA: 9, HEALTH: 10, SETTINGS: 11,
};
export const SERVICE_NAMES = {
  1: "OOBE", 3: "CALL", 5: "WEATHER", 6: "FACE", 7: "NOTI", 9: "MEDIA", 10: "HEALTH", 11: "SETTINGS",
};

export const hex = (b) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
export const fromHex = (s) => (s.replace(/\s+/g, "").match(/../g) || []).map((x) => parseInt(x, 16));

/** CRC-16/ARC (poly 0xA001 reflected, init 0). */
export function crc16(data) {
  let crc = 0;
  for (const byte of data) {
    crc ^= byte;
    for (let i = 0; i < 8; i++) crc = crc & 1 ? (crc >>> 1) ^ 0xa001 : crc >>> 1;
  }
  return crc & 0xffff;
}
const crcBytes = (d) => { const v = crc16(d); return [v >>> 8, v & 0xff]; };

// --- Handshake: the band sends a raw 105-byte capability request; echo it with byte 1 = 0x15.
export const isCapabilityRequest = (d) => d.length === 105 && d[0] === 104 && d[1] === 0x14;
export const negotiatedTransportMtu = (r) => (r[0x2c] << 8) | r[0x2d];
export function capabilityResponse(r) {
  if (!isCapabilityRequest(r)) throw new Error("not a capability request");
  const out = Array.from(r); out[1] = 0x15; return out;
}

function encodeBody(body, mtu) {
  if (mtu < 256) return [body.length, body.length, ...body, ...crcBytes(body)];
  const len = [body.length >>> 8, body.length & 0xff];
  return [...len, ...crcBytes(len), ...body, ...crcBytes(body)];
}

/** Frames one SAP message, fragmenting it when it does not fit in one frame. */
export function encodeMessage(service, message, mtu, maxFrame = mtu) {
  const limit = Math.min(mtu, maxFrame);
  const single = encodeBody([0, 0x40, service, service, ...message], mtu);
  if (single.length <= limit) return [single];
  const prefix = mtu < 256 ? 2 : 4;
  const firstCap = limit - prefix - 2 - 4, contCap = limit - prefix - 2 - 2;
  const frames = [];
  let off = Math.min(firstCap, message.length), seq = 0;
  frames.push(encodeBody([2, seq, service, service, ...message.slice(0, off)], mtu));
  seq++;
  while (off < message.length) {
    if (seq > 15) throw new Error("message too long for 16 fragments");
    const take = Math.min(contCap, message.length - off);
    const kind = off + take >= message.length ? 3 : 2;
    frames.push(encodeBody([kind << 1, seq, ...message.slice(off, off + take)], mtu));
    off += take; seq++;
  }
  return frames;
}

export function decodeFrame(f) {
  if (f.length < 8) throw new Error("short frame");
  const shortOk = f[0] === f[1] && f[0] + 4 === f.length;
  const longLen = (f[0] << 8) | f[1];
  const lc = crcBytes([f[0], f[1]]);
  const longOk = f.length >= 10 && longLen + 6 === f.length && f[2] === lc[0] && f[3] === lc[1];
  if (!shortOk && !longOk) throw new Error("bad prefix");
  const body = f.slice(shortOk ? 2 : 4, f.length - 2);
  const c = crcBytes(body);
  if (f[f.length - 2] !== c[0] || f[f.length - 1] !== c[1]) throw new Error("bad crc");
  if (body[0] >>> 6) throw new Error("control frame");
  const kind = (body[0] >>> 1) & 3, first = kind === 0 || kind === 1;
  return {
    kind, sequence: body[1] & 0x0f, stream: body[1] >>> 5,
    service: first ? body[2] : null, payload: body.slice(first ? 4 : 2),
  };
}

/** Reassembles fragmented messages: one at a time, at most 16 fragments, 4096 bytes. */
export class Reassembler {
  constructor() { this.reset(); }
  reset() { this.service = null; this.stream = -1; this.next = 0; this.data = []; }
  push(fr) {
    if (fr.kind === 0) { if (this.service != null) this.dropped = `single frame arrived before service ${this.service} finished`; this.reset(); return { service: fr.service, message: fr.payload }; }
    if (fr.kind === 1) {
      if (this.service != null) this.dropped = `new message started before service ${this.service} finished`;
      this.reset();
      if (fr.sequence !== 0) { this.dropped = `first fragment numbered ${fr.sequence}`; return null; }
      Object.assign(this, { service: fr.service, stream: fr.stream, next: 1, data: [...fr.payload] });
      return null;
    }
    if (this.service == null || fr.stream !== this.stream || fr.sequence !== this.next) {
      this.dropped = this.service == null ? `fragment ${fr.sequence} without a start` : `expected fragment ${this.next}, got ${fr.sequence}`;
      this.reset(); return null;
    }
    if (this.data.length + fr.payload.length > 4096) { this.dropped = "message over 4096 bytes"; this.reset(); return null; }
    this.data.push(...fr.payload); this.next++;
    if (fr.kind !== 3) return null;
    const out = { service: this.service, message: this.data }; this.reset(); return out;
  }
}
