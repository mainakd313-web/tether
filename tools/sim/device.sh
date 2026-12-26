#!/bin/bash
# Makes the simulated iPhone, puts Tether on it, makes its data up and gets the tests ready.   device.sh <part> <out folder>
set -uo pipefail
part=$1 out=$2
mkdir -p "$out"
# An iPhone 15 with iOS 27.2 like the owner's, or the nearest there is. Some runtimes are for one kind of iPhone only.
xcrun simctl list runtimes > "$out/runtimes.txt" 2>&1
read -r type runtime < <(xcrun simctl list runtimes -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if "SimRuntime.iOS" in r["identifier"] and r["isAvailable"]]
found.sort(key=lambda r: [int(p) for p in r["version"].split(".")], reverse=True)
best = None
for kind in ("iPhone-15", "iPhone-16", "iPhone-17"):
    for r in found:
        kinds = [d["identifier"].split(".")[-1] for d in r.get("supportedDeviceTypes") or []]
        if kind in kinds and (best is None or r["version"].split(".")[:2] > best[1]["version"].split(".")[:2]):
            best = (kind, r)
print(best[0], best[1]["identifier"])')
udid=$(xcrun simctl create "Tether test" "com.apple.CoreSimulator.SimDeviceType.$type" "$runtime") || exit 1
echo "$udid" > "$RUNNER_TEMP/udid"
echo "$type, $runtime, $(xcodebuild -version | tr '\n' ' ')" | tee "$out/device.txt"
xcrun simctl boot "$udid" || exit 1
products="$RUNNER_TEMP/products"
mkdir -p "$products"
ditto -x -k "$RUNNER_TEMP/built/$TESTS" "$products"
# The tests start the app that lies next to them: Tether as a release builds it takes that place.
rm -rf "$products/Debug-iphonesimulator/Tether.app"
ditto -x -k "$RUNNER_TEMP/built/tether-app.zip" "$products/Debug-iphonesimulator"
chmod +x "$products/seed-program/Seed"
"$products/seed-program/Seed" "$RUNNER_TEMP/seed" 2>&1 | tail -3
if [ "$part" = india ]; then TZ=Asia/Kolkata "$products/seed-program/Seed" "$RUNNER_TEMP/seed-india" 2>&1 | tail -3; fi
if [ "$part" = germany ]; then TZ=Europe/Berlin "$products/seed-program/Seed" "$RUNNER_TEMP/seed-germany" 2>&1 | tail -3; fi
if [ "$part" = apple-health ]; then "$products/seed-program/Seed" "$RUNNER_TEMP/seed-more" more 2>&1 | tail -3; fi
if [ "$part" = states-data ]; then
  for kind in stale nap first year; do "$products/seed-program/Seed" "$RUNNER_TEMP/seed-$kind" $kind 2>&1 | tail -3 & done
  wait
  du -sh "$RUNNER_TEMP"/seed*
fi
xcrun simctl bootstatus "$udid" > /dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
case $part in dark*) xcrun simctl ui "$udid" appearance dark ;; esac
echo "appearance: $(xcrun simctl ui "$udid" appearance)" | tee -a "$out/device.txt"
xcrun simctl install "$udid" "$products/Debug-iphonesimulator/Tether.app"
