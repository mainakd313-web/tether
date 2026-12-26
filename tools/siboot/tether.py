"""Installs, updates and renews Tether with siboot (https://github.com/FrizzleM/siboot), from one tap. The button on
Tether's web page and the ones in Tether (Version, Apple Health) run it in a-Shell mini, through tether.sh, with
the moment of the tap (Unix seconds) as its argument.

An app signed with a free Apple Account opens for 7 days. By hand, renewing or updating it takes eight taps in
siboot, and Apple Health takes more: an app gets the HealthKit entitlement only when HealthKit is on for its App
ID before it is signed. This starts siboot as the siboot command does and, from a thread, asks the siboot that
runs for what its page would ask after these taps (web.py, action):

  Install > Custom .ipa > the Tether link > Get         custom_link
  Tools > Entitlements > the Tether App ID > HealthKit  app_ids, then capabilities
  Install                                               install
  My apps > Refresh                                     refresh (only when the install did not work)

It talks only to the siboot on this iPhone (127.0.0.1, with the key siboot keeps in ~/Documents/.siboot/running),
as `siboot refresh` does from another window (main.py, Running). The rest is the work of siboot itself, shown on
its page, which answers what siboot asks (a sign-in, Loopback) as usual; only the "Use an App ID?" of an install
is answered here, as the tap asked for that install.

What went wrong on a real iPhone, and what this does about it:
- siboot itself is brought up to date first, as its own install line does it. Since 25 December 2026 Apple refuses
  the sign-in of older ones, and an old one may be all that is there.
- a-Shell runs one command at a time, so a tap made while a siboot was still open waited behind it, with nothing
  to see. At the end this quits siboot, so the next tap starts at once; a tap that waited more than 15 minutes, or
  that an earlier run has already served, is skipped.
- The page of siboot can come up blank: a-Shell loads it once, and again only as it comes back to the front, when
  the listener of siboot may be gone (iOS takes the sockets of a stopped app). This sees whether the page asks
  siboot for anything, and shows it again when it does not. The install itself needs no page.
- A step that fails is tried once more: turning Loopback on in WireGuard stops a-Shell in the middle of one.
- However it ends, a page of this helper says so in words, from a file, so it needs no listener. When all went
  well Tether opens too.

What it did goes to ~/Documents/Tether install log.txt as well (On My iPhone > a-Shell mini in the Files app),
with no email address in it."""

import hashlib
import html
import http.client
import json
import os
import re
import runpy
import ssl
import subprocess
import sys
import textwrap
import threading
import time
import urllib.request

TETHER = "app.tether.fit3"
# The newest build, and the copy of it on the host of Tether's web page, for networks that block GitHub's downloads.
LINKS = ("https://github.com/mainakd313-web/tether/releases/latest/download/Tether.ipa",
         "https://mainakd313-web.github.io/tether/Tether.ipa")
# Opens Tether when all is well, with the moment until which it opens now (Unix seconds; 1 when that is not known): the
# Refresh of siboot leaves the app as it is, so Tether cannot see its new end by itself.
OPEN = "tether-fit3://siboot?done=%d"
# Where siboot is published (its update.py, bases): jsDelivr where raw.githubusercontent.com is blocked.
SIBOOT_FROM = os.environ.get("SIBOOT_BASE") or " ".join(
    ["https://raw.githubusercontent.com/FrizzleM/siboot/main"] +
    ["https://%s.jsdelivr.net/gh/FrizzleM/siboot@main" % host for host in ("cdn", "fastly", "gcore")])
