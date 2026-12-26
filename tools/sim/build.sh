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

# Build 41, the one on the owner's iPhone, for the part that updates it. It never changes, so it's kept with the results.
old=4754e876c9910be4cbe5c34e932323c07e04b1e6
cd "$here" || exit 1
git fetch -q --depth 1 origin $old && git worktree add -q "$RUNNER_TEMP/build41" $old || exit 1
if [ "$version" = 26.6 ]; then
  gh release download sim-log -R "$GITHUB_REPOSITORY" -p tether-app-41.zip -D "$RUNNER_TEMP" 2>/dev/null && exit 0
  cd "$RUNNER_TEMP/build41/ios" || exit 1
  python3 - <<'P'
text = open("project.yml").read()
where = "    info:\n      path: Generated/Info.plist\n"
assert text.count(where) == 1
open("project.yml", "w").write(text.replace(where, """    entitlements:
      path: Generated/Sim.entitlements
      properties:
        com.apple.developer.healthkit: true
""" + where))
P
  "$RUNNER_TEMP/xcodegen/bin/xcodegen" generate || exit 1
  xcodebuild build -project Tether.xcodeproj -scheme Tether -configuration Debug \
    -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" CURRENT_PROJECT_VERSION=41 \
    > "$out/build41.log" 2>&1 || { grep -A 3 "error:" "$out/build41.log" | head -40; exit 1; }
  gzip -f "$out/build41.log"
  ditto -c -k --keepParent build/Build/Products/Debug-iphonesimulator/Tether.app "$RUNNER_TEMP/tether-app-41.zip"
  gh release upload sim-log "$RUNNER_TEMP/tether-app-41.zip" -R "$GITHUB_REPOSITORY" --clobber || true
else
  # Its own code makes the data it would have left.
  mkdir -p "$RUNNER_TEMP/build41/tools/sim"
  cp -R tools/sim/Seed "$RUNNER_TEMP/build41/tools/sim/Seed"
  rm -rf "$RUNNER_TEMP/build41/tools/sim/Seed/.build"
  swift build --package-path "$RUNNER_TEMP/build41/tools/sim/Seed" > "$out/seed41.log" 2>&1 || { tail -20 "$out/seed41.log"; exit 1; }
  products="$here/ios/build/Build/Products"
  mkdir -p "$products/seed-program-41"
  cp "$RUNNER_TEMP/build41/tools/sim/Seed/.build/debug/Seed" "$products/seed-program-41/"
  rm "$RUNNER_TEMP/tether-tests-$version.zip"
  (cd "$products" && ditto -c -k . "$RUNNER_TEMP/tether-tests-$version.zip")
fi
