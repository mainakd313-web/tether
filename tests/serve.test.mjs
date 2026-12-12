// The dev server (tools/server.mjs) must serve the app's files and nothing else: not the private logs and
// relay key in .debug/, not .git, not tools/ or tests/, however the path is dressed up. It runs the real
// server on a spare port against a made-up folder; the "key" below is made up too.
// Run with: node tests/serve.test.mjs
import { request } from "node:http";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { tetherServer } from "../tools/server.mjs";

let ok = 0, bad = 0;
const check = (cond, name) => (cond ? ok++ : (bad++, console.log("FAIL", name)));

const SECRET = "made-up-relay-key-for-this-test-0123456789";
const root = mkdtempSync(join(tmpdir(), "tether-serve-"));
const outside = mkdtempSync(join(tmpdir(), "tether-outside-"));
const put = (rel, text) => { mkdirSync(dirname(join(root, rel)), { recursive: true }); writeFileSync(join(root, rel), text); };
put("index.html", "<p>home</p>");
put("js/app.js", "// app");
put("iphone/index.html", "<p>setup</p>");
put("package.json", "{}");
put("notes.txt", "a file that isn't part of the web app");
put("tools/serve.mjs", "// a tool");
put("tests/a.test.mjs", "// a test");
put(".debug/relay-key.txt", SECRET);
put(".git/config", "[core] " + SECRET);
put(".env", "TOKEN=" + SECRET);
writeFileSync(join(outside, "secret.txt"), SECRET);

// Links inside the folder that lead somewhere private. Junctions need no special rights on Windows;
// elsewhere they are ordinary links.
const links = [join(root, "js", "dbg"), join(root, "js", "out")];
let linked = true;
try {
  symlinkSync(join(root, ".debug"), links[0], "junction");
  symlinkSync(outside, links[1], "junction");
} catch { linked = false; }

/** Sends the path exactly as given (no URL clean-up on this side), with the given Host. */
function send(port, path, { method = "GET", host = `localhost:${port}`, headers = {}, body } = {}) {
  return new Promise((resolve, reject) => {
    const req = request({ host: "127.0.0.1", port, path, method, headers: { Host: host, ...headers } }, (res) => {
      const chunks = [];
      res.on("data", (c) => chunks.push(c));
      res.on("end", () => resolve({ status: res.statusCode, body: Buffer.concat(chunks).toString("utf8"), headers: res.headers }));
    });
    req.on("error", reject);
    req.end(body);
  });
}
const listen = (server) => new Promise((r) => server.listen(0, "127.0.0.1", () => r(server.address().port)));

const local = tetherServer({ root });
const pub = tetherServer({ root, publicMode: true, relayKey: SECRET });
const lp = await listen(local), pp = await listen(pub);

// --- private files, however the path is written ----------------------------------------------------
const ATTEMPTS = [
  "/.debug/relay-key.txt",
  "/js%2f..%2f.debug%2frelay-key.txt",       // the shape that got through before: %2f survives URL clean-up
  "/js%2F..%2F.debug%2Frelay-key.txt",
  "/js%2f..%2fpackage.json",
  "/..%2f.debug%2frelay-key.txt",
  "/..%2f",
  "/%2e%2e/.debug/relay-key.txt",
  "/%2e%2e%2f.debug%2frelay-key.txt",
  "/js/%2e%2e/.debug/relay-key.txt",
  "/js/%2E%2E/%2E%2E/.debug/relay-key.txt",
  "/js/..%5c.debug%5crelay-key.txt",
  "/js%5c..%5c.debug%5crelay-key.txt",
  "/js\\..\\.debug\\relay-key.txt",
  "/js/..\\.debug\\relay-key.txt",
  "/.debug\\relay-key.txt",
  "/.DEBUG/relay-key.txt",
  "/.Debug/relay-key.txt",
  "/DEBUG~1/relay-key.txt",
  "/%2edebug/relay-key.txt",
  "/.git/config",
  "/.GIT/config",
  "/.env",
  "/%2eenv",
  "/js/app.js%00.txt",
  "/.debug%00/relay-key.txt",
  "/index.html::$DATA",
  "/.debug::$INDEX_ALLOCATION/relay-key.txt",
  "/tools/serve.mjs",
  "/TOOLS/serve.mjs",
  "/tests/a.test.mjs",
  "/js/dbg/relay-key.txt",                    // a link into .debug
  "/js/out/secret.txt",                       // a link out of the folder
  "/%",
  "/%zz",
];
for (const [name, port] of [["local", lp], ["public", pp]]) {
  for (const path of ATTEMPTS) {
    const r = await send(port, path);
    check(r.status === 404, `${name}: ${path} refused (${r.status})`);
    check(!r.body.includes(SECRET) && !r.body.includes("// a tool") && !r.body.includes("{}"), `${name}: ${path} leaks nothing`);
  }
  // Dot segments the URL parser removes land on the home page, never above the folder.
  for (const path of ["/..", "/../", "/../../", "/js/../../index.html", "/%2e%2e/"]) {
    const r = await send(port, path);
    check(!r.body.includes(SECRET) && (r.status === 404 || r.body === "<p>home</p>"), `${name}: ${path} stays in the folder (${r.status})`);
  }
}
check(linked, "the test could make its links (junctions), so the link checks above ran");

