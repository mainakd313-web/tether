#!/bin/bash
# Tests the Apple Health helper end to end: apple-health.sh run by dash as a-Shell runs `curl ... | sh`, the
# helper it writes, and a siboot checkout's real page server and App (fake_siboot.py stands Apple, the download
# and the install in for). Needs dash and Python 3 with `cryptography` (siboot needs it).
#
#   SIBOOT_SRC=/path/to/siboot/ashell bash tools/siboot/test/run.sh [scenario ...]
#
# The script runs as Tether's link runs it, `sh -s <tap>`, with the tap a moment ago unless the scenario says
# otherwise.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SH="$HERE/../apple-health.sh"
PY="$HERE/../apple_health.py"
: "${SIBOOT_SRC:?set SIBOOT_SRC to the ashell folder of a siboot checkout}"
export SIBOOT_SRC
DONE="tether-fit3://apple-health?done=1"
STOPPED="tether-fit3://apple-health?stopped="
NORMAL="serving download app_ids app_ids add_capability install quit"
failed=0

expect() {   # scenario, the steps fake_siboot logged, the start of the link Tether is opened with ("" for none)
  case "$1" in
    normal|busy|slowstart) echo "$NORMAL|$DONE" ;;
    noappid) echo "serving download app_ids install app_ids app_ids add_capability install quit|$DONE" ;;
    refuse) echo "serving download app_ids app_ids add_capability quit|${STOPPED}Apple%20refused%20HEALTHKIT" ;;
    installfails) echo "$NORMAL|${STOPPED}Couldn%27t%20reach" ;;
    newappid) echo "serving download app_ids app_ids add_capability install confirmed quit|$DONE" ;;
    quitearly) echo "*|${STOPPED}siboot%20was%20closed%20before%20the%20setup%20finished" ;;   # quit while it works
    stale|later) echo "|" ;;
  esac
}

for scenario in "${@:-normal noappid refuse busy installfails slowstart newappid quitearly stale later}"; do
 for s in $scenario; do
  T=$(mktemp -d)
  mkdir -p "$T/home/Documents/bin" "$T/bin"
  cp "$HERE/fake_siboot.py" "$T/home/Documents/bin/siboot"
  printf '#!/bin/sh\necho "$@" >> "$AH_OPENED"\n' > "$T/bin/openurl"
  chmod +x "$T/bin/openurl"
  tap=$(date +%s)
  case "$s" in
    stale) tap=$((tap - 20 * 60)) ;;   # waited behind siboot for 20 minutes
    later) mkdir -p "$T/home/Documents/.tether"; echo $((tap + 5)) > "$T/home/Documents/.tether/apple-health-done" ;;
  esac
  ( cd "$T" && export AH_LOG="$T/log" AH_OPENED="$T/opened" AH_SCENARIO="$s" SIBOOT_DEVICE="127.0.0.1:9" &&
    cat "$SH" | env HOME="$T/home" TERM_PROGRAM=a-Shell PATH="$T/bin:$PATH" timeout 120 dash -s "$tap" ) > "$T/out" 2>&1
  steps=$(python3 -c 'import json,sys; print(" ".join(json.loads(l)[0] for l in open(sys.argv[1])))' "$T/log" 2>/dev/null)
  opened=$(cat "$T/opened" 2>/dev/null)
  want=$(expect "$s")
  ok=1
  [ "${want%%|*}" = "*" ] || [ "$steps" = "${want%%|*}" ] || ok=0
  if [ -z "${want#*|}" ]; then
    [ -z "$opened" ] || ok=0
  else
    case "$opened" in "${want#*|}"*) ;; *) ok=0 ;; esac
  fi
  case "$s" in
    stale) tr "\n" " " < "$T/out" | grep -q "skipped a Turn on Apple Health" || ok=0 ;;
    later) tr "\n" " " < "$T/out" | grep -q "nothing left to do" || ok=0 ;;
    normal) [ -f "$T/home/Documents/.tether/apple-health-done" ] || ok=0
            grep -q "turning on HealthKit" "$T/home/Documents/tether-apple-health.txt" || ok=0 ;;
  esac
  cmp -s "$T/home/Documents/.tether/apple_health.py" "$PY" || ok=0
  if [ $ok = 1 ]; then
    echo "ok   $s"
  else
    failed=1
    echo "FAIL $s"
    echo "  steps:  $steps"
    echo "  opened: $opened"
    sed 's/^/  | /' "$T/out"
  fi
  rm -rf "$T"
 done
done

# The script's own checks: outside a-Shell, and with no siboot installed. Neither writes anything.
T=$(mktemp -d)
mkdir -p "$T/home/Documents"
out1=$(cat "$SH" | env -u TERM_PROGRAM HOME="$T/home" dash 2>&1)
out2=$(cat "$SH" | env HOME="$T/home" TERM_PROGRAM=a-Shell dash 2>&1)
if [[ "$out1" == "This runs in a-Shell mini"* && "$out2" == "siboot isn't installed"* && -z "$(ls -A "$T/home/Documents")" ]]; then
  echo "ok   outside a-Shell, and without siboot"
else
  failed=1
  echo "FAIL outside a-Shell, and without siboot: $out1 / $out2"
fi
rm -rf "$T"
exit $failed
