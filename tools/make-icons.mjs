// Generates the app icons (PNG + SVG) with no dependencies: node tools/make-icons.mjs
import { writeFileSync, mkdirSync } from "node:fs";
import { deflateSync } from "node:zlib";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const out = join(dirname(fileURLToPath(import.meta.url)), "..", "icons");
mkdirSync(out, { recursive: true });

const C = {
  bg: [233, 237, 242], strap: [42, 48, 58], case: [96, 104, 117], caseHi: [160, 168, 180],
  screen: [0, 0, 0], track: [31, 42, 36], ring: [47, 208, 143],
};

// signed distance to a rounded box centred at (0,0)
function sdBox(x, y, hw, hh, r) {
  const qx = Math.abs(x) - hw + r, qy = Math.abs(y) - hh + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
}

function shade(u, v, pad) {
  // u, v in [-0.5, 0.5]; pad shrinks the artwork for maskable icons
  const s = 1 - pad * 2;
  const x = u / s, y = v / s;
  let col = C.bg;
  if (Math.abs(x) < 0.15 && Math.abs(y) < 0.62) col = C.strap;                // strap
  if (sdBox(x, y, 0.2, 0.31, 0.085) < 0) {                                   // case
    const t = (y + 0.31) / 0.62;
    col = C.caseHi.map((c, i) => Math.round(c + (C.case[i] - c) * Math.min(1, t * 1.6)));
  }
  if (sdBox(x, y, 0.175, 0.285, 0.07) < 0) {                                 // screen
    col = C.screen;
    const d = Math.hypot(x, y + 0.03);
    if (Math.abs(d - 0.1) < 0.022) {
      let ang = Math.atan2(x, -(y + 0.03));
      if (ang < 0) ang += Math.PI * 2;
      col = ang < Math.PI * 2 * 0.72 ? C.ring : C.track;
    }
  }
  return col;
}

function render(size, pad = 0, opaque = false) {
  const SS = 4;
  const px = Buffer.alloc(size * size * 4);
  for (let py = 0; py < size; py++) for (let qx = 0; qx < size; qx++) {
    let r = 0, g = 0, b = 0;
    for (let sy = 0; sy < SS; sy++) for (let sx = 0; sx < SS; sx++) {
      const u = (qx + (sx + 0.5) / SS) / size - 0.5, v = (py + (sy + 0.5) / SS) / size - 0.5;
      const c = shade(u, v, pad);
      r += c[0]; g += c[1]; b += c[2];
    }
    const n = SS * SS, i = (py * size + qx) * 4;
    px[i] = Math.round(r / n); px[i + 1] = Math.round(g / n); px[i + 2] = Math.round(b / n); px[i + 3] = 255;
  }
  return png(size, px, opaque);
}

const CRC = new Uint32Array(256).map((_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc32 = (buf) => { let c = 0xffffffff; for (const b of buf) c = CRC[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
}
// opaque: RGB without an alpha channel, which Xcode wants for the iOS app icon.
function png(size, rgba, opaque = false) {
  const ch = opaque ? 3 : 4;
  const raw = Buffer.alloc((size * ch + 1) * size);
  for (let y = 0; y < size; y++) {
    const row = y * (size * ch + 1);
    raw[row] = 0;
    for (let x = 0; x < size; x++) for (let k = 0; k < ch; k++) raw[row + 1 + x * ch + k] = rgba[(y * size + x) * 4 + k];
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0); ihdr.writeUInt32BE(size, 4); ihdr[8] = 8; ihdr[9] = opaque ? 2 : 6; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw, { level: 9 })), chunk("IEND", Buffer.alloc(0))]);
}

writeFileSync(join(out, "apple-touch-icon.png"), render(180));
writeFileSync(join(out, "icon-192.png"), render(192));
writeFileSync(join(out, "icon-512.png"), render(512));
writeFileSync(join(out, "icon-maskable-512.png"), render(512, 0.1));

// iPhone app icon: 1024 px, opaque. iOS rounds the corners itself.
const iosIcons = join(dirname(fileURLToPath(import.meta.url)), "..", "ios", "App", "Assets.xcassets", "AppIcon.appiconset");
mkdirSync(iosIcons, { recursive: true });
writeFileSync(join(iosIcons, "AppIcon.png"), render(1024, 0, true));

const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
<rect width="100" height="100" rx="22" fill="rgb(${C.bg})"/>
<rect x="35" y="0" width="30" height="100" fill="rgb(${C.strap})"/>
<defs><linearGradient id="c" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="rgb(${C.caseHi})"/><stop offset="0.62" stop-color="rgb(${C.case})"/></linearGradient></defs>
<rect x="30" y="19" width="40" height="62" rx="8.5" fill="url(#c)"/>
<rect x="32.5" y="21.5" width="35" height="57" rx="7" fill="#000"/>
<circle cx="50" cy="47" r="10" fill="none" stroke="rgb(${C.track})" stroke-width="4.4"/>
<circle cx="50" cy="47" r="10" fill="none" stroke="rgb(${C.ring})" stroke-width="4.4" stroke-linecap="round" pathLength="100" stroke-dasharray="72 100" transform="rotate(-90 50 47)"/>
</svg>
`;
writeFileSync(join(out, "icon.svg"), svg);
console.log("icons written to", out);