HEALTHKIT = "HEALTHKIT"
DOCS = os.path.join(os.path.expanduser("~"), "Documents")
SIBOOT = os.path.join(DOCS, "bin", "siboot")
HOME = os.path.join(DOCS, ".siboot")
RUNNING = os.path.join(HOME, "running")
MINE = os.path.join(DOCS, ".tether")
# The pages of this helper, in turn: a page that replaces another has another address, so the browser reads it anew.
PAGES = [os.path.join(MINE, "page1.html"), os.path.join(MINE, "page2.html")]
# Until when taps are served (Unix seconds): the start of the last run, then its end when it went well.
SERVED = os.path.join(MINE, "served")
NOTES = os.path.join(DOCS, "Tether install log.txt")
# A tap older than this waited behind a running siboot: skipped rather than run by surprise.
STALE = 15 * 60
# Polls without an answer before giving up: siboot stopped. Counted in polls, not seconds, because iOS stops
# a-Shell (and this with it) while another app is in front, such as WireGuard to turn Loopback on.
LOST = 240
# The first answer may take longer: siboot can wait for Return first (its first start, Local Network).
FIRST = 1200
# Seconds with a-Shell in front and nothing new from siboot, with no question open, before a step is ended.
SLOW_DOWNLOAD, SLOW_APPLE, SLOW_INSTALL = 60, 240, 300
COLUMNS = 34
# The question siboot asks before an install makes a new App ID (app.py, install_run).
APP_ID_QUESTION = "Use an App ID?"

stop = threading.Event()        # siboot has quit
doing = ["starting"]            # the step under way, for the report
result = {}                     # what to say at the end (finish)
finishing = threading.Lock()


# ------------------------------------------------------------ words

def plain(text):
    """`text` without an email address (the Apple Account) or an identifier of the iPhone."""
    text = re.sub(r"\S+@\S+", "(email)", str(text))
    return re.sub(r"\b[0-9A-Fa-f]{8}-?[0-9A-Fa-f]{16,}\b", "(id)", text)


