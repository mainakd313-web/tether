// Galaxy Fit3 control messages (Samsung SAMessageData).
// Ported from GokulArumugam/Fit3Bridge web/fit3.js and yuriyurin/Fit3-App (GPL-3.0-only).

// ---------------------------------------------------------------------------
// Encoding helpers
export const le16 = (v) => [v & 0xff, (v >>> 8) & 0xff];
export const le32 = (v) => [v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff];
export function le64(n) {
  const out = []; let v = BigInt(n);
  for (let i = 0; i < 8; i++) { out.push(Number(v & 0xffn)); v >>= 8n; }
  return out;
}
export function utf8Prefix(s, max) {
  const enc = new TextEncoder(); const out = [];
  for (const ch of String(s ?? "")) {
    const b = enc.encode(ch);
    if (out.length + b.length > max) break;
    out.push(...b);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Setup (service 1, "OOBE"). Run on every connection, in this order.
export const watchInfoRequest = [0x01, 0x04, 0x02, 0, 0, 0, 0x05, 0, 0x0e];
export const deviceStatusRequest = [0x02, 0x01, 0x00];
export const userAgreementRequest = [0x84, 0x01, 0x01];

/** Init settings = time, time zone, language, 12/24 h. Sent alone it also syncs the time. */
export function initSettingsRequest(date, offsetSeconds, localeId, hour24 = true) {
  const epoch = Array.from(new TextEncoder().encode(String(Math.floor(date.getTime() / 1000))));
  const a = Math.abs(offsetSeconds);
  return [0x83, 1, localeId & 0xff, localeId >>> 8, 2, 0, 3, epoch.length, ...epoch,
    4, offsetSeconds < 0 ? 1 : 0, a & 0xff, (a >>> 8) & 0xff, 5, hour24 ? 1 : 0];
}

export const oobeResponseId = (m) => (m.length && m[0] >= 0x41 && m[0] <= 0x44 ? m[0] & 0x3f : null);

export function findSoftwareVersion(m) {
  const s = String.fromCharCode(...m.map((b) => (b < 128 ? b : 46)));
  const r = s.match(/R390[A-Z0-9]{7,12}/);
  return r ? r[0] : null;
}

// Band language ids (Samsung LocaleUtils), from Fit3-App Fit3Languages.kt.
export const LANGUAGE_IDS = {
  "ar": 0, "az-AZ": 2, "be-BY": 92, "bg": 4, "bn-BD": 79, "bn-IN": 93, "bs": 7, "ca": 8,
  "cs": 9, "da": 10, "de": 11, "el": 12, "en": 13, "en-CA": 77, "en-PH": 78, "en-US": 100,
  "es-ES": 14, "es-US": 83, "et-EE": 101, "eu-ES": 91, "fa": 17, "fi": 18, "fr": 20, "fr-CA": 84,
  "ga": 21, "gl-ES": 104, "hi": 24, "hr": 25, "hu": 26, "hy-AM": 90, "id": 28, "is-IS": 29,
  "it": 30, "he": 31, "ja": 32, "ka-GE": 105, "kk-KZ": 34, "ko": 37, "ky-KG": 38, "lt": 40,
  "lv": 41, "mk-MK": 43, "mn-MN": 45, "mr-IN": 46, "ms-MY": 47, "nb": 49, "nl": 51, "pl": 54,
  "pt-BR": 82, "pt-PT": 55, "ro": 56, "ru": 57, "sk": 59, "sl": 60, "sq-AL": 61, "sr": 62,
  "sv": 63, "tg": 87, "th": 68, "tk": 88, "fil": 19, "tr": 69, "uk": 71, "ur-PK": 72,
  "uz-UZ": 89, "vi": 73, "zh-CN": 96, "zh-HK": 80, "zh-TW": 81,
};

/** Best band language for a BCP 47 tag such as "en-IN" or "pt-BR". Falls back to English. */
export function bandLanguageId(tag = "en") {
  const t = String(tag).replace("_", "-");
  const [lang, region] = t.split("-");
  const candidates = [
    region ? `${lang.toLowerCase()}-${region.toUpperCase()}` : null,
    lang.toLowerCase(),
    lang.toLowerCase() === "iw" ? "he" : null,
    lang.toLowerCase() === "in" ? "id" : null,
    lang.toLowerCase() === "tl" ? "fil" : null,
  ].filter(Boolean);
  for (const c of candidates) if (c in LANGUAGE_IDS) return LANGUAGE_IDS[c];
  const prefixed = Object.keys(LANGUAGE_IDS).find((k) => k.split("-")[0] === lang.toLowerCase());
  return prefixed ? LANGUAGE_IDS[prefixed] : LANGUAGE_IDS.en;
}

// ---------------------------------------------------------------------------
// Battery (service 11)
export const batteryRequest = [0x02];

export function parseBattery(m) {
  if (!m.length || (m[0] & 0x40) === 0 || (m[0] & 0x3f) !== 2) return null;
  let level = null, charging = null;
  for (let i = 1; i + 1 < m.length; i += 2) {
    if (m[i] === 5 && m[i + 1] <= 100) level = m[i + 1];
    if (m[i] === 6 && m[i + 1] <= 3) charging = m[i + 1];
  }
  if (level == null || charging == null)
    for (let p = 1; p < m.length - 1; p++) {
      if (m[p] === 5 && m[p + 1] <= 100) level = m[p + 1];
      if (m[p] === 6 && m[p + 1] <= 3) charging = m[p + 1];
    }
  return level == null || charging == null ? null : { percent: level, charging: charging !== 0 };
}

// ---------------------------------------------------------------------------
// Notifications (service 7)
export const iconCapabilityRequest = [0x0d];
const shortText = (id, s) => { const b = utf8Prefix(s, 60); return [id, b.length, ...b]; };

export function newNotification({ sequence, title, text, appName, packageName, whenMillis, appId, popup = true, category }) {
  const body = utf8Prefix(text, 100);
  const out = [0x80 | (popup ? 0 : 5), 10 + (category ? 1 : 0),
    0, 1,
    1, ...le32(sequence),
    ...shortText(6, String(appId)),
    2, ...le64(whenMillis),
    ...shortText(3, title),
    4, body.length & 0xff, body.length >>> 8, ...body,
    ...shortText(14, appName),
    15, 1, 16, 0];
  if (category) out.push(...shortText(12, category));
  out.push(...shortText(18, packageName));
  return out;
}

export function parseNotificationAck(m) {
  if (m.length !== 8 || m[0] !== 0x40 || m[1] !== 1 || m[6] !== 11) return null;
  return { sequence: (m[2] | (m[3] << 8) | (m[4] << 16) | (m[5] << 24)) >>> 0, accepted: m[7] === 1 };
}

// ---------------------------------------------------------------------------
// Calls (service 3, Samsung "SACallHandler" agent). Ringing = enable -> contact -> RINGING.
// The band keeps ringing until IDLE or OFFHOOK arrives. Used here for "Find my band".
export const CallState = { IDLE: 0, RINGING: 1, OFFHOOK: 2 };
export const CallFromBand = {
  1: "silence", 4: "showOnPhone", 5: "reject", 9: "missedSync", 13: "callBack", 14: "rejectWithMessage", 15: "clearMissed",
};
const callText = (id, s) => { const b = utf8Prefix(s || "", 127); return [id, b.length, ...b]; };
export const callEnableNotification = (on = true) => [0x08, on ? 1 : 0];
export const callStatePacket = (state) => [0x03, state];

export function callContactPacket({ name = "", number = "", whenMillis = Date.now(), video = false, exception = false }) {
  if (name && name === number) name = "";
  return [0x82, 7,
    0, video ? 0 : 1,
    7, 1, 0, 0, 0,
    ...callText(5, "com.samsung.android.providers.sacall.SACallHandlerService"),
    6, ...le64(whenMillis),
    ...callText(4, name),
    ...callText(3, number),
    9, exception ? 1 : 0];
}

export function parseCallFromBand(m) {
  if (!m.length || (m[0] & 0x40)) return null; // requests only
  const id = m[0] & 0x3f;
  return { id, action: CallFromBand[id] || "unknown" };
}

// ---------------------------------------------------------------------------
// Watch faces (service 6). Only faces already on the band can be selected over BLE.
export const allFacesInfoRequest = [0x00];
export const installedFacesRequest = [0x01];
export function setCurrentFaceRequest(id, sampler) {
  if (id < 1 || id > 255 || sampler < 0 || sampler > 9) throw new Error("face not selectable remotely");
  return [0x03, 0x04, id, 0x1d, sampler];
}

function parseFaceEntries(m, start, count) {
  if (count > 100) return null;
  let off = start;
  const out = [];
  for (let n = 0; n < count; n++) {
    if (off + 2 > m.length || m[off++] !== 24) return null;
    const fields = m[off++];
    if (fields < 1 || fields > 32) return null;
    const seen = new Set();
    let id = null, sampler = null, name = null, version = null, current = false;
    for (let f = 0; f < fields; f++) {
      if (off + 2 > m.length) return null;
      const field = m[off++];
      if (seen.has(field)) return null;
      seen.add(field);
      const value = m[off++];
      if ([5, 6, 7, 19, 17].includes(field)) {
        if (off + value > m.length) return null;
        const text = new TextDecoder().decode(new Uint8Array(m.slice(off, off + value))).replace(/\0+$/, "");
        if (field === 6) name = text.trim() || null;
        if (field === 5) version = text;
        off += value;
      } else if (field === 4 || (field >= 8 && field <= 16) || field === 18 || field === 29 || field === 30) {
        if (field === 4) id = value;
        if (field === 8 || field === 29) { if (sampler !== null && sampler !== value) return null; sampler = value; }
        if (field === 11) { if (value > 1) return null; current = value === 1; }
      } else return null;
    }
    if (id === null || sampler === null) return null;
    const named = name && /^wf_name-(\d{5})$/.exec(name);
    const namedId = named ? parseInt(named[1], 10) : null;
    if (namedId !== null && (namedId < 1 || (namedId & 255) !== id)) return null;
    out.push({ id: namedId ?? id, wireId: id, sampler, name, version, current });
  }
  if (off !== m.length || out.filter((f) => f.current).length > 1) return null;
  return out;
}

export function parseAllFacesInfo(m) {
  if (m.length < 9 || m[0] !== 0xc0 || m[1] !== 0 || m[3] !== 1 || m[5] !== 2 || m[7] !== 3 || m[6] !== m[8]) return null;
  const maximum = m[4], count = m[8];
  if (maximum === 0 || count > maximum) return null;
  const faces = parseFaceEntries(m, 9, count);
  if (!faces) return null;
  const cur = faces.find((f) => f.current);
  if (faces.length && (!cur || cur.wireId !== m[2])) return null;
  return { currentId: cur ? cur.id : m[2], maximum, faces };
}

export function parseInstalledFaces(m) {
  if (m.length < 3 || (m[0] & 0x7f) !== 0x41 || m[1] !== 3) return null;
  return parseFaceEntries(m, 3, m[2]);
}

export function parseFaceSelection(m) {
  if (m.length !== 5 || (m[0] !== 0x42 && m[0] !== 0x43)) return null;
  let id = null, sampler = null;
  for (let i = 1; i < 5; i += 2) {
    if (m[i] === 4) id = m[i + 1]; else if (m[i] === 29) sampler = m[i + 1]; else return null;
  }
  return id === null || sampler === null ? null : { id, sampler, confirmedChange: m[0] === 0x43 };
}
