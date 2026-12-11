// Tiny static server for local testing: npm start  (or: node tools/serve.mjs [port] [--public])
// Serves on localhost only. Web Bluetooth treats http://localhost as secure, so Chrome or
// Edge on this computer can connect to a band. Phones need an https link.
// --public: for a tunnel that gives this computer an https address. Only the app's own files
// are served. The diagnostics relay accepts a phone's log only with the key kept in
// .debug/relay-key.txt (the owner's link carries it after #relay=), and writes it to
// .debug/phone-log.txt. Without that file the relay is off.
import { createServer } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { appendFile, mkdir, readFile, stat } from "node:fs/promises";
import { readFileSync } from "node:fs";
import { extname, join, normalize, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(fileURLToPath(new URL("..", import.meta.url)));
const args = process.argv.slice(2);
const publicMode = args.includes("--public");
const port = Number(args.find((a) => /^\d+$/.test(a)) || process.env.PORT || 5179);
const types = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8", ".json": "application/json", ".webmanifest": "application/manifest+json",
  ".svg": "image/svg+xml", ".png": "image/png", ".woff2": "font/woff2", ".txt": "text/plain; charset=utf-8", ".md": "text/plain; charset=utf-8",
};
const blocked = ["tools", "tests", "node_modules", ".git", ".debug"];
const PUBLIC = new Set(["index.html", "css", "js", "fonts", "icons", "manifest.webmanifest", "LICENSE", "NOTICE.md"]);
const logFile = join(root, ".debug", "band-log.txt");
const phoneLogFile = join(root, ".debug", "phone-log.txt");
let relayKey = null;
if (publicMode) {
  try { relayKey = readFileSync(join(root, ".debug", "relay-key.txt"), "utf8").trim() || null; } catch { relayKey = null; }
}
const keyMatches = (given) => {
  if (!relayKey || typeof given !== "string") return false;
  const a = Buffer.from(given), b = Buffer.from(relayKey);
  return a.length === b.length && timingSafeEqual(a, b);
};

async function saveLog(req, res, file, limit) {
  let body = "";
  for await (const chunk of req) { body += chunk; if (body.length > limit) break; }
  await mkdir(join(root, ".debug"), { recursive: true });
  await appendFile(file, body.slice(0, limit));
  res.writeHead(204).end();
}

createServer(async (req, res) => {
  try {
    const url = new URL(req.url, "http://localhost");
    if (req.method === "POST" && url.pathname === "/__log") {
      if (!publicMode) { await saveLog(req, res, logFile, 2_000_000); return; }
      if (keyMatches(req.headers["x-relay-key"])) {
        const size = await stat(phoneLogFile).then((s) => s.size, () => 0);
        if (size > 20_000_000) { res.writeHead(413).end("Log full"); return; }
        await saveLog(req, res, phoneLogFile, 512_000);
        return;
      }
      res.writeHead(403).end("Forbidden");
      return;
    }
    if (req.method !== "GET" && req.method !== "HEAD") { res.writeHead(405).end("Method not allowed"); return; }
    let path = decodeURIComponent(url.pathname);
    if (path.endsWith("/")) path += "index.html";
    const file = normalize(join(root, path));
    const first = path.split("/").filter(Boolean)[0];
    if (!file.startsWith(root + sep) || blocked.includes(first) || (publicMode && !PUBLIC.has(first))) {
      res.writeHead(404).end("Not found");
      return;
    }
    const info = await stat(file);
    if (!info.isFile()) { res.writeHead(404).end("Not found"); return; }
    res.writeHead(200, {
      "Content-Type": types[extname(file)] || "application/octet-stream",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    });
    res.end(req.method === "HEAD" ? undefined : await readFile(file));
  } catch {
    res.writeHead(404).end("Not found");
  }
}).on("error", (e) => {
  if (e.code === "EADDRINUSE") console.error(`Port ${port} is already used by another program. Try: node tools/serve.mjs ${port + 1}`);
  else console.error(e.message);
  process.exit(1);
}).listen(port, "127.0.0.1", () => {
  const mode = publicMode ? `  (public mode: app files only; phone log relay ${relayKey ? "on with key" : "off"})` : "";
  console.log(`Tether is running at http://localhost:${port}/${mode}`);
  console.log(`Demo with sample data: http://localhost:${port}/?demo`);
});