// --- the app's own files --------------------------------------------------------------------------------
for (const [name, port] of [["local", lp], ["public", pp]]) {
  for (const [path, body] of [["/", "<p>home</p>"], ["/index.html", "<p>home</p>"], ["/js/app.js", "// app"], ["/iphone/", "<p>setup</p>"]]) {
    const r = await send(port, path);
    check(r.status === 200 && r.body === body, `${name}: ${path} served (${r.status})`);
  }
  const head = await send(port, "/js/app.js", { method: "HEAD" });
  check(head.status === 200 && head.body === "" && head.headers["x-content-type-options"] === "nosniff", `${name}: HEAD works`);
  check((await send(port, "/js/missing.js")).status === 404, `${name}: a missing file is 404`);
  check((await send(port, "/js/")).status === 404, `${name}: a folder without index.html is 404`);
  check((await send(port, "/js/app.js", { method: "PUT" })).status === 405, `${name}: only GET and HEAD for files`);
}
// Files in the folder that aren't part of the web app: fine on this computer, never through a tunnel.
check((await send(lp, "/package.json")).status === 200, "local: package.json served");
check((await send(lp, "/notes.txt")).status === 200, "local: other repo files served");
check((await send(pp, "/package.json")).status === 404, "public: package.json refused");
check((await send(pp, "/notes.txt")).status === 404, "public: other repo files refused");

// --- who may talk to the local server ---------------------------------------------------------------------
check((await send(lp, "/", { host: "evil.example" })).status === 421, "local: a request for another name is refused");
check((await send(lp, "/", { host: `127.0.0.1:${lp}` })).status === 200, "local: 127.0.0.1 is fine");
check((await send(pp, "/", { host: "band.example.ts.net" })).status === 200, "public: the tunnel's name is fine");

// --- the log relay -------------------------------------------------------------------------------------------
const bandLog = join(root, ".debug", "band-log.txt"), phoneLog = join(root, ".debug", "phone-log.txt");
const read = (f) => { try { return readFileSync(f, "utf8"); } catch { return ""; } };
check((await send(lp, "/__log", { method: "POST", body: "no header" })).status === 403, "local: log without its header refused");
check((await send(lp, "/__log", { method: "POST", headers: { "Content-Type": "text/plain;charset=UTF-8", "X-Tether-Log": "1" }, body: "line one\n" })).status === 204, "local: log saved");
check(read(bandLog) === "line one\n", "local: log written to .debug/band-log.txt");
check((await send(lp, "/__log")).status === 405 && (await send(lp, "/__log", { method: "OPTIONS" })).status === 405, "local: log takes POST only");
check((await send(pp, "/__log", { method: "POST", headers: { "X-Tether-Log": "1" }, body: "x" })).status === 403, "public: log without the key refused");
check((await send(pp, "/__log", { method: "POST", headers: { "X-Relay-Key": SECRET.replace(/.$/, "x") }, body: "x" })).status === 403, "public: wrong key refused");
check((await send(pp, "/__log", { method: "POST", headers: { "Content-Type": "text/plain;charset=UTF-8", "X-Relay-Key": SECRET }, body: "phone line\n" })).status === 204, "public: log with the key saved");

// --- uploads: only plain text of a limited size ---------------------------------------------------
const LOG = { "X-Tether-Log": "1" };
check((await send(lp, "/__log", { method: "POST", headers: { ...LOG, "Content-Type": "application/octet-stream" }, body: "x" })).status === 415, "local: a non-text upload is refused");
check((await send(lp, "/__log", { method: "POST", headers: LOG, body: "no type" })).status === 415, "local: an upload without a type is refused");
check((await send(lp, "/__log", { method: "POST", headers: { ...LOG, "Content-Type": "text/plain" }, body: Buffer.from([0x41, 0x00, 0x42]) })).status === 400, "local: NUL bytes refused");
check((await send(lp, "/__log", { method: "POST", headers: { ...LOG, "Content-Type": "text/plain" }, body: "\u001b[31mred" })).status === 400, "local: terminal escapes refused");
check((await send(lp, "/__log", { method: "POST", headers: { ...LOG, "Content-Type": "text/plain" }, body: Buffer.from([0xc3, 0x28]) })).status === 400, "local: broken UTF-8 refused");
check((await send(lp, "/__log", { method: "POST", headers: { ...LOG, "Content-Type": "text/plain" }, body: "x".repeat(2_000_001) })).status === 413, "local: an oversized upload is refused");
check((await send(lp, "/__log", { method: "POST", headers: { ...LOG, "Content-Type": "text/plain; charset=utf-8" }, body: "ünïcode ✓ line\n" })).status === 204, "local: unicode text is fine");
check(read(phoneLog) === "phone line\n", "public: log written to .debug/phone-log.txt");
check((await send(pp, "/.debug/phone-log.txt")).status === 404, "public: the saved log isn't served");

// --- rate limits: a script posting logs in a loop is cut off ------------------------------------
const rl = tetherServer({ root });
const rp = await listen(rl);
let refused = 0;
for (let i = 0; i < 130; i++) {
  const r = await send(rp, "/__log", { method: "POST", headers: { "X-Tether-Log": "1", "Content-Type": "text/plain" }, body: "x\n" });
  if (r.status === 429) refused++;
}
check(refused >= 5, `rate limit: log posts past the limit are refused (${refused})`);
check((await send(rp, "/__log", { method: "POST", headers: { "X-Tether-Log": "1", "Content-Type": "text/plain" }, body: "x\n" })).headers["retry-after"] === "60", "rate limit: says when to retry");
await new Promise((r) => rl.close(r));

await new Promise((r) => local.close(r));
await new Promise((r) => pub.close(r));
for (const l of links) { try { unlinkSync(l); } catch { /* not made */ } }
rmSync(root, { recursive: true, force: true });
rmSync(outside, { recursive: true, force: true });

console.log(`${ok} passed, ${bad} failed`);
process.exit(bad ? 1 : 0);