def note(text):
    """A line for the notes file. Never fails."""
    try:
        with open(NOTES, "a", encoding="utf-8") as f:
            f.write("%s  %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), plain(text)))
    except OSError:
        pass


def say(text):
    """Lines for the a-Shell window, 34 columns at most, as siboot writes them, and for the notes. Never fails."""
    note(text)
    try:
        for line in textwrap.wrap("Tether: " + plain(text), COLUMNS) or [""]:
            print(line, flush=True)
    except (OSError, ValueError):
        pass


def step(text):
    """The step that starts now, said and kept for the report."""
    doing[0] = text
    say(text[:1].upper() + text[1:] + ".")
    if browser.mine:
        browser.show_mine()


def when(moment):
    """A Unix time as people say it: Saturday 2 January at 14:05."""
    t = time.localtime(moment)
    return "%s %d %s at %s" % (time.strftime("%A", t), t.tm_mday, time.strftime("%B", t), time.strftime("%H:%M", t))


# ------------------------------------------------------------ a-Shell

def run(*command, most=10):
    """The exit status of an a-Shell command, run through subprocess by name as siboot does, in `most` seconds; None
    outside a-Shell."""
    if os.environ.get("TERM_PROGRAM") != "a-Shell":
        return None
    try:
        return subprocess.run(list(command), stdin=subprocess.DEVNULL, capture_output=True, timeout=most).returncode
    except (OSError, subprocess.SubprocessError):
        return None


LOOK = """<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Tether</title><style>
:root{color-scheme:light dark;--paper:#eef1f5;--card:#fff;--ink:#18202c;--soft:#5d6777;--lead:%s}
@media(prefers-color-scheme:dark){:root{--paper:#000;--card:#1a1f27;--ink:#e9edf3;--soft:#9aa4b4;--lead:%s}}
*{box-sizing:border-box}body{margin:0;background:var(--paper);color:var(--ink);
font:400 17px/1.45 -apple-system,system-ui,sans-serif;-webkit-text-size-adjust:100%%;overflow-wrap:break-word}
main{max-width:34rem;margin:0 auto;padding:28px 16px 40px}h1{font-size:28px;line-height:1.15;margin:0 0 12px}
h1::before{content:"";display:block;width:44px;height:6px;border-radius:3px;background:var(--lead);margin-bottom:16px}
p{margin:0 0 12px}section{background:var(--card);border-radius:18px;padding:16px 18px;margin-top:16px}
h2{font-size:18px;margin:0 0 8px}ol{margin:0;padding-left:1.3em}li{margin:0 0 8px}
details,footer{margin-top:20px;color:var(--soft);font-size:13px}
pre{white-space:pre-wrap;font:12px/1.4 ui-monospace,monospace}
</style></head><body><main>%s</main></body></html>
"""


def show(title, lines, steps=(), steps_title="What to do", detail="", good=True):
    """A page of this helper in the browser of a-Shell: a file, so it shows whether siboot runs or not. Whether it was
    asked to show (nobody can tell whether it does)."""
    lead = ("#1b9a69", "#2fbf86") if good else ("#c2570c", "#fbbf24")
    body = "<h1>%s</h1>" % html.escape(title) + "".join("<p>%s</p>" % html.escape(plain(l)) for l in lines)
    if steps:
        body += "<section><h2>%s</h2><ol>%s</ol></section>" % (
            html.escape(steps_title), "".join("<li>%s</li>" % html.escape(plain(s)) for s in steps))
    if detail:
        body += "<details open><summary>Details, for a screenshot</summary><pre>%s</pre></details>" % (
            html.escape(plain(detail)))
    # So a page left from an earlier day is not taken for a new answer.
    body += "<footer>%s</footer>" % html.escape(when(time.time()))
    PAGES.reverse()
    try:
        os.makedirs(MINE, exist_ok=True)
        with open(PAGES[0], "w", encoding="utf-8") as f:
            f.write(LOOK % (lead + (body,)))
    except OSError:
        return False
    return run("internalbrowser", PAGES[0]) == 0


class Browser:
    """The page of siboot in the browser of a-Shell: whether it is alive (it asks siboot for its state every second
    or so, every five while hidden), and shown again when it is not. a-Shell says its browser opened even when it
    did not, so only what the page asks for tells."""

    WAIT = 8        # seconds for a page that was just shown, or that iOS had stopped, to ask for something
    TRIES = 2

    def __init__(self):
        self.seen = 0.0                 # when the page last asked siboot for something
        self.since = 0.0                # when it was last given a chance to
        self.looked = 0.0               # when `look` last ran
        self.tries = 0
        self.expected = True            # it should be alive now: it just started, or a-Shell came back
        self.mine = True                # the page of this helper shows instead
        self.asked = None               # the question it was last shown again for
        self.told = None                # the question the page of this helper tells about

    def watch(self):
        """Sees every request of the page, in the server of siboot (this runs in the same Python)."""
        handler = getattr(sys.modules.get("siboot.web"), "Handler", None)
        get = getattr(handler, "do_GET", None)
        if get is None or getattr(get, "tether", False):
            return get is not None

        def do_GET(request):
            if "Mozilla" in (request.headers.get("User-Agent") or ""):
                self.seen = time.time()
            get(request)

        do_GET.tether = True
        handler.do_GET = do_GET
        return True

    def look(self, s):
        """Called with each state read: shows the page again when it should be there and is not."""
        now = time.time()
        if not self.looked:             # siboot has just started, and shows its page itself
            self.mine = False
        if now - self.looked > 4:       # or iOS stopped a-Shell meanwhile, which loads the page again as it comes back
            self.since, self.tries, self.expected = now, 0, not self.mine
        self.looked = now
        if not self.watch() or s.get("pairing"):        # a pairing plays its Picture in Picture in the page
            return
        if self.expected and self.seen > self.since:
            note("the page of siboot shows")
            self.expected = self.mine = False
        q = s.get("question")
        q = q.get("id") if isinstance(q, dict) else None
        if q is not None and q != self.asked and now - self.seen > self.WAIT and now - self.since > self.WAIT:
            self.asked, self.expected, self.tries = q, True, 0      # it waits for an answer, on a page nobody sees
        elif self.mine and self.told not in (None, q):
            self.show_mine()            # answered
        if not self.expected or now - self.since < self.WAIT:
            return
        if self.tries < self.TRIES:
            self.tries += 1
            self.since = now
            note("the page of siboot does not show: showing it again (%d)" % self.tries)
            spot = where()
            if spot is not None:
                run("internalbrowser", "http://127.0.0.1:%d/%s/" % spot)
        else:
            self.mine, self.expected, self.told = True, False, q
            note("the page of siboot stays blank: going on without it")
            self.show_mine(s.get("question") if q is not None else None)

    def show_mine(self, question=None):
        """What happens now, on a page of this helper: before the page of siboot is there, and while it stays blank."""
        if question is None:
            self.told = None
            show("Working on Tether", ["Now: %s." % doing[0],
                                       "Stay here. Tether opens by itself when it is ready, usually in 1 to 3 minutes."])
        elif question.get("kind") in ("loopback", "connection"):
            show("Turn on Loopback", ["siboot cannot reach this iPhone yet."],
                 ["Open WireGuard and turn on Loopback. If it is on, turn it off and on again.",
                  "Check that Wi-Fi is on.",
                  "Come back to a-Shell mini. It goes on by itself."], good=False)
        else:
            show("siboot needs an answer", [
                "It asks: %s. Its page does not show, though." % (question.get("title") or "a question")],
                ["Swipe a-Shell mini away in the app switcher.", AGAIN], good=False)


AGAIN = "Tap the button again, on Tether\u2019s web page or in Tether."
browser = Browser()


# ------------------------------------------------------------ siboot

class Stopped(Exception):
    """Why the steps stopped, in the words of siboot or of this helper. `guide`: what to do, when siboot says."""

    def __init__(self, why, guide=None):
        super().__init__(why)
        self.guide = guide if isinstance(guide, dict) else None


class Closed(Stopped):
    """siboot was quit."""

    def __init__(self):
        super().__init__("siboot was closed before Tether was ready.")


def cancelled(e):
    """Whether the person ended it (a popup closed, Cancel tapped)."""
    return isinstance(e, Closed) or str(e).rstrip(" .").lower().endswith("cancelled")


def pause(seconds):
    """Waits. Raises Closed once siboot has quit."""
    if stop.wait(seconds):
        raise Closed()


def where():
    """(port, key) of the siboot that runs, as it saved them; None before it saved them."""
    try:
        with open(RUNNING, encoding="utf-8") as f:
            parts = f.read().split()
        if len(parts) == 2 and len(parts[1]) == 32:
            return int(parts[0]), parts[1]
    except (OSError, ValueError):
        pass
    return None


def ask(path, body=None):
    """The JSON answer of siboot to a GET of `path` on its page, or to a POST of `body`; None when none came."""
    spot = where()
    if spot is None:
        return None
    port, key = spot
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    try:
        if body is None:
            c.request("GET", "/%s/%s" % (key, path))
        else:
            c.request("POST", "/%s/%s" % (key, path), json.dumps(body).encode(),
                      {"Content-Type": "application/json"})
        r = c.getresponse()
        data = r.read()
        if r.status != 200:
            return None
        value = json.loads(data)
        return value if isinstance(value, dict) else None
    except (OSError, ValueError, http.client.HTTPException):
        return None
    finally:
        c.close()


def state(most=LOST):
    """The state of siboot, as its page reads it. Raises Closed once siboot quit, Stopped once it stopped answering."""
    lost = 0
    while True:
        s = ask("api/state")
        if s is not None:
            browser.look(s)
            return s
        lost += 1
        if lost >= most:
            raise Stopped("siboot did not start." if most == FIRST else "siboot stopped answering.")
        pause(0.5)


def act(request):
    """Asks siboot for one action, again while it is busy with work of its own (its page loading something).
    Raises Stopped when siboot refuses it."""
    lost = 0
    while True:
        r = ask("api/action", request)
        if r is not None and r.get("ok") is True:
            return
        why = str((r or {}).get("message") or "")
        if r is not None and "busy" not in why.lower():
            raise Stopped(why or "siboot refused %s." % request.get("action"))
        lost += 1
        if lost >= LOST:
            raise Stopped("siboot stayed busy." if r is not None else "siboot stopped answering.")
        pause(1)
        questions(state())


answered = set()


def questions(s):
    """Answers the "Use an App ID?" of an install (the tap asked for that install) and says once which other
    question siboot waits for on its page (a sign-in, Loopback), which the person answers there. Whether one waits."""
    q = s.get("question")
    if not isinstance(q, dict):
        return False
    if q.get("id") in answered:
        return True
    answered.add(q.get("id"))
    title = str(q.get("title") or "")
    if q.get("kind") == "confirm" and title == APP_ID_QUESTION:
        say("siboot needs one of your App IDs for Tether: taking it.")
        ask("api/action", {"action": "answer", "id": q.get("id"), "value": True})
        return True
    say("siboot asks you something on its page (%s). Answer it there, then wait." % (title or "a question"))
    return True


def follow(read, cancel, slow):
    """Follows what siboot does until `read(state)` says how it ended (anything but None), and returns that. Ended
    with `cancel` when nothing new comes for `slow` seconds, a-Shell in front and nothing waiting for the person: a
    download that stalls would keep siboot busy for 20 minutes."""
    last, quiet = None, 0.0
    while True:
        before = time.time()
        pause(0.5)
        s = state()
        waits = questions(s)
        ended = read(s)
        if ended is not None:
            return ended
        now = json.dumps([s.get("task"), s.get("run"), s.get("pairing")], sort_keys=True)
        if waits or s.get("pairing") or now != last:
            last, quiet = now, 0.0
            continue
        quiet += min(time.time() - before, 2.0)
        if quiet >= slow:
            ask("api/action", {"action": cancel})
            raise Stopped("siboot got no further for %d seconds." % slow)


def task(tool, slow):
    """The task siboot runs for `tool` (set before its action was answered), once it ended: its result.
    A popup it shows meanwhile (a sign-in) is answered on its page. Raises Stopped with its error."""
    def read(s):
        t = s.get("task")
        if not isinstance(t, dict) or t.get("tool") != tool:
            return {}       # closed on the page before it was read here: it ended, and what follows finds out how
        return None if t.get("running") else t

    t = follow(read, "cancel_task", slow)
    if t.get("error"):
        raise Stopped(str(t["error"]))
    return str(t.get("result") or "")


def mine(s):
    """What siboot remembers of the Tether it installed, the latest first."""
    found = [e for e in s.get("installed") or [] if isinstance(e, dict) and e.get("original_id") == TETHER]
    return sorted(found, key=lambda e: e.get("installed_at") or 0, reverse=True)


# ------------------------------------------------------------ siboot itself, brought up to date

def by_python(url, most):
    """The bytes of `url`, in `most` seconds. Raises what went wrong."""
    context = ssl.create_default_context()
    if not context.cert_store_stats().get("x509_ca"):
        import certifi      # as siboot does (http.py)
        context.load_verify_locations(certifi.where())
    until, data = time.time() + most, b""
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8"}), timeout=10,
                                context=context) as r:
        while True:
            piece = r.read1(1 << 16)
            if not piece:
                return data
            data += piece
            if time.time() > until or len(data) > 1 << 25:
                raise OSError("it took too long")


