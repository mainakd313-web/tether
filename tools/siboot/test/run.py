#!/usr/bin/env python3
"""Tests Tether's helper end to end: tether.sh run by dash as a-Shell runs `curl ... | sh -s <tap>`, the helper it
downloads (tether.py), the siboot build that one puts in place, and that build's real page server and App, with Apple,
the download and the install stood in for (fake_siboot.py). The a-Shell commands are stand-ins too: curl, openurl,
isForeground, and an internalbrowser that asks siboot for its state as its page does.

    SIBOOT_SRC=/path/to/siboot/ashell python3 tools/siboot/test/run.py [scenario ...]

Needs dash and Python 3 with `cryptography` (siboot needs it). All scenarios run at once: about half a minute."""

import concurrent.futures
import hashlib
import http.server
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER, SCRIPT = os.path.join(HERE, "..", "tether.py"), os.path.join(HERE, "..", "tether.sh")
SRC = os.environ["SIBOOT_SRC"]

NORMAL = "serving download app_ids app_ids capability install quit"
READY, RENEWED, NOT_YET = "Tether is ready", "Tether is renewed", "Tether is not ready yet"
# scenario: (the steps fake_siboot logged, the title of the last page shown, whether Tether was opened, words that must
# be in that page)
EXPECT = {
    "normal": (NORMAL, READY, True, "It opens until"),
    "nosiboot": (NORMAL, READY, True, ""),                                  # siboot was never installed here
    "oldsiboot": (NORMAL, READY, True, ""),                                 # an older one was
    "blocked": (NORMAL, READY, True, ""),                                   # the first host of siboot is blocked
    "offline": (NORMAL, READY, True, ""),                                   # every host is, and siboot is here
    "nothing": ("", NOT_YET, False, "siboot could not be downloaded"),      # every host is, and it is not
    "slowstart": (NORMAL, READY, True, ""),
    "busy": (NORMAL, READY, True, ""),
    "noappid": ("serving download app_ids install app_ids app_ids capability install quit", READY, True, ""),
    "newappid": ("serving download app_ids app_ids capability install confirmed quit", READY, True, ""),
    "refuse": (NORMAL, READY, True, "Apple Health could not be turned on this time: Apple refused HEALTHKIT"),
    "appleout": ("serving download app_ids install quit", READY, True, "Apple Health could not be turned on"),
    "copy": ("serving download download-copy app_ids app_ids capability install quit", READY, True, ""),
    "stuck": ("serving download download-copy app_ids app_ids capability install quit", READY, True, ""),
    "nodownload": ("serving download download-copy download refresh quit", RENEWED, True, "DNS lookup failed"),
    "paused": ("serving download app_ids app_ids capability install install quit", READY, True, ""),
    "installfails": ("serving download app_ids app_ids capability install install refresh quit", RENEWED, True,
                     "Couldn&#x27;t reach this iPhone"),
    "allfails": ("serving download app_ids app_ids capability install install refresh quit", NOT_YET, False, "Loopback"),
    "never": ("serving download app_ids app_ids capability install install quit", NOT_YET, False, "Loopback"),
    "trust": (NORMAL, READY, False, "VPN &amp; Device Management"),
    "cancel": (NORMAL, NOT_YET, False, "Install cancelled"),
    "quitearly": (None, NOT_YET, False, "siboot was closed"),
    "crash": ("", NOT_YET, False, "siboot could not start (RuntimeError: no such luck)"),
    "noquit": (NORMAL, READY, True, ""),
    "blank": (NORMAL, READY, True, ""),                                     # the page of siboot never shows
    "blankonce": (NORMAL, READY, True, ""),                                 # it does the second time
    "signin": ("serving download signin signed app_ids app_ids capability install quit", READY, True, ""),
    "signinblank": ("serving download signin signed app_ids app_ids capability install quit", READY, True, ""),
    "loopback": ("serving download app_ids app_ids capability install loopback quit", READY, True, ""),
    "stale": ("", "Nothing was changed", False, "20 minutes ago"),          # the tap waited behind siboot
    "served": ("", None, False, ""),                                        # an earlier run served it
    "servedahead": (NORMAL, READY, True, ""),                               # one did while the clock was days ahead
    "cut": (NORMAL, READY, True, ""),                                       # the new helper came cut short
    "nohelper": (NORMAL, READY, True, ""),                                  # it did not come, the last one is here
}

