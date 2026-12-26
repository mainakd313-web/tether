#!/bin/bash
# Makes an iPhone 15 simulator, and builds Tether and its picture tests for it.   setup.sh <out folder>
set -uo pipefail
out=$1
mkdir -p "$out"
here=$(cd "$(dirname "$0")/../.." && pwd)
runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform", "iOS") == "iOS" and "iOS" in r["identifier"] and r["isAvailable"]]
found.sort(key=lambda r: [int(p) for p in r["version"].split(".")])
print(found[-1]["identifier"])')
echo "runtime: $runtime"
udid=$(xcrun simctl create "Tether test" com.apple.CoreSimulator.SimDeviceType.iPhone-15 "$runtime")
echo "$udid" > "$RUNNER_TEMP/udid"
(xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" > /dev/null
 xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4) &
boot=$!
cd "$here/ios"
curl -fsSL -o "$RUNNER_TEMP/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
unzip -q "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"
"$RUNNER_TEMP/xcodegen/bin/xcodegen" generate || exit 1
xcodebuild build-for-testing -project Tether.xcodeproj -scheme Tether -configuration Debug \
  -destination "platform=iOS Simulator,id=$udid" -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" CURRENT_PROJECT_VERSION=41 \
  > "$out/build.log" 2>&1
built=$?
{ grep -E -A 3 "error:|BUILD FAILED|TEST BUILD FAILED" "$out/build.log" || echo "No errors."; } | awk '!seen[$0]++' | head -n 300 > "$out/errors.txt"
grep -E "warning:" "$out/build.log" | grep -v "Pods\|xcodeproj" | awk '!seen[$0]++' | head -n 80 > "$out/warnings.txt"
head -60 "$out/errors.txt"
[ $built = 0 ] || exit $built
swift run --package-path "$here/tools/sim/Seed" Seed "$RUNNER_TEMP/seed" 2>&1 | tail -3
wait $boot
xcrun simctl install "$udid" "$here/ios/build/Build/Products/Debug-iphonesimulator/Tether.app"