def by_curl(url, most):
    """The same, with the curl of a-Shell, as the install line of siboot does it."""
    part = os.path.join(MINE, "part")
    try:
        run("curl", "-fsSL", "--connect-timeout", "10", "--max-time", str(most), "-o", part, url, most=most + 5)
        with open(part, "rb") as f:
            return f.read()
    finally:
        try:
            os.remove(part)
        except OSError:
            pass


def forget_siboot():
    """Lets go of the modules of siboot that this Python has loaded: a-Shell keeps them from one run to the next."""
    for name in [m for m in sys.modules if m == "siboot" or m.startswith("siboot.")]:
        del sys.modules[name]


def installed_siboot():
    """The SHA-256 of the siboot that is installed (its update.py, current); "" when there is none."""
    try:
        with open(os.path.join(HOME, "app", "current"), encoding="utf-8") as f:
            name = f.read().strip()
        with open(os.path.join(HOME, "app", name), "rb") as f:
            return hashlib.sha256(f.read()).hexdigest() if os.path.isfile(SIBOOT) else ""
    except OSError:
        return ""


def place_siboot(data, sha256):
    """A siboot build put in place by its own update.py, as its install line does it (ashell/install.sh, check.py)."""
    part = os.path.join(HOME, "tether-%s.zip" % sha256[:16])
    os.makedirs(HOME, exist_ok=True)
    with open(part, "wb") as f:
        f.write(data)
    forget_siboot()
    sys.path.insert(0, part)
    try:
        from siboot import update
        say("siboot %s is in place." % update.place(part, sha256))
    finally:
        sys.path.remove(part)
        forget_siboot()
        os.remove(part)


