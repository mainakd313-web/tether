#!/bin/bash
# Puts the new Tether over build 41 with settings, data and an Apple Health copy like the owner's, opens it as on an
# iPhone, and looks whether everything is still there.   update.sh <out folder>
set -uo pipefail
out=$1
here=$(cd "$(dirname "$0")/../.." && pwd)
udid=$(cat "$RUNNER_TEMP/udid")
products="$RUNNER_TEMP/products"
app="$products/Debug-iphonesimulator/Tether.app"
kept="Library/Application Support/Tether"
mkdir -p "$out"
save() {   # <name>: copies of the settings and files as they are now
  local data
  data=$(xcrun simctl get_app_container "$udid" app.tether.fit3 data)
  mkdir -p "$RUNNER_TEMP/$1"
  cp -R "$data/$kept" "$RUNNER_TEMP/$1/files"
  cp "$data/Library/Preferences/app.tether.fit3.plist" "$RUNNER_TEMP/$1/settings.plist"
  echo "$1: $data"
}
# Build 41 takes the new app's place, for the first tests.
mv "$app" "$RUNNER_TEMP/new-Tether.app"
ditto -x -k "$RUNNER_TEMP/built/tether-app-41.zip" "$products/Debug-iphonesimulator"
xcrun simctl uninstall "$udid" app.tether.fit3
xcrun simctl install "$udid" "$app" || exit 1
data=$(xcrun simctl get_app_container "$udid" app.tether.fit3 data)
mkdir -p "$data/$kept" "$data/Library/Preferences"
chmod +x "$products/seed-program-41/Seed"
"$products/seed-program-41/Seed" "$data/$kept" || exit 1
python3 "$here/tools/sim/settings41.py" "$data/Library/Preferences/app.tether.fit3.plist"
"$here/tools/sim/run.sh" "$out/build41" Tour/testBuild41
xcrun simctl terminate "$udid" app.tether.fit3 2>/dev/null
sleep 3
save before
# Now the new version, over it.
rm -rf "$app"
mv "$RUNNER_TEMP/new-Tether.app" "$app"
xcrun simctl install "$udid" "$app" || exit 1
"$here/tools/sim/run.sh" "$out" Tour/testUpdated
result=$?
xcrun simctl terminate "$udid" app.tether.fit3 2>/dev/null
sleep 3
save after
python3 "$here/tools/sim/compare41.py" "$RUNNER_TEMP/before" "$RUNNER_TEMP/after" | tee "$out/update.txt"
exit $result
