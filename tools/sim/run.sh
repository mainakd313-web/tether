#!/bin/bash
# Runs picture tests and packs their pictures.   run.sh <name> <out folder> <test> [<test> ...]
set -uo pipefail
name=$1 out=$2
shift 2
here=$(cd "$(dirname "$0")/../.." && pwd)
udid=$(cat "$RUNNER_TEMP/udid")
shots="$RUNNER_TEMP/shots"
mkdir -p "$shots" "$out"
only=()
for t in "$@"; do only+=("-only-testing:SimTests/$t"); done
cd "$here/ios"
export TEST_RUNNER_SHOTS="$shots" TEST_RUNNER_SEED="$RUNNER_TEMP/seed" TEST_RUNNER_ASHELL="${ASHELL:-}" \
  TEST_RUNNER_MONKEY_MINUTES="${MONKEY_MINUTES:-6}" TEST_RUNNER_MONKEY_SEED="${GITHUB_RUN_NUMBER:-7}"
xcodebuild test-without-building -project Tether.xcodeproj -scheme Tether \
  -destination "platform=iOS Simulator,id=$udid" -derivedDataPath build "${only[@]}" > "$out/test.log" 2>&1
result=$?
grep -E "error:|Test Case|NOTE |\*\* TEST" "$out/test.log" | grep -v "started" | head -300 > "$out/test-short.txt"
cat "$shots"/notes-*.txt > "$out/notes.txt" 2>/dev/null
cat "$out/notes.txt" "$out/test-short.txt"
cp ~/Library/Logs/DiagnosticReports/Tether*.ips "$out/" 2>/dev/null
xcrun simctl spawn "$udid" log show --last 45m --style compact --predicate 'process == "Tether" AND (messageType == error OR messageType == fault)' 2>/dev/null \
  | cut -c1-400 | awk '{k=$0; sub(/^[^ ]+ [^ ]+ /,"",k)} !seen[k]++' | head -300 > "$out/app-errors.txt"
data=$(xcrun simctl get_app_container "$udid" app.tether.fit3 data 2>/dev/null)
cp "$data/Library/Application Support/Tether/"*.log "$out/" 2>/dev/null
python3 -m venv "$RUNNER_TEMP/venv" && "$RUNNER_TEMP/venv/bin/pip" -q install pillow
"$RUNNER_TEMP/venv/bin/python" "$here/tools/sim/sheets.py" "$shots" "$out"
rm -f "$out/build.log.gz"; gzip -f "$out/test.log" "$out/build.log" 2>/dev/null
exit $result