def update_siboot():
    """The newest siboot in place of the one here: the build whose SHA-256 its install line carries. Goes on with
    the one that is here when none can be had."""
    have = installed_siboot()
    for way in (by_python, by_curl):
        for base in SIBOOT_FROM.split():
            host = base.split("/")[2]
            try:
                m = re.search(rb"^SHA256=([0-9a-fA-F]{64})\s*$", way(base + "/ashell/install.sh", 20), re.M)
                if m is None:
                    raise OSError("its install line names no build")
                want = m.group(1).decode().lower()
                if want == have:
                    note("siboot is the newest one")
                    return
                say("getting the newest siboot from %s." % host)
                data = way(base + "/ashell/bin/siboot.zip", 120)
                if hashlib.sha256(data).hexdigest() != want:
                    raise OSError("that is not the build its install line names")
                place_siboot(data, want)
                return
            except Exception as e:      # whatever it is, the next host may do
                note("no siboot from %s (%s): %s: %s" % (host, way.__name__[3:], type(e).__name__, e))
    say("the newest siboot could not be had." + (" Going on with the one here." if have else ""))


# ------------------------------------------------------------ the steps

def twice(job):
    """`job()`, tried once more when it fails: a step can break because iOS stopped a-Shell in the middle of it."""
    try:
        return job()
    except Stopped as e:
        if cancelled(e):
            raise
        say("%s Trying once more." % e)
    pause(3)
    return job()


