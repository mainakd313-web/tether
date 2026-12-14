#!/bin/sh
# Tether's Turn on Apple Health button (Band > Help and data > Apple Health) runs this in a-Shell mini through
# an ashellmini: link, as if this line were typed there:
#   pbcopy <Tether's link> | curl -fsSL https://raw.githubusercontent.com/mainakd313-web/tether/<commit>/tools/siboot/apple-health.sh | sh -s <tap>
# where <tap> is when the button was tapped (Unix seconds): a run that waited behind siboot too long is skipped.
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
    '# button in Tether (Band > Help and data > Apple Health) runs it in a-Shell mini, through apple-health.sh, with' \
    '# the moment of the tap (Unix seconds) as its argument.' \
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
    '# what siboot asks (a sign-in, Loopback) as usual; only the "Use an App ID?" of an install is answered here, as' \
    '# the tap asked for that install.' \
    '#' \
    '# However it ends, Tether opens and says how: done, or why it stopped, siboot closed before the end included.' \
    '# a-Shell runs a command only once the one before it ended, so a tap made while siboot ran waits for siboot to' \
    '# be quit: such a run, once more than 15 minutes old or older than a setup that finished, is skipped. What it' \
    '# did goes to ~/Documents/tether-apple-health.txt too (On My iPhone > a-Shell mini in the Files app), with no' \
    '# email address in it.' \
    '#' \
    '# apple-health.sh carries this file and writes it with printf: printable ASCII only, and no single quote.' \
    '# tools/siboot/make.mjs makes apple-health.sh from it.' \
    '' \
    'import http.client' \
    'import json' \
    'import os' \
    'import re' \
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
    '# When a setup last finished (Unix seconds): a tap from before it has nothing left to do.' \
    'FINISHED = os.path.join(DOCS, ".tether", "apple-health-done")' \
    'NOTES = os.path.join(DOCS, "tether-apple-health.txt")' \
    '# A tap older than this waited behind a running siboot: skipped rather than run by surprise.' \
    'STALE = 15 * 60' \
    '# Polls without an answer before giving up: siboot stopped. Counted in polls, not seconds, because iOS stops' \
    '# a-Shell (and this with it) while another app is in front, such as WireGuard to turn Loopback on.' \
    'LOST = 240' \
    '# The first answer may take longer: siboot can wait for Return first (its first start, Local Network).' \
    'FIRST = 1200' \
    'COLUMNS = 34' \
    '# The question siboot asks before an install makes a new App ID (app.py, install_run).' \
    'APP_ID_QUESTION = "Use an App ID?"' \
    '' \
    'stop = threading.Event()' \
    'doing = ["starting"]' \
    '' \
    '' \
    'def plain(text):' \
    '    """`text` without any email address (the Apple Account)."""' \
    '    return re.sub(r"\S+@\S+", "(email)", str(text))' \
    '' \
    '' \
    'def say(text):' \
    '    """Lines for the a-Shell window, 34 columns at most, as siboot writes them, and for the notes file.' \
    '    Never fails."""' \
    '    text = plain(text)' \
    '    try:' \
    '        for line in textwrap.wrap("Tether: " + text, COLUMNS) or [""]:' \
    '            print(line, flush=True)' \
    '    except (OSError, ValueError):' \
    '        pass' \
    '    try:' \
    '        with open(NOTES, "a", encoding="utf-8") as f:' \
    '            f.write("%s  %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), text))' \
    '    except OSError:' \
    '        pass' \
    '' \
    '' \
    'def step(text):' \
    '    """The step the helper starts now, said and kept for the report."""' \
    '    doing[0] = text' \
    '    say(text + ".")' \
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
    'def questions(s, seen):' \
    '    """Answers the "Use an App ID?" of an install (the tap asked for that install) and says once which other' \
    '    question siboot waits for on its page (a sign-in, Loopback), which the person answers there."""' \
    '    q = s.get("question")' \
    '    if not isinstance(q, dict) or q.get("id") in seen:' \
    '        return' \
    '    seen.add(q.get("id"))' \
    '    title = str(q.get("title") or "")' \
    '    if q.get("kind") == "confirm" and title == APP_ID_QUESTION:' \
    '        say("siboot needs one of your App IDs for Tether: taking it.")' \
    '        ask("api/action", {"action": "answer", "id": q.get("id"), "value": True})' \
    '        return' \
    '    say("siboot asks you something on its page (%s). Answer it there, then wait." % (title or "a question"))' \
    '' \
    '' \
    'def task(tool):' \
    '    """The task siboot runs for `tool` (set before its action was answered), once it ended: its result.' \
    '    A popup it shows meanwhile (a sign-in) is answered on its page. Raises Stopped with its error."""' \
    '    seen = set()' \
    '    while True:' \
    '        if not pause(0.5):' \
    '            raise Stopped("siboot was closed.")' \
    '        s = state()' \
    '        questions(s, seen)' \
    '        t = s.get("task")' \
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
    '    seen = set()' \
    '    while True:' \
    '        if not pause(0.5):' \
    '            raise Stopped("siboot was closed.")' \
    '        s = state()' \
    '        questions(s, seen)' \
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
    '    step("waiting for siboot to start")' \
    '    state(FIRST)' \
    '    step("getting Tether")' \
    '    act({"action": "custom_link", "url": LINK})' \
    '    task("install")' \
    '    if str((state().get("custom") or {}).get("bundle_id") or "") != TETHER:' \
    '        raise Stopped("siboot did not keep the Tether download.")' \
    '    step("finding the Tether App ID")' \
    '    app_id = tether_app_id()' \
    '    if app_id is None:' \
    '        # None yet: installing makes it, then HealthKit goes on it and Tether is installed again.' \
    '        step("installing Tether once to make its App ID")' \
    '        install()' \
    '        step("finding the new Tether App ID")' \
    '        app_id = tether_app_id()' \
    '        if app_id is None:' \
    '            raise Stopped("siboot lists no App ID for Tether.")' \
    '    step("turning on HealthKit")' \
    '    act({"action": "capabilities", "app_id": app_id["id"], "capabilities": [HEALTHKIT]})' \
    '    said = task("entitlements")' \
    '    if said:' \
    '        say(said)' \
    '    step("installing Tether again")' \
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
    '    """Says why it stopped and opens Tether with it, siboot closed before the end included."""' \
    '    if why == "siboot was closed.":' \
    '        why = "siboot was closed before the setup finished (it was %s)." % doing[0]' \
    '    else:' \
    '        why = "%s (while %s)" % (why.rstrip(), doing[0])' \
    '    say("stopped: " + why)' \
    '    say("Tether opens and says what to do.")' \
    '    time.sleep(1 if stop.is_set() else 4)' \
    '    if not open_tether("?stopped=" + urllib.parse.quote(plain(why)[:300], safe="")):' \
    '        say("Open Tether now: Band > Help and data > Apple Health.")' \
    '' \
    '' \
    'def finished():' \
    '    """Notes that a setup finished, for taps that waited behind siboot meanwhile."""' \
    '    try:' \
    '        os.makedirs(os.path.dirname(FINISHED), exist_ok=True)' \
    '        with open(FINISHED, "w", encoding="utf-8") as f:' \
    '            f.write("%d\n" % int(time.time()))' \
    '    except OSError:' \
    '        pass' \
    '' \
    '' \
    'def last_finished():' \
    '    try:' \
    '        with open(FINISHED, encoding="utf-8") as f:' \
    '            return int(f.read().split()[0])' \
    '    except (OSError, ValueError, IndexError):' \
    '        return None' \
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
    '    finished()' \
    '    say("done: Tether may use Apple Health now. It opens to ask you to allow it.")' \
    '    time.sleep(2)' \
    '    if not stop.is_set() and not open_tether("?done=1"):' \
    '        say("Open Tether now and tap Allow.")' \
    '' \
    '' \
    'def tapped(args):' \
    '    """When Turn on Apple Health was tapped (Unix seconds), from the argument; None without one."""' \
    '    try:' \
    '        value = int(args[0])' \
    '    except (IndexError, ValueError):' \
    '        return None' \
    '    return value if value > 1500000000 else None' \
    '' \
    '' \
    'def main():' \
    '    if not os.path.isfile(SIBOOT):' \
    '        say("siboot is not installed in this app. Install it first: https://github.com/FrizzleM/siboot")' \
    '        return 1' \
    '    asked = tapped(sys.argv[1:])' \
    '    if asked is not None:' \
    '        late = int(time.time()) - asked' \
    '        if late > STALE:' \
    '            say("skipped a Turn on Apple Health from %d minutes ago: it waited for siboot to be closed. "' \
    '                "Tap the button in Tether again if you still need it." % (late // 60))' \
    '            return 0' \
    '        done = last_finished()' \
    '        if done is not None and done >= asked:' \
    '            say("Apple Health was set up after this tap: nothing left to do.")' \
    '            return 0' \
    '    try:' \
    '        with open(NOTES, "w", encoding="utf-8") as f:' \
    '            f.write("Apple Health setup for Tether, in siboot\n")' \
    '    except OSError:' \
    '        pass' \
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
  python3 "$DIR/apple_health.py" "$1"
fi
