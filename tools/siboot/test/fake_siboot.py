#!/usr/bin/env python3
# Stands in for the siboot command when tools/siboot/test/run.py tests Tether's helper: the real page server (web.py)
# and App (app.py) of the siboot build that is installed, with Apple, the download and the install stood in for.
# run.py puts it in the build as command.py, so the helper installs it as it installs siboot.
import json
import os
import plistlib
import socket
import sys
import time
import zipfile

APP = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".siboot", "app")
with open(os.path.join(APP, "current")) as f:
    sys.path.insert(0, os.path.join(APP, f.read().strip()))
for name in [m for m in sys.modules if m == "siboot" or m.startswith("siboot.")]:
    del sys.modules[name]
from siboot import app as app_mod, install, main as main_mod, state, web  # noqa: E402
from siboot.apple import portal  # noqa: E402

SCENARIO = os.environ["TETHER_SCENARIO"]
LOG = os.environ["TETHER_LOG"]
TEAM = "TEAMID1234"
times = {}


def note(*what):
    with open(LOG, "a") as f:
        f.write(json.dumps(what) + "\n")


def nth(what):
    times[what] = times.get(what, 0) + 1
    return times[what]


class FakePortal:
    ids = []

    def app_ids(self, team):
        note("app_ids")
        if SCENARIO == "appleout":
            raise portal.PortalError("Apple answered HTTP 503")
        return list(FakePortal.ids)

    def add_capability(self, team, app, cap):
        note("capability")
        if SCENARIO == "refuse":
            raise portal.PortalError("Apple refused %s (HTTP 409): not for you" % cap)


if SCENARIO != "noappid":
    FakePortal.ids = [portal.AppId("ID-OTHER", "com.example.other." + TEAM, "Other", {}, 0),
                      portal.AppId("ID-TETHER", "app.tether.fit3." + TEAM, "Tether", {}, 0)]


def apple(self):
    if SCENARIO.startswith("signin") and nth("apple") == 1:
        note("signin")
        if self.ask("signin", "Sign in with your Apple ID", "Your password goes only to Apple") is None:
            raise app_mod.Cancelled("Sign-in cancelled.")
        note("signed")
    return ("gs", "account")


def team(self, apple):
    return portal.Team(TEAM, "Test", "", True)


def portal_of(self, apple):
    return FakePortal()


def downloaded(self, url, sha256=""):
    note("download" if "github.com/" in url else "download-copy")
    if SCENARIO == "stuck" and nth("download") == 1:
        while True:
            time.sleep(0.2)
            self.check_cancel()
    if SCENARIO == "nodownload" or (SCENARIO == "copy" and nth("download") == 1):
        raise app_mod.Failure("The download failed: DNS lookup failed (test).")
    time.sleep(0.3)
    ipa = os.path.join(state.home(), "fake.ipa")
    with zipfile.ZipFile(ipa, "w") as z:
        z.writestr("Payload/Tether.app/Info.plist", plistlib.dumps({
            "CFBundleIdentifier": "app.tether.fit3", "CFBundleName": "Tether", "CFBundleExecutable": "Tether",
            "CFBundleShortVersionString": "1.1"}))
        z.writestr("Payload/Tether.app/Tether", b"\0" * 64)
    return self.set_custom(ipa)


def remember():
    install.remember(install.Installed(
        bundle_id="app.tether.fit3." + TEAM, original_id="app.tether.fit3", name="Tether", version="1.1", team=TEAM,
        installed_at=install.now(), expires=install.now() + 7 * 86400))


def install_run(self, c, custom):
    note("install")
    time.sleep(9 if SCENARIO == "blank" else 0.5)
    if SCENARIO == "paused" and nth("install") == 1:
        os.kill(os.getpid(), 19)        # iOS stops a-Shell: run.py lets it go on after some seconds
        raise app_mod.Failure("The connection to this iPhone broke off (test).")
    if SCENARIO in ("installfails", "allfails", "never"):
        raise app_mod.Failure("Couldn't reach this iPhone (test). Check Loopback and try again.")
    if SCENARIO == "newappid":
        # The question siboot asks before it makes an App ID (app.py, install_run): the helper takes it.
        if not self.confirm("Use an App ID?", "Tether uses 1 of your 9 App IDs left this week.", "Install"):
            raise app_mod.Cancelled("Install cancelled.")
        note("confirmed")
    if SCENARIO == "loopback" and nth("loop") == 1:
        note("loopback")
        until = time.time() + 14
        self.hold(dict(kind="loopback", title="Turn on Loopback"), lambda: time.time() > until, "Install cancelled.")
    if SCENARIO == "cancel":
        raise app_mod.Cancelled("Install cancelled.")
    if not any(a.identifier.startswith("app.tether.fit3.") for a in FakePortal.ids):
        FakePortal.ids.append(portal.AppId("ID-NEW", "app.tether.fit3." + TEAM, "Tether", {}, 0))
    remember()
    return {"title": "Tether is installed", "notes": [], "trust": SCENARIO == "trust", "open": None,
            "lc_certificate": None}


def refresh(self, only=None):
    note("refresh")
    if SCENARIO == "allfails":
        raise app_mod.Failure("Couldn't reach this iPhone (test).")
    remember()
    return "Refreshed 1 app."


app_mod.App.apple = apple
app_mod.App.team = team
app_mod.App.portal = portal_of
app_mod.App._downloaded_custom = downloaded
app_mod.App.install_run = install_run
app_mod.App.refresh = refresh


def main():
    if SCENARIO == "crash":
        raise RuntimeError("no such luck")
    a = app_mod.App()
    a.refresh_catalog = lambda *x, **y: None
    if SCENARIO in ("installfails", "allfails", "nodownload"):
        remember()                      # Tether is on the iPhone already
    key = os.urandom(16).hex()
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    quits = []
    server = web.Web(a, port, key, lambda: quits.append(1))
    if SCENARIO == "slowstart":
        time.sleep(3)
    server.start()
    if SCENARIO == "busy":
        a.spawn_task("apps", "Reading the iPhone", lambda x: time.sleep(3) or "")
    state.write_private(state.path("running"), "%d %s" % (port, key))
    note("serving")
    main_mod.show_page("http://127.0.0.1:%d/%s/" % (port, key))
    end = time.time() + (1.2 if SCENARIO == "quitearly" else 80)
    while time.time() < end and not (quits and SCENARIO != "noquit"):
        time.sleep(0.1)
        if SCENARIO == "noquit" and quits and nth("late") > 120:
            break
    server.stop()
    note("quit")
    return 0


sys.exit(main())