CURL = """#!/usr/bin/env python3
import os, shutil, sys
args = sys.argv[1:]
url, out = args[-1], args[args.index("-o") + 1]
scenario = os.environ["TETHER_SCENARIO"]
if not url.endswith("/tether.py") or scenario == "nohelper":
    sys.exit(6)
text = open(os.environ["TETHER_HELPER"]).read()
if scenario == "cut":
    text = text[:len(text) // 2]
open(out, "w").write(text)
"""
OPENURL = """#!/bin/sh
echo "$@" >> "$TETHER_OPENED"
"""
FOREGROUND = """#!/bin/sh
[ ! -s "$TETHER_OPENED" ]
"""
BROWSER = """#!/usr/bin/env python3
import json, os, subprocess, sys, time, urllib.request
what, folder, scenario = sys.argv[1], os.environ["TETHER_PAGES"], os.environ["TETHER_SCENARIO"]
n = len(os.listdir(folder))
name = os.path.join(folder, "%03d" % n)
if not what.startswith("http"):
    open(name, "w").write(open(what).read())
    sys.exit(0)
open(name, "w").write("siboot " + what)
nth = sum(open(os.path.join(folder, f)).read().startswith("siboot ") for f in os.listdir(folder))
if scenario == "blank" or (scenario in ("blankonce", "signinblank") and nth == 1):
    sys.exit(0)
if os.fork():
    sys.exit(0)
os.setsid()
for fd in (0, 1, 2):
    os.close(fd)
def ask(path, body=None):
    r = urllib.request.Request(what + path, data=body and json.dumps(body).encode(), headers={
        "User-Agent": "Mozilla/5.0 (iPhone)", "Content-Type": "application/json"})
    return json.loads(urllib.request.urlopen(r, timeout=5).read())
misses, since = 0, 0
while misses < 20 and len(os.listdir(folder)) == n + 1:
    time.sleep(0.4)
    try:
        q = ask("api/state").get("question") or {}
        misses = 0
        if q.get("kind") == "signin":
            since = since or time.time()
            if time.time() - since > 1:
                ask("api/action", {"action": "answer", "id": q["id"], "value": {"email": "a@b.c", "password": "x"}})
    except Exception:
        misses += 1
"""


def build():
    """A siboot build with fake_siboot.py as its command: its bytes and its SHA-256."""
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "siboot.zip")
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
            for root, dirs, files in os.walk(os.path.join(SRC, "siboot")):
                dirs[:] = [x for x in dirs if x != "__pycache__"]
                for name in files:
                    p = os.path.join(root, name)
                    inside = os.path.relpath(p, SRC)
                    z.write(os.path.join(HERE, "fake_siboot.py") if inside == "siboot/command.py" else p, inside)
        with open(path, "rb") as f:
            data = f.read()
    return data, hashlib.sha256(data).hexdigest()


ZIP, SHA = build()


class Site(http.server.BaseHTTPRequestHandler):
    """Where siboot is published."""

    def do_GET(self):
        body = {"/ok/ashell/install.sh": b"#!/bin/sh\nSHA256=%s\nVERSION=9\n" % SHA.encode(),
                "/ok/ashell/bin/siboot.zip": ZIP}.get(self.path)
        self.send_response(200 if body else 404)
        self.send_header("Content-Length", str(len(body or b"")))
        self.end_headers()
        self.wfile.write(body or b"")

    def log_message(self, *a):
        pass


