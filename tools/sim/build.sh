#!/bin/bash
# Builds one half of a simulator run on an Apple-chip Mac.
#   build.sh app <out folder>     Tether for the simulator, into $RUNNER_TEMP/tether-app.zip
#   build.sh tests <out folder>   the picture tests and the program that makes data up, into $RUNNER_TEMP/tether-tests.zip
set -uo pipefail
what=$1 out=$2
mkdir -p "$out"
here=$(cd "$(dirname "$0")/../.." && pwd)
xcodebuild -version
cd "$here/ios"
curl -fsSL -o "$RUNNER_TEMP/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
unzip -q "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"
"$RUNNER_TEMP/xcodegen/bin/xcodegen" generate || exit 1
action=build
[ "$what" = tests ] && action=build-for-testing
if [ "$what" = tests ]; then
  swift build --package-path "$here/tools/sim/Seed" > "$out/seed.log" 2>&1 &
  seed=$!
fi
xcodebuild $action -project Tether.xcodeproj -scheme Tether -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" CURRENT_PROJECT_VERSION=41 \
  > "$out/build.log" 2>&1
built=$?
{ grep -E -A 3 "error:|BUILD FAILED|TEST BUILD FAILED" "$out/build.log" || echo "No errors."; } | awk '!seen[$0]++' | head -n 300 > "$out/errors.txt"
grep -E "warning:" "$out/build.log" | grep -v "xcodeproj" | awk '!seen[$0]++' | head -n 80 > "$out/warnings.txt"
head -60 "$out/errors.txt"
gzip -f "$out/build.log"
[ $built = 0 ] || exit $built
cd build/Build/Products || exit 1
if [ "$what" = app ]; then
  ditto -c -k --keepParent Debug-iphonesimulator/Tether.app "$RUNNER_TEMP/tether-app.zip"
else
  wait $seed || { tail -20 "$out/seed.log"; exit 1; }
  mkdir -p seed-program
  cp "$here/tools/sim/Seed/.build/debug/Seed" seed-program/
  cp "$here"/tools/sim/Seed/.build/debug/*.dylib seed-program/ 2>/dev/null
  ls
  ditto -c -k . "$RUNNER_TEMP/tether-tests.zip"
fi
ls -l "$RUNNER_TEMP"/tether-*.zip
