#!/bin/bash
# Puts a job's results in the prerelease sim-log, where they can be read without signing in.   publish.sh <name> <folder>
name=$1 out=$2
echo "commit: $GITHUB_SHA  run: $GITHUB_RUN_NUMBER  job: $name  result: $RESULT  at: $(date -u +%H:%M)" > "$out/status.txt"
(cd "$out" && zip -qr "$RUNNER_TEMP/$name.zip" .)
ls -l "$RUNNER_TEMP/$name.zip"
gh release view sim-log -R "$GITHUB_REPOSITORY" > /dev/null 2>&1 ||
  gh release create sim-log -R "$GITHUB_REPOSITORY" --prerelease --target "$GITHUB_SHA" --title "Simulator pictures" \
    --notes "Pictures of Tether in a simulator with made-up data, for testing. Not a build to install." || sleep 5
cp "$out/status.txt" "$RUNNER_TEMP/$name-status.txt"
gh release upload sim-log "$RUNNER_TEMP/$name.zip" -R "$GITHUB_REPOSITORY" --clobber
gh release upload sim-log "$RUNNER_TEMP/$name-status.txt" -R "$GITHUB_REPOSITORY" --clobber