def download():
    """The newest Tether, kept by siboot as its Custom .ipa: from GitHub, else the copy, else GitHub once more."""
    why = None
    for link in LINKS + LINKS[:1]:
        try:
            act({"action": "custom_link", "url": link})
            task("install", SLOW_DOWNLOAD)
            if str((state().get("custom") or {}).get("bundle_id") or "") == TETHER:
                return
            raise Stopped("siboot did not keep the Tether download.")
        except Stopped as e:
            if cancelled(e):
                raise
            why = why or e
            note("no Tether from %s: %s" % (link.split("/")[2], e))
    raise why


def install():
    """The Install of siboot, with what it has chosen (the Tether IPA), until it ended: what is left for the person
    to do. Raises Stopped with its error."""
    since = int(time.time()) - 5
    act({"action": "install"})

    def read(s):
        r = s.get("run")
        if not isinstance(r, dict) or r.get("running"):
            return None
        if r.get("error") or r.get("done"):
            return r
        # Its popup was closed on the page before it was read here: the list of what siboot installed says.
        if any((e.get("installed_at") or 0) >= since for e in mine(s)):
            return {"done": {}}
        return {"error": "The install ended without saying how. Check My apps in siboot."}

    r = follow(read, "cancel", SLOW_INSTALL)
    if r.get("error"):
        raise Stopped(str(r["error"]), r.get("guide"))
    return r.get("done") if isinstance(r.get("done"), dict) else {}


def tether_app_id():
    """The Tether App ID, as Tools > Entitlements lists them: the one siboot made for Tether (its identifier
    with the team after it); None when there is none (a free App ID lasts a week)."""
    act({"action": "app_ids"})
    task("entitlements", SLOW_APPLE)
    s = state()
    ids = [a for a in s.get("app_ids") or [] if isinstance(a, dict) and a.get("id")]
    team = str((s.get("account") or {}).get("team") or "")
    for want in ([TETHER + "." + team] if team else []) + [str(e.get("bundle_id") or "") for e in mine(s)]:
        for a in ids:
            if a.get("identifier") == want:
                return a
    for a in ids:
        if str(a.get("identifier") or "").startswith(TETHER + "."):
            return a
    return None


def health(job):
    """(its answer, "") of a step only Apple Health needs, or (None, why) when it failed: not worth stopping for."""
    try:
        return job(), ""
    except Stopped as e:
        if cancelled(e):
            raise
        say("Apple Health stays off for now: %s" % e)
        return None, str(e)


def allow_health():
    """HealthKit on for the App ID of Tether, so the install that follows may use Apple Health: ("", or why it is
    not on; whether the person still has to trust the Apple Account)."""
    step("asking Apple for the App ID of Tether")
    app_id, why = health(tether_app_id)
    trust = False
    if app_id is None and not why:
        # None yet: installing makes it, then HealthKit goes on it and Tether is installed again.
        step("installing Tether once, to make its App ID")
        trust = twice(install).get("trust") is True
        step("finding the new App ID")
        app_id, why = health(tether_app_id)
    if app_id is None:
        return why or "siboot lists no App ID for Tether.", trust
    step("turning on Apple Health for Tether")

    def turn_on():
        act({"action": "capabilities", "app_id": app_id["id"], "capabilities": [HEALTHKIT]})
        return task("entitlements", SLOW_APPLE)

    said, why = health(turn_on)
    if said:
        note(said)
    return why, trust


