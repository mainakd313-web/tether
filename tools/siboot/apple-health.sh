#!/bin/sh
# Tether's Turn on Apple Health button (Band > Help and data > Apple Health) runs this in a-Shell mini through
# an ashellmini: link, as if this line were typed there:
#   pbcopy <Tether's link> | curl -fsSL https://raw.githubusercontent.com/mainakd313-web/tether/<commit>/tools/siboot/apple-health.sh | sh
# The link names a commit, so what runs is always this exact file. Tether's link is copied first, for siboot's
# Custom .ipa box in case anything here stops.
#
# It writes Tether's helper (apple_health.py, carried below) to ~/Documents/.tether and runs it. The helper
# starts siboot as the siboot command does and asks it, through siboot's own page, to turn on HealthKit for
# Tether's App ID and install Tether again; then it opens Tether.
#
# Written for a-Shell's dash as siboot's install.sh is: no heredoc, no exit (it can close a-Shell's window),
# no cd; dash's own printf and the a-Shell commands mkdir and python3.
# Made by tools/siboot/make.mjs from apple_health.py: edit that, then run it.
DOCS="$HOME/Documents"
DIR="$DOCS/.tether"
if [ "$TERM_PROGRAM" != "a-Shell" ]; then
  echo "This runs in a-Shell mini, from Tether's"
  echo "Apple Health page."
elif [ ! -f "$DOCS/bin/siboot" ]; then
  echo "siboot isn't installed in this app."
  echo "Install it first:"
  echo "https://github.com/FrizzleM/siboot"
elif ! mkdir -p "$DIR" 2>/dev/null; then
  echo "Tether can't write in $DOCS."
