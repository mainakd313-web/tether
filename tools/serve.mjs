// Tiny static server for local testing: npm start  (or: node tools/serve.mjs [port] [--public])
// It listens on this computer only (127.0.0.1). Web Bluetooth treats http://localhost as secure, so
// Chrome or Edge on this computer can connect to a band. Phones need an https link.
// --public: only when you ask for it, for a tunnel that gives this computer an https address (such as
// Tailscale Funnel). Anyone who has that address can then open the pages, so only the web app's own
// files are served. The diagnostics relay then accepts a phone's log only with the key kept in
// .debug/relay-key.txt (the owner's link carries it after #relay=), and writes it to .debug/phone-log.txt.
// Without that file the relay is off. Keep private files in .debug/, which is never served.
// The rules for what is served are in tools/server.mjs.
import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { tetherServer } from "./server.mjs";

const root = resolve(fileURLToPath(new URL("..", import.meta.url)));
const args = process.argv.slice(2);
const publicMode = args.includes("--public");
const port = Number(args.find((a) => /^\d+$/.test(a)) || process.env.PORT || 5179);

let relayKey = null;
if (publicMode) {
  try { relayKey = readFileSync(join(root, ".debug", "relay-key.txt"), "utf8").trim() || null; } catch { relayKey = null; }
  if (relayKey && relayKey.length < 20) {
    console.warn("The key in .debug/relay-key.txt is shorter than 20 characters, so the phone log relay stays off.");
    relayKey = null;
  }
}

tetherServer({ root, publicMode, relayKey }).on("error", (e) => {
  if (e.code === "EADDRINUSE") console.error(`Port ${port} is already used by another program. Try: node tools/serve.mjs ${port + 1}`);
  else console.error(e.message);
  process.exit(1);
}).listen(port, "127.0.0.1", () => {
  console.log(`Tether is running at http://localhost:${port}/`);
  console.log(`Demo with sample data: http://localhost:${port}/?demo`);
  if (publicMode) {
    console.warn("Public mode: anyone who has this computer's tunnel address can open these pages.");
    console.warn(`Only the web app's own files are served. The phone log relay is ${relayKey ? "on, for requests that carry the key" : "off"}.`);
    console.warn("Turn the tunnel off when you're done.");
  }
});