def renew(why):
    """7 more days for the Tether on this iPhone, when the newest one could not be installed. Raises `why` when that
    does not work either."""
    have = mine(state())
    if not have:
        raise why
    step("renewing the Tether that is on this iPhone")
    try:
        act({"action": "refresh", "bundle_id": have[0].get("bundle_id")})
        task("apps", SLOW_INSTALL)
    except Closed:
        raise
    except Stopped as e:
        note("the refresh did not work either: %s" % e)
        raise why


def steps():
    doing[0] = "starting siboot"    # which shows its page itself: this shows none of its own now
    s = state(FIRST)
    note("siboot %s, iOS %s, %s %s, Python %s" % (
        s.get("version"), s.get("this_ios"), s.get("app_name"), os.environ.get("APPVERSION") or "",
        sys.version.split()[0]))
    kept = [e.get("version") for e in mine(s)]
    note("Tether that siboot installed before: %s" % (kept[0] if kept else "none"))
    short, trust, no_health = None, False, ""
    try:
        step("getting the newest Tether")
        download()
        no_health, trust = allow_health()
        step("installing Tether")
        trust = twice(install).get("trust") is True or trust
    except Stopped as e:
        if cancelled(e):
            raise
        renew(e)
        short = str(e)
    have = mine(state())
    end = have[0].get("expires") if have else 0
    known = isinstance(end, int) and end > time.time()
    until = " It opens until %s." % when(end) if known else ""
    if short:
        result.update(good=True, title="Tether is renewed", lines=[
            "The Tether on this iPhone goes on for 7 more days.%s" % until,
            "The newest version did not install, though: %s" % short,
            "Tap the button again later to get it."])
    else:
        result.update(good=True, title="Tether is ready", lines=["The newest Tether is installed.%s" % until])
    if no_health:
        result["lines"].append("Apple Health could not be turned on this time: %s" % no_health)
    if trust:
        result.update(open=False, steps=[
            "Open Settings, then General, then VPN & Device Management.",
            "Tap your Apple Account there, then Trust.",
            "Open Tether from the Home Screen."], steps_title="One more step")
    else:
        result.update(open=OPEN % (end if known else 1))
        result["lines"].append("Tether opens by itself now. If not, open it from the Home Screen.")


def advice(e):
    """What to do about why it stopped: the steps siboot gives, else what fits its words."""
    given = [str(t) for t in (e.guide or {}).get("steps") or [] if isinstance(t, str)]
    text = str(e).lower()
    if given:
        return [t for t in given if "install again" not in t.lower()] + [AGAIN]
    if isinstance(e, Closed):
        return ["Stay in a-Shell mini until Tether opens by itself.", AGAIN]
    if "loopback" in text or "reach this iphone" in text or "connection to this iphone" in text:
        return ["Join Wi-Fi.", "Open WireGuard and turn on Loopback.", AGAIN]
    if "download" in text or "internet" in text or "github" in text or "answered" in text:
        return ["Check that Safari opens a website on this Wi-Fi.", "If not, try another Wi-Fi.", AGAIN]
    return ["Swipe a-Shell mini away in the app switcher.", "Join Wi-Fi, and turn on Loopback in WireGuard.", AGAIN]


def details():
    """The end of the log of siboot, for a screenshot that shows what happened."""
    lines = []
    for path, most in ((NOTES, 9), (os.path.join(HOME, "siboot.log"), 9)):
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                lines += [l.rstrip()[:160] for l in f.readlines()[-most:]]
        except OSError:
            pass
    return "\n".join(lines)


def failed(e):
    result.clear()
    say("Stopped: %s (while %s)" % (e, doing[0]))
    result.update(good=False, title="Tether is not ready yet", open=False, steps=advice(e), lines=[
        "It stopped while %s." % doing[0], str(e)], detail=details())