else
  printf '%s\n' \
    '# The Apple Health helper Tether hands to siboot (https://github.com/FrizzleM/siboot). The Turn on Apple Health' \
    '# button in Tether (Band > Help and data > Apple Health) runs it in a-Shell mini, through apple-health.sh.' \
    '#' \
    '# Apple Health needs the HealthKit entitlement. With a free Apple Account an app gets it only when HealthKit is' \
    '# on for its App ID before it is signed, so siboot has to switch it on and then install Tether again. This' \
    '# starts siboot as the siboot command does and, from a thread, asks the siboot that runs for what its page' \
    '# would ask after these taps (web.py, action):' \
    '#' \
    '#   Install > Custom .ipa > the Tether link > Get       custom_link' \
    '#   Tools > Entitlements > the Tether App ID > HealthKit  app_ids, then capabilities' \
    '#   Install                                             install' \
    '#' \
    '# then opens Tether, which asks for permission to use Apple Health. It talks only to the siboot page on this' \
    '# iPhone (127.0.0.1, with the key siboot keeps in ~/Documents/.siboot/running), as `siboot refresh` does from' \
    '# another window (main.py, Running). The rest is the work of siboot itself, shown on its page, which answers' \
    '# what siboot asks (a sign-in, Loopback) as usual. If it stops, Tether opens with the reason, and shows and' \
    '# logs it.' \
    '#' \
    '# apple-health.sh carries this file and writes it with printf: printable ASCII only, and no single quote.' \
    '# tools/siboot/make.mjs makes apple-health.sh from it.' \
    '' \
    'import http.client' \
    'import json' \
    'import os' \
    'import runpy' \
    'import subprocess' \
    'import sys' \
    'import textwrap' \
    'import threading' \
    'import time' \
    'import urllib.parse' \
    '' \
    'TETHER = "app.tether.fit3"' \
    'LINK = "https://github.com/mainakd313-web/tether/releases/latest/download/Tether.ipa"' \
    'OPEN = "tether-fit3://apple-health"' \
    'HEALTHKIT = "HEALTHKIT"' \
    'DOCS = os.path.join(os.path.expanduser("~"), "Documents")' \
    'SIBOOT = os.path.join(DOCS, "bin", "siboot")' \
    'RUNNING = os.path.join(DOCS, ".siboot", "running")' \
    '# Polls without an answer before giving up: siboot stopped. Counted in polls, not seconds, because iOS stops' \
    '# a-Shell (and this with it) while another app is in front, such as WireGuard to turn Loopback on.' \
    'LOST = 240' \
    '# The first answer may take longer: siboot can wait for Return first (its first start, Local Network).' \
    'FIRST = 1200' \
    'COLUMNS = 34' \
    '' \
    'stop = threading.Event()' \
    '' \
    '' \
    'def say(text):' \
    '    """Lines for the a-Shell window, 34 columns at most, as siboot writes them. Never fails."""' \
    '    try:' \
    '        for line in textwrap.wrap("Tether: " + text, COLUMNS) or [""]:' \
    '            print(line, flush=True)' \
    '    except (OSError, ValueError):' \
    '        pass' \
    '' \
    '' \
    'def pause(seconds):' \
    '    """Waits; False once siboot has quit, so this stops too."""' \
    '    return not stop.wait(seconds)' \
    '' \
    '' \
    'def where():' \
    '    """(port, key) of the siboot that runs, as it saved them; None before it saved them."""' \
    '    try:' \
    '        with open(RUNNING, encoding="utf-8") as f:' \
    '            parts = f.read().split()' \
    '        if len(parts) == 2 and len(parts[1]) == 32:' \
    '            return int(parts[0]), parts[1]' \
    '    except (OSError, ValueError):' \
    '        pass' \
    '    return None' \
    '' \
    '' \
    'def ask(path, body=None):' \
    '    """The JSON answer of siboot to a GET of `path` on its page, or to a POST of `body`; None when none came."""' \
    '    spot = where()' \
    '    if spot is None:' \
    '        return None' \
    '    port, key = spot' \
    '    c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)' \
    '    try:' \
    '        if body is None:' \
    '            c.request("GET", "/%s/%s" % (key, path))' \
    '        else:' \
    '            c.request("POST", "/%s/%s" % (key, path), json.dumps(body).encode(),' \
    '                      {"Content-Type": "application/json"})' \
    '        r = c.getresponse()' \
    '        data = r.read()' \
    '        if r.status != 200:' \
    '            return None' \
    '        value = json.loads(data)' \
    '        return value if isinstance(value, dict) else None' \
    '    except (OSError, ValueError, http.client.HTTPException):' \
    '        return None' \
    '    finally:' \
    '        c.close()' \
    '' \
    '' \
    'class Stopped(Exception):' \
    '    """Why the steps stopped, in the words of siboot or of this helper."""' \
    '' \
    '' \
    'def state(most=LOST):' \
    '    """The state of siboot, as its page reads it. Raises Stopped once siboot quit or stopped answering."""' \
    '    lost = 0' \
    '    while True:' \
    '        s = ask("api/state")' \
    '        if s is not None:' \
    '            return s' \
    '        lost += 1' \
    '        if lost >= most:' \
    '            raise Stopped("siboot did not start." if most == FIRST else "siboot stopped answering.")' \
    '        if not pause(0.5):' \
    '            raise Stopped("siboot was closed.")' \
    '' \
    '' \
    'def act(request):' \
    '    """Asks siboot for one action, again while it is busy with work of its own (its page loading something).' \
    '    Raises Stopped when siboot refuses it."""' \
    '    lost = 0' \
    '    while True:' \
    '        r = ask("api/action", request)' \
    '        if r is not None and r.get("ok") is True:' \
    '            return' \
    '        why = str((r or {}).get("message") or "")' \
    '        if r is not None and "busy" not in why.lower():' \
    '            raise Stopped(why or "siboot refused %s." % request.get("action"))' \
    '        lost += 1' \
    '        if lost >= LOST:' \
    '            raise Stopped("siboot stayed busy." if r is not None else "siboot stopped answering.")' \
    '        if not pause(1):' \
    '            raise Stopped("siboot was closed.")' \
    '' \
    '' \
    'def task(tool):' \
    '    """The task siboot runs for `tool` (set before its action was answered), once it ended: its result.' \
    '    A popup it shows meanwhile (a sign-in) is answered on its page. Raises Stopped with its error."""' \
    '    while True:' \
    '        if not pause(0.5):' \
    '            raise Stopped("siboot was closed.")' \
    '        t = state().get("task")' \
    '        if not isinstance(t, dict) or t.get("tool") != tool:' \
    '            # Closed on the page before it was read here: it ended, and what follows finds out how.' \
    '            return ""' \
    '        if not t.get("running"):' \
    '            if t.get("error"):' \
    '                raise Stopped(str(t["error"]))' \
    '            return str(t.get("result") or "")' \
    '' \
    '' \
    'def install():' \
    '    """The Install of siboot, with what it has chosen (the Tether IPA, from custom_link), until it ended.' \
    '    Raises Stopped with its error."""' \
    '    since = int(time.time()) - 5' \
    '    act({"action": "install"})' \
    '    while True:' \
    '        if not pause(0.5):' \
    '            raise Stopped("siboot was closed.")' \
    '        s = state()' \
    '        run = s.get("run")' \
    '        if not isinstance(run, dict) or run.get("running"):' \
    '            continue' \
    '        if run.get("error"):' \
    '            raise Stopped(str(run["error"]))' \
    '        if run.get("done"):' \
    '            return' \
    '        # Its popup was closed on the page before it was read here: the list of what siboot installed says.' \
    '        if any(isinstance(e, dict) and e.get("original_id") == TETHER and (e.get("installed_at") or 0) >= since' \
    '               for e in s.get("installed") or []):' \
    '            return' \
    '        raise Stopped("The install ended without saying how. Check My apps in siboot.")' \
    '' \
    '' \
    'def tether_app_id():' \
    '    """The Tether App ID, as Tools > Entitlements lists them: the one siboot made for Tether (its identifier' \
    '    with the team after it); None when there is none (a free App ID lasts a week)."""' \
    '    act({"action": "app_ids"})' \
    '    task("entitlements")' \
    '    s = state()' \
    '    ids = [a for a in s.get("app_ids") or [] if isinstance(a, dict) and a.get("id")]' \
    '    team = str((s.get("account") or {}).get("team") or "")' \
    '    mine = [str(e.get("bundle_id") or "") for e in s.get("installed") or []' \
    '            if isinstance(e, dict) and e.get("original_id") == TETHER]' \
    '    for want in ([TETHER + "." + team] if team else []) + mine:' \
    '        for a in ids:' \
    '            if a.get("identifier") == want:' \
    '                return a' \
    '    for a in ids:' \
    '        if str(a.get("identifier") or "").startswith(TETHER + "."):' \
    '            return a' \
    '    return None' \
    '' \
    '' \
    'def steps():' \
    '    say("waiting for siboot.")' \
    '    state(FIRST)' \
    '    say("getting Tether.")' \
    '    act({"action": "custom_link", "url": LINK})' \
    '    task("install")' \
    '    if str((state().get("custom") or {}).get("bundle_id") or "") != TETHER:' \
    '        raise Stopped("siboot did not keep the Tether download.")' \
    '    say("finding the Tether App ID.")' \
    '    app_id = tether_app_id()' \
    '    if app_id is None:' \
    '        # None yet: installing makes it, then HealthKit goes on it and Tether is installed again.' \
    '        say("no App ID yet: installing once to make it.")' \
    '        install()' \
    '        app_id = tether_app_id()' \
    '        if app_id is None:' \
    '            raise Stopped("siboot lists no App ID for Tether.")' \
    '    say("turning on HealthKit.")' \
    '    act({"action": "capabilities", "app_id": app_id["id"], "capabilities": [HEALTHKIT]})' \
    '    task("entitlements")' \
    '    say("installing Tether again.")' \
    '    install()' \
    '' \
    '' \
    'def open_tether(query):' \
    '    """Brings Tether to the front with the openurl command of a-Shell, as siboot opens other apps (ashell.py)."""' \
    '    if os.environ.get("TERM_PROGRAM") != "a-Shell":' \
    '        return False' \
    '    try:' \
    '        return subprocess.run(["openurl", OPEN + query], capture_output=True, timeout=10).returncode == 0' \
    '    except (OSError, subprocess.SubprocessError):' \
    '        return False' \
    '' \
    '' \
    'def stopped(why):' \
    '    say("stopped: " + why)' \
    '    if stop.is_set():' \
    '        return' \
    '    say("Tether opens with the steps to do it by hand.")' \
    '    time.sleep(4)' \
    '    if not stop.is_set():' \
    '        open_tether("?stopped=" + urllib.parse.quote(why[:300], safe=""))' \
    '' \
    '' \
    'def helper():' \
    '    try:' \
    '        steps()' \
    '    except Stopped as e:' \
    '        stopped(str(e) or "it stopped.")' \
    '        return' \
    '    except Exception as e:' \
    '        # A mistake here never stops siboot: it is said, and siboot runs on.' \
    '        stopped("The Tether helper failed (%s: %s)." % (type(e).__name__, e))' \
    '        return' \
    '    say("done: Tether may use Apple Health now. It opens to ask you to allow it.")' \
    '    time.sleep(2)' \
    '    if not stop.is_set() and not open_tether("?done=1"):' \
    '        say("Open Tether now and tap Allow.")' \
    '' \
    '' \
    'def main():' \
    '    if not os.path.isfile(SIBOOT):' \
    '        say("siboot is not installed in this app. Install it first: https://github.com/FrizzleM/siboot")' \
    '        return 1' \
    '    worker = threading.Thread(target=helper, daemon=True, name="tether")' \
    '    worker.start()' \
    '    code = 0' \
    '    try:' \
    '        # The siboot command itself, run here (its command.py): it returns once siboot is quit.' \
    '        sys.argv = [SIBOOT]' \
    '        runpy.run_path(SIBOOT, run_name="__main__")' \
    '    except SystemExit as e:' \
    '        code = e.code if isinstance(e.code, int) else 0' \
    '    finally:' \
    '        # A siboot that still answers runs in another window, which the helper goes on asking.' \
    '        if ask("api/ping") is None:' \
    '            stop.set()' \
    '    worker.join()' \
    '    return code' \
    '' \
    '' \
    'if __name__ == "__main__":' \
    '    sys.exit(main())' \
    > "$DIR/apple_health.py"
  python3 "$DIR/apple_health.py"
fi
