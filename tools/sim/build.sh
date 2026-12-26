#!/bin/bash
# Builds what a simulator run needs on an Apple-chip Mac: the picture tests and the program that makes data up, into
# $RUNNER_TEMP/tether-tests-<version>.zip, and with Xcode 26.6 also Tether itself, as a release builds it, into tether-app.zip.
#   build.sh <Xcode version> <out folder>
set -uo pipefail
version=$1 out=$2
mkdir -p "$out"
here=$(cd "$(dirname "$0")/../.." && pwd)
xcodebuild -version
cd "$here/ios"
curl -fsSL -o "$RUNNER_TEMP/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
unzip -q "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"
"$RUNNER_TEMP/xcodegen/bin/xcodegen" generate || exit 1
swift build --package-path "$here/tools/sim/Seed" > "$out/seed.log" 2>&1 &
seed=$!
xcodebuild build-for-testing -project Tether.xcodeproj -scheme Tether -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" CURRENT_PROJECT_VERSION=41 \
  > "$out/build.log" 2>&1
built=$?
{ grep -E -A 3 "error:|BUILD FAILED|TEST BUILD FAILED" "$out/build.log" || echo "No errors."; } | awk '!seen[$0]++' | head -n 300 > "$out/errors.txt"
grep -E "warning:" "$out/build.log" | grep -v "xcodeproj" | awk '!seen[$0]++' | head -n 80 > "$out/warnings.txt"
head -60 "$out/errors.txt"
gzip -f "$out/build.log"
[ $built = 0 ] || exit $built
wait $seed || { tail -20 "$out/seed.log"; exit 1; }
cd build/Build/Products || exit 1
if [ "$version" = 26.6 ]; then
  ditto -c -k --keepParent Debug-iphonesimulator/Tether.app "$RUNNER_TEMP/tether-app.zip"
fi
mkdir -p seed-program
cp "$here/tools/sim/Seed/.build/debug/Seed" seed-program/
cp "$here"/tools/sim/Seed/.build/debug/*.dylib seed-program/ 2>/dev/null
ls
ditto -c -k . "$RUNNER_TEMP/tether-tests-$version.zip"
ls -l "$RUNNER_TEMP"/tether-*.zip