def place(home, data, sha):
    """siboot installed in `home`, as its install line leaves it."""
    app = os.path.join(home, "Documents", ".siboot", "app")
    os.makedirs(app)
    os.makedirs(os.path.join(home, "Documents", "bin"), exist_ok=True)
    name = "siboot-%s.zip" % sha[:16]
    with open(os.path.join(app, name), "wb") as f:
        f.write(data)
    with open(os.path.join(app, "current"), "w") as f:
        f.write(name)
    shutil.copy(os.path.join(HERE, "fake_siboot.py"), os.path.join(home, "Documents", "bin", "siboot"))


def play(scenario, site):
    """What a scenario left: (steps, pages, opened, terminal, notes, seconds, whether the helper was kept)."""
    d = tempfile.mkdtemp(prefix="tether-%s-" % scenario)
    try:
        home, bins, pages = (os.path.join(d, n) for n in ("home", "bin", "pages"))
        mine = os.path.join(home, "Documents", ".tether")
        for path in (os.path.join(home, "Documents"), bins, pages):
            os.makedirs(path)
        for name, text in (("curl", CURL), ("openurl", OPENURL), ("isForeground", FOREGROUND),
                           ("internalbrowser", BROWSER)):
            with open(os.path.join(bins, name), "w") as f:
                f.write(text)
            os.chmod(os.path.join(bins, name), 0o755)
        # The waits are shortened: what is tested is what comes after them.
        with open(HELPER) as f:
            text = f.read()
        quick = re.sub(r"(?m)^SLOW_DOWNLOAD, SLOW_APPLE, SLOW_INSTALL = .*", "SLOW_DOWNLOAD, SLOW_APPLE, SLOW_INSTALL = 4, 20, 20",
                       re.sub(r"(?m)^    WAIT = 8 ", "    WAIT = 2 ", text))
        assert quick.count(" = 4, 20, 20") == 1 and quick.count("    WAIT = 2 ") == 1
        helper = os.path.join(d, "tether.py")
        with open(helper, "w") as f:
            f.write(quick)
        if scenario not in ("nosiboot", "nothing", "oldsiboot"):
            place(home, ZIP, SHA)
        elif scenario == "oldsiboot":
            place(home, b"an older build", "0" * 64)
        if scenario in ("cut", "nohelper"):
            os.makedirs(mine)
            shutil.copy(helper, os.path.join(mine, "tether.py"))
        tap = int(time.time())
        if scenario == "stale":
            tap -= 20 * 60
        if scenario in ("served", "servedahead"):
            os.makedirs(mine)
            with open(os.path.join(mine, "served"), "w") as f:
                f.write("%d\n" % (tap + (5 if scenario == "served" else 3 * 86400)))
        base = {"blocked": "http://127.0.0.1:9 " + site + "/ok", "offline": "http://127.0.0.1:9 " + site + "/no",
                "nothing": "http://127.0.0.1:9 " + site + "/no"}.get(scenario, site + "/ok")
        env = dict(os.environ, HOME=home, TERM_PROGRAM="a-Shell", APPNAME="a-Shell-mini", APPVERSION="2.5.1",
                   PATH=bins + ":" + os.environ["PATH"], SIBOOT_BASE=base, SIBOOT_DEVICE="127.0.0.1:9",
                   SIBOOT_IOS="27.2", TETHER_SCENARIO=scenario, TETHER_LOG=os.path.join(d, "log"),
                   TETHER_OPENED=os.path.join(d, "opened"), TETHER_PAGES=pages, TETHER_HELPER=helper)
        started = time.time()
        with open(SCRIPT, "rb") as f:
            p = subprocess.Popen(["dash", "-s", str(tap)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, env=env, cwd=d, start_new_session=True)
            wake = threading.Event()

            def go_on():        # a-Shell comes back to the front some seconds after iOS stopped it
                while not wake.wait(5):
                    try:
                        os.killpg(p.pid, signal.SIGCONT)
                    except OSError:
                        return
            threading.Thread(target=go_on, daemon=True).start()
            try:
                out = p.communicate(f.read(), timeout=100)[0].decode()
            except subprocess.TimeoutExpired:
                os.killpg(p.pid, signal.SIGKILL)
                out = p.communicate()[0].decode() + "\n(still running after 100 seconds)"
            wake.set()

        def read(name):
            try:
                with open(os.path.join(d, name)) as f:
                    return f.read()
            except OSError:
                return ""
        shown = [read(os.path.join("pages", n)) for n in sorted(os.listdir(pages))]
        return {"steps": " ".join(json.loads(l)[0] for l in read("log").splitlines()), "pages": shown,
                "opened": read("opened").split(), "out": out, "notes": read("home/Documents/Tether install log.txt"),
                "seconds": time.time() - started, "kept": os.path.isfile(os.path.join(mine, "tether.py"))}
    finally:
        shutil.rmtree(d, ignore_errors=True)


def title(page):
    return "siboot" if page.startswith("siboot ") else page.split("<h1>")[-1].split("</h1>")[0]


def wrong(scenario, r):
    """What is not as it should be."""
    steps, last, opens, words = EXPECT[scenario]
    titles = [title(p) for p in r["pages"]]
    bad = []
    if steps is not None and r["steps"] != steps:
        bad.append("steps: %s" % r["steps"])
    if (titles[-1] if titles else None) != last:
        bad.append("last page: %s" % (titles[-1] if titles else None))
    if r["pages"] and words not in r["pages"][-1]:
        bad.append("not on the last page: %s" % words)
    # It tells Tether until when it opens now: siboot installed or refreshed it a moment ago, for 7 days.
    told = [re.fullmatch(r"tether-fit3://siboot\?done=(\d+)", o) for o in r["opened"]]
    if len(told) != (1 if opens else 0) or not all(
            m and 0 <= time.time() + 7 * 86400 - int(m.group(1)) < 300 for m in told):
        bad.append("opened: %s" % r["opened"])
    if not r["kept"]:
        bad.append("the helper was not kept")
    text = " ".join(r["out"].split())
    if scenario == "served" and "served already" not in text:
        bad.append("said nothing of the tap that was served")
    if scenario == "oldsiboot" and "siboot 2" not in text:
        bad.append("did not say that siboot was brought up to date")
    wants = {"blank": ["Working on Tether", "siboot", "siboot", "siboot", "Working on Tether"],
             "blankonce": ["Working on Tether", "siboot", "siboot", READY],
             "signinblank": ["Working on Tether", "siboot", "siboot", READY],
             "normal": ["Working on Tether", "siboot", READY]}.get(scenario)
    if wants and titles[:len(wants)] != wants:
        bad.append("pages: %s" % titles)
    if "@" in r["notes"]:
        bad.append("an address in the notes")
    return bad


def main():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    site = "http://127.0.0.1:%d" % server.server_address[1]
    names = sys.argv[1:] or list(EXPECT)
    failed = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        for name, r in zip(names, pool.map(lambda n: play(n, site), names)):
            bad = wrong(name, r)
            print("%-5s%-13s%5.1f s" % ("FAIL" if bad else "ok", name, r["seconds"]))
            if bad or os.environ.get("SHOW"):
                failed += bool(bad)
                print("\n".join("  " + b for b in bad))
                print("  pages: %s" % [title(p) for p in r["pages"]])
                print("\n".join("  | " + l for l in (r["out"] + "\n--notes--\n" + r["notes"]).splitlines()[-60:]))

    # The script alone, outside a-Shell: it says where it runs, and writes nothing.
    with tempfile.TemporaryDirectory() as d, open(SCRIPT, "rb") as f:
        env = {k: v for k, v in os.environ.items() if k != "TERM_PROGRAM"}
        out = subprocess.run(["dash"], stdin=f, capture_output=True, env=dict(env, HOME=d)).stdout.decode()
        if not out.startswith("This runs in a-Shell mini") or os.listdir(d):
            failed += 1
            print("FAIL outside a-Shell: %s" % out)
        else:
            print("ok   outside a-Shell")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