def helper():
    """The steps, on a thread beside siboot. At the end siboot is quit, and main() says how it went."""
    try:
        steps()
        served()
    except Stopped as e:
        failed(e)
    except Exception as e:
        # A mistake here is said like any other end.
        failed(Stopped("The Tether helper failed (%s: %s)." % (type(e).__name__, e)))
    if stop.is_set():
        return
    ask("api/action", {"action": "quit"})
    if not stop.wait(8):
        finish()        # a siboot that runs in another window, or does not quit


def finish():
    """Says how it went, on a page of this helper, and opens Tether when all is well. Once."""
    if not result or not finishing.acquire(blocking=False):
        return
    say(" ".join([result["title"] + "."] + result["lines"]))
    show(result["title"], result["lines"], result.get("steps") or (), result.get("steps_title") or "What to do",
         result.get("detail") or "", result["good"])
    if result.get("open"):
        time.sleep(1)
        if not open_tether(result["open"]):
            say("Open Tether from the Home Screen.")


def open_tether(address):
    """Brings Tether to the front with the openurl command of a-Shell; whether it came. iOS may take a moment to know
    the app it has just installed."""
    for _ in range(2):
        if run("openurl", address) is None:
            return False
        for _ in range(20):
            before = time.time()
            if run("isForeground") == 1 or time.time() - before > 1.5:
                return True
            time.sleep(0.25)
            if time.time() - before > 3:
                return True         # iOS stopped a-Shell meanwhile: another app is in front
    return False


# ------------------------------------------------------------ the tap

def served():
    """Notes that every tap until now is served, for the ones that wait behind this run in a-Shell."""
    try:
        os.makedirs(MINE, exist_ok=True)
        with open(SERVED, "w", encoding="utf-8") as f:
            f.write("%d\n" % int(time.time()))
    except OSError:
        pass


def last_served():
    """Until when taps are served. A time to come was noted while the iPhone's clock was ahead; it doesn't count, or no
    tap would do anything until then."""
    try:
        with open(SERVED, encoding="utf-8") as f:
            at = int(f.read().split()[0])
    except (OSError, ValueError, IndexError):
        return 0
    return at if at <= time.time() + 60 else 0


def tapped(args):
    """When the button was tapped (Unix seconds), from the argument; None without one."""
    try:
        value = int(args[0])
    except (IndexError, ValueError):
        return None
    return value if value > 1500000000 else None


def keep():
    """tether.sh downloads this file as new.py: kept as tether.py once it has started, for a day without an answer
    from the web. It is gone from new.py then, which tells tether.sh that it did start."""
    here = os.path.abspath(__file__)
    if os.path.basename(here) == "new.py":
        try:
            os.replace(here, os.path.join(os.path.dirname(here), "tether.py"))
        except OSError:
            pass


def main():
    keep()
    asked = tapped(sys.argv[1:])
    if asked is not None:
        if asked < last_served():
            # A second tap, made before that run started or while it worked: its page stays as it is.
            say("this tap was served already: nothing left to do.")
            return 0
        late = int(time.time()) - asked
        if late > STALE:
            why = "This tap is from %d minutes ago: it waited until siboot was closed." % (late // 60)
            say(why)
            show("Nothing was changed", [why, "Tap the button again if you still need it."])
            return 0
    served()
    try:
        with open(NOTES, "w", encoding="utf-8") as f:
            f.write("Installing Tether with siboot\n")
    except OSError:
        pass
    step("getting siboot ready")
    if ask("api/ping") is None:     # else one runs in another window: it keeps the build it has open
        update_siboot()
    if not installed_siboot():
        failed(Stopped("siboot could not be downloaded. Check the internet connection."))
        finish()
        return 1
    worker = threading.Thread(target=helper, daemon=True, name="tether")
    worker.start()
    code, crash = 0, ""
    try:
        # The siboot command itself, run here (its command.py): it returns once siboot is quit.
        sys.argv = [SIBOOT]
        runpy.run_path(SIBOOT, run_name="__main__")
    except SystemExit as e:
        code = e.code if isinstance(e.code, int) else 0
    except Exception as e:
        crash = "siboot could not start (%s: %s)." % (type(e).__name__, e)
        note(crash)
    # A siboot that still answers runs in another window, which the helper goes on asking.
    if ask("api/ping") is None:
        stop.set()
    worker.join()
    if crash and not result.get("good"):
        failed(Stopped(crash))
    finish()
    return code


if __name__ == "__main__":
    sys.exit(main())
