// The static server behind tools/serve.mjs, in its own module so the tests can start it on a spare port
// with a made-up folder. It serves files from one folder and nothing outside it:
// - a request's path is decoded once, each part is checked, and the result is resolved to its real place
//   on disk (links, Windows short names and letter case included), which must lie inside the folder;
// - dot-files and dot-folders (.debug with the private logs and relay key, .git, .env) are never served;
// - tools/, tests/ and node_modules/ are never served, and in public mode only the web app's own files are.
// Anything refused gets the same 404 as a missing file.
import { createServer } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { appendFile, mkdir, readFile, stat } from "node:fs/promises";
import { realpathSync } from "node:fs";
import { extname, join, resolve, sep } from "node:path";

const TYPES = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8", ".json": "application/json", ".webmanifest": "application/manifest+json",
  ".svg": "image/svg+xml", ".png": "image/png", ".woff2": "font/woff2", ".txt": "text/plain; charset=utf-8", ".md": "text/plain; charset=utf-8",
};
/** Folders that are never served. Dot-files and dot-folders are refused on their own. */
const BLOCKED = new Set(["tools", "tests", "node_modules"]);
/** Public mode serves only what the published web app holds: the list .github/workflows/pages.yml copies. */
const PUBLIC = new Set(["index.html", "manifest.webmanifest", "css", "js", "fonts", "icons", "iphone", "LICENSE", "NOTICE.md"]);
/** A log file stops growing at about 20 MB. */
const LOG_LIMIT = 20_000_000;
const HEADERS = {
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
  "X-Frame-Options": "DENY",
};

/**
 * The real path of the file a request's URL path names, or null when it must not be served.
 * `root` must itself be a real path (from realpathSync.native).
 */
export function fileFor(root, pathname, publicMode = false) {
  // An encoded slash, backslash or NUL never names a file here: it only hides ".." from the URL parser.
  if (/%(2f|5c|00)/i.test(pathname)) return null;
  let path;
  try { path = decodeURIComponent(pathname); } catch { return null; }
  if (path.endsWith("/")) path += "index.html";
  const parts = path.split("/").filter(Boolean);
  // No "." or "..", no dot-files, and none of the characters Windows reads as separators, streams or wildcards.
  if (!parts.length || parts.some((p) => p.startsWith(".") || /[\\:*?"<>|\0]/.test(p))) return null;
  let real;
  try { real = realpathSync.native(resolve(root, ...parts)); } catch { return null; }
  if (!real.startsWith(root + sep)) return null;
  const inside = real.slice(root.length + 1).split(sep);
  // Checked again on the real path: a link or a short name (DEBUG~1) can lead into .debug.
  if (inside.some((p) => p.startsWith("."))) return null;
  if (BLOCKED.has(inside[0].toLowerCase())) return null;
  if (publicMode && !PUBLIC.has(inside[0])) return null;
  return real;
}

/**
 * The server for `root`. Local mode answers only requests addressed to localhost and takes the page's
 * log at POST /__log (with the header X-Tether-Log: 1) into .debug/band-log.txt. Public mode, for a
 * tunnel, serves only the web app's files and takes a phone's log only with the relay key, into
 * .debug/phone-log.txt.
 */
export function tetherServer({ root, publicMode = false, relayKey = null }) {
  const base = realpathSync.native(resolve(root));
  const privateDir = join(base, ".debug");
  const bandLog = join(privateDir, "band-log.txt");
  const phoneLog = join(privateDir, "phone-log.txt");

  const keyMatches = (given) => {
    if (!relayKey || typeof given !== "string") return false;
    const a = Buffer.from(given), b = Buffer.from(relayKey);
    return a.length === b.length && timingSafeEqual(a, b);
  };
  const reply = (res, code, text = "") => {
    res.writeHead(code, { ...HEADERS, "Content-Type": "text/plain; charset=utf-8" });
    res.end(text);
  };

  async function saveLog(req, res, file, perRequest) {
    const size = await stat(file).then((s) => s.size, () => 0);
    if (size > LOG_LIMIT) { req.resume(); reply(res, 413, "Log full"); return; }
    const chunks = [];
    let length = 0;
    for await (const chunk of req) {
      chunks.push(chunk);
      length += chunk.length;
      if (length > perRequest) break;
    }
    await mkdir(privateDir, { recursive: true });
    await appendFile(file, Buffer.concat(chunks).subarray(0, perRequest));
    reply(res, 204);
  }

  return createServer(async (req, res) => {
    try {
      // A page elsewhere can point its own name at 127.0.0.1 (DNS rebinding), but its requests still carry
      // that name. On this computer, only requests addressed to localhost are answered.
      if (!publicMode && !/^(localhost|127\.0\.0\.1)(:\d+)?$/i.test(req.headers.host || "")) {
        reply(res, 421, "Misdirected request");
        return;
      }
      const url = new URL(req.url, "http://localhost");
      if (url.pathname === "/__log") {
        if (req.method !== "POST") { reply(res, 405, "Method not allowed"); return; }
        // Both are custom headers: another site's page can't send them without asking first, and this
        // server never says yes.
        if (!publicMode && req.headers["x-tether-log"] === "1") { await saveLog(req, res, bandLog, 2_000_000); return; }
        if (publicMode && keyMatches(req.headers["x-relay-key"])) { await saveLog(req, res, phoneLog, 512_000); return; }
        reply(res, 403, "Forbidden");
        return;
      }
      if (req.method !== "GET" && req.method !== "HEAD") { reply(res, 405, "Method not allowed"); return; }
      const file = fileFor(base, url.pathname, publicMode);
      const info = file ? await stat(file).catch(() => null) : null;
      if (!info || !info.isFile()) { reply(res, 404, "Not found"); return; }
      res.writeHead(200, {
        ...HEADERS,
        "Content-Type": TYPES[extname(file).toLowerCase()] || "application/octet-stream",
        "Content-Length": info.size,
      });
      res.end(req.method === "HEAD" ? undefined : await readFile(file));
    } catch {
      if (res.headersSent) res.destroy();
      else reply(res, 404, "Not found");
    }
  });
}
