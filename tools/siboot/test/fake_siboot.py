#!/usr/bin/env python3
# Stands in for the siboot command when tools/siboot/test/run.sh tests the Apple Health helper: the real page
# server (web.py) and App (app.py) of a siboot checkout, with Apple, the download and the install stood in for.
import json
import os
import plistlib
import socket
import sys
import time
import zipfile

sys.path.insert(0, os.environ["SIBOOT_SRC"])
for name in [m for m in sys.modules if m == "siboot" or m.startswith("siboot.")]:
    del sys.modules[name]
from siboot import app as app_mod, install, state, web  # noqa: E402
from siboot.apple import portal  # noqa: E402

SCENARIO = os.environ.get("AH_SCENARIO", "normal")
LOG = os.environ["AH_LOG"]
TEAM = "TEAMID1234"


def note(*what):
    with open(LOG, "a") as f:
        f.write(json.dumps(what) + "\n")


class FakePortal:
    ids = []

    def app_ids(self, team):
        note("app_ids", team)
        return list(FakePortal.ids)

    def add_capability(self, team, app, cap):
        note("add_capability", app.identifier, cap)
        if SCENARIO == "refuse":
            raise portal.PortalError("Apple refused %s (HTTP 409): not for you" % cap)


if SCENARIO != "noappid":
    FakePortal.ids = [portal.AppId("ID-OTHER", "com.example.other." + TEAM, "Other", {}, 0),
                      portal.AppId("ID-TETHER", "app.tether.fit3." + TEAM, "Tether", {}, 0)]


def apple(self):
    return ("gs", "account")


def team(self, apple):
    return portal.Team(TEAM, "Test", "", True)


def portal_of(self, apple):
    return FakePortal()


def downloaded(self, url, sha256=""):
    note("download", url)
    time.sleep(0.3)
    ipa = os.path.join(state.home(), "fake.ipa")
    with zipfile.ZipFile(ipa, "w") as z:
        z.writestr("Payload/Tether.app/Info.plist", plistlib.dumps({
            "CFBundleIdentifier": "app.tether.fit3", "CFBundleName": "Tether", "CFBundleExecutable": "Tether",
            "CFBundleShortVersionString": "1.1"}))
        z.writestr("Payload/Tether.app/Tether", b"\0" * 64)
    return self.set_custom(ipa)


def install_run(self, c, custom):
    note("install", custom["bundle_id"], c["build"])
    time.sleep(0.5)
    if SCENARIO == "installfails":
        raise app_mod.Failure("Couldn't reach this iPhone (test). Check Loopback and try again.")
    if SCENARIO == "newappid":
        # The question siboot asks before it makes an App ID (app.py, install_run): the helper takes it.
        if not self.confirm("Use an App ID?", "Tether uses 1 of your 9 App IDs left this week.", "Install"):
            raise app_mod.Cancelled("Install cancelled.")
        note("confirmed")
    if not any(a.identifier.startswith("app.tether.fit3.") for a in FakePortal.ids):
        FakePortal.ids.append(portal.AppId("ID-NEW", "app.tether.fit3." + TEAM, "Tether", {}, 0))
    install.remember(install.Installed(bundle_id="app.tether.fit3." + TEAM, original_id="app.tether.fit3",
                                       name="Tether", version="1.1", team=TEAM, installed_at=install.now()))
    return {"title": "Tether is installed", "notes": [], "trust": False, "open": None, "lc_certificate": None}


app_mod.App.apple = apple
app_mod.App.team = team
app_mod.App.portal = portal_of
app_mod.App._downloaded_custom = downloaded
app_mod.App.install_run = install_run


def main():
    a = app_mod.App()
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
    opened = os.environ["AH_OPENED"]
    end = time.time() + (1.2 if SCENARIO == "quitearly" else 60)
    while time.time() < end and not os.path.exists(opened) and not quits:
        time.sleep(0.2)
    time.sleep(0.5)
    server.stop()
    note("quit")
    return 0


sys.exit(main())
