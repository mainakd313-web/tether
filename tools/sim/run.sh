#!/bin/bash
# Runs picture tests and packs their pictures.   run.sh <out folder> <test> [<test> ...]
set -uo pipefail
out=$1
shift
here=$(cd "$(dirname "$0")/../.." && pwd)
udid=$(cat "$RUNNER_TEMP/udid")
shots="$RUNNER_TEMP/shots"
mkdir -p "$shots" "$out"
only=()
for t in "$@"; do only+=("-only-testing:SimTests/$t"); done
export TEST_RUNNER_SHOTS="$shots" TEST_RUNNER_SEED="$RUNNER_TEMP/seed" TEST_RUNNER_ASHELL="${ASHELL:-}" \
  TEST_RUNNER_MONKEY_MINUTES="${MONKEY_MINUTES:-12}" TEST_RUNNER_MONKEY_SEED="${GITHUB_RUN_NUMBER:-7}"
plan=$(ls "$RUNNER_TEMP"/products/*.xctestrun | head -1)
python3 "$here/tools/sim/env.py" "$plan"

# When Tether keeps a processor busy for half a minute, note what it is doing.
(
  busy=0 taken=0
  while sleep 5; do
    pid=$(pgrep -f "Tether.app/Tether" | head -1)
    [ -n "$pid" ] || { busy=0; continue; }
    load=$(ps -o %cpu= -p "$pid" | tr -d ' ' | cut -d. -f1)
    if [ "${load:-0}" -ge 85 ]; then busy=$((busy + 1)); else busy=0; fi
    if [ $busy -ge 6 ] && [ $taken -lt 4 ]; then
      taken=$((taken + 1)) busy=0
      echo "$(date -u +%H:%M:%S) Tether at $load%" >> "$out/busy.txt"
      sample "$pid" 3 -mayDie -file "$out/busy-$taken.txt" > /dev/null 2>&1
      xcrun simctl io "$udid" screenshot --type=jpeg "$out/busy-$taken.jpg" > /dev/null 2>&1
    fi
  done
) &
watcher=$!

# Stops after 35 minutes, so what was found by then still gets published.
perl -e 'alarm shift; exec @ARGV' 2100 \
  xcodebuild test-without-building -xctestrun "$plan" -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath "$RUNNER_TEMP/derived" -test-timeouts-enabled YES -default-test-execution-time-allowance 1200 \
  "${only[@]}" > "$out/test.log" 2>&1
result=$?
kill $watcher 2>/dev/null
grep -E "error:|Test Case|NOTE |\*\* TEST" "$out/test.log" | grep -v "started" | head -300 > "$out/test-short.txt"
cat "$shots"/notes-*.txt > "$out/notes.txt" 2>/dev/null
cat "$out/notes.txt" "$out/test-short.txt" "$out/busy.txt" 2>/dev/null
cp ~/Library/Logs/DiagnosticReports/Tether*.ips "$out/" 2>/dev/null
xcrun simctl spawn "$udid" log show --last 40m --style compact --predicate 'process == "Tether" AND (messageType == error OR messageType == fault)' 2>/dev/null \
  | cut -c1-400 | awk '{k=$0; sub(/^[^ ]+ [^ ]+ /,"",k)} !seen[k]++' | head -300 > "$out/app-errors.txt"
# The same messages with their words, each kind once.
cat "$shots"/words-*.log 2>/dev/null | head -c 60000000 > "$RUNNER_TEMP/words.log"
grep -E "Invalid Configuration|DebugAssertion|renderbox|Foundation:general|\[general\]|tried to update|Modifying state|undefined|Publishing changes|[Uu]nable to|[Ii]nvalid|assert|[Ff]ailed|[Ee]rror|[Ww]arning|took [0-9.]+ seconds" "$RUNNER_TEMP/words.log" \
  | cut -c1-600 | awk '{k=$0; sub(/^[^ ]+ [^ ]+ [^ ]+ /,"",k); gsub(/0x[0-9a-f]+|[0-9]+/,"#",k)} !seen[k]++' | head -400 > "$out/app-words.txt"
tail -c 3000000 "$RUNNER_TEMP/words.log" | gzip > "$out/words.log.gz"
data=$(xcrun simctl get_app_container "$udid" app.tether.fit3 data 2>/dev/null)
cp "$data/Library/Application Support/Tether/"*.log "$out/" 2>/dev/null
python3 -m venv "$RUNNER_TEMP/venv" && "$RUNNER_TEMP/venv/bin/pip" -q install pillow
"$RUNNER_TEMP/venv/bin/python" "$here/tools/sim/sheets.py" "$shots" "$out"
gzip -f "$out/test.log"
exit $result
