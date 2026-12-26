#!/bin/bash
# Puts a-Shell mini on the simulator, presses Tether's button and keeps what a-Shell mini wrote.
#   with-ashell.sh <a-Shell mini zip> <out folder>
set -uo pipefail
zip=$1 out=$2
here=$(cd "$(dirname "$0")/../.." && pwd)
udid=$(cat "$RUNNER_TEMP/udid")
mkdir -p "$RUNNER_TEMP/ashell-app" "$out"
ditto -x -k "$zip" "$RUNNER_TEMP/ashell-app"
app=$(find "$RUNNER_TEMP/ashell-app" -maxdepth 2 -name "*.app" | head -1)
if [ -z "$app" ]; then
  inner=$(find "$RUNNER_TEMP/ashell-app" -maxdepth 2 -name "*.zip" | head -1)
  ditto -x -k "$inner" "$RUNNER_TEMP/ashell-app/in"
  app=$(find "$RUNNER_TEMP/ashell-app/in" -maxdepth 2 -name "*.app" | head -1)
fi
ASHELL=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
export ASHELL
echo "a-Shell mini $(plutil -extract CFBundleShortVersionString raw "$app/Info.plist"), $ASHELL" | tee "$out/ashell.txt"
xcrun simctl install "$udid" "$app" || exit 1
xcrun simctl spawn "$udid" log stream --style compact --predicate 'process CONTAINS "a-Shell"' > "$RUNNER_TEMP/ashell-system.log" 2>&1 &
logs=$!
"$here/tools/sim/run.sh" renew "$out" Renew/testRenew
result=$?
kill "$logs" 2>/dev/null
grep -v "CFNetwork\|\[com.apple" "$RUNNER_TEMP/ashell-system.log" | cut -c1-400 | tail -500 > "$out/ashell-system.txt"
data=$(xcrun simctl get_app_container "$udid" "$ASHELL" data)
{ ls -laR "$data/Documents" | head -80; echo "-----"; cat "$data/Documents/Tether install log.txt"; } > "$out/ashell-documents.txt" 2>&1
tail -60 "$out/ashell-documents.txt"
exit $result
