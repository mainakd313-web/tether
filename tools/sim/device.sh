#!/bin/bash
# Makes the simulated iPhone, puts Tether on it, makes its data up and gets the tests ready.   device.sh <part> <out folder>
set -uo pipefail
part=$1 out=$2
mkdir -p "$out"
runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform", "iOS") == "iOS" and "iOS" in r["identifier"] and r["isAvailable"]]
found.sort(key=lambda r: [int(p) for p in r["version"].split(".")])
wanted = [r for r in found if r["version"].startswith("27.2")] or found
print(wanted[-1]["identifier"])')
for type in iPhone-15 iPhone-16 iPhone-17; do
  udid=$(xcrun simctl create "Tether test" "com.apple.CoreSimulator.SimDeviceType.$type" "$runtime") && break
done
echo "$udid" > "$RUNNER_TEMP/udid"
echo "$type, $runtime, $(xcodebuild -version | tr '\n' ' ')" | tee "$out/device.txt"
xcrun simctl boot "$udid"
products="$RUNNER_TEMP/products"
mkdir -p "$products"
ditto -x -k "$RUNNER_TEMP/built/tether-tests.zip" "$products"
# The tests start the app that lies next to them: Tether as a release builds it takes that place.
rm -rf "$products/Debug-iphonesimulator/Tether.app"
ditto -x -k "$RUNNER_TEMP/built/tether-app.zip" "$products/Debug-iphonesimulator"
chmod +x "$products/seed-program/Seed"
"$products/seed-program/Seed" "$RUNNER_TEMP/seed" 2>&1 | tail -3
xcrun simctl bootstatus "$udid" > /dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
case $part in dark*) xcrun simctl ui "$udid" appearance dark ;; esac
echo "appearance: $(xcrun simctl ui "$udid" appearance)" | tee -a "$out/device.txt"
xcrun simctl install "$udid" "$products/Debug-iphonesimulator/Tether.app"
