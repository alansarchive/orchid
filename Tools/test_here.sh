#!/bin/bash
# Runs every test on this Mac, as a copy with an ID of its own, so the real Orchid and its data stay out of it.
# It takes over the mouse, and the screen has to stay unlocked. Use: Tools/test_here.sh <folder for results>
set -u
cd "$(dirname "$0")/.."; OUT=${1:?folder for results}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
ID=com.alansarchive.orchid.beta.check
SET=(-project Orchid.xcodeproj -scheme "Orchid Beta" -derivedDataPath "$OUT/build.noindex" ARCHS=arm64 ORCHID_CHECK=.check CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
xcodebuild "${SET[@]}" build-for-testing > "$OUT/build.txt" 2>&1 || { grep error: "$OUT/build.txt"; exit 1; }
APP="$OUT/build.noindex/Build/Products/Beta/Orchid Beta.app"
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")" = $ID ] || { echo "error: the test copy has the wrong ID"; exit 1; }
[ "${2:-}" != build ] || { echo "built"; exit 0; }
RESULT="$OUT/result-$(date +%H%M%S).xcresult"
python3 Tools/fake_google.py > "$OUT/google.txt" 2>&1 & G=$!
caffeinate -di -w $$ &
trap 'kill $G 2>/dev/null' EXIT
TEST_RUNNER_ORCHID_HERE=1 xcodebuild "${SET[@]}" -resultBundlePath "$RESULT" -test-timeouts-enabled YES -default-test-execution-time-allowance 180 -maximum-test-execution-time-allowance 300 test-without-building > "$OUT/log.txt" 2>&1; R=$?
"$APP/Contents/MacOS/Orchid Beta" -demo YES -bench YES > "$OUT/bench.txt" 2>&1 & P=$!
for _ in $(seq 170); do kill -0 $P 2>/dev/null || break; sleep 1; done; kill $P 2>/dev/null
grep -E "error:|Test Case.*(passed|failed)" "$OUT/log.txt" | sort -u; grep BENCH "$OUT/bench.txt"
rm -rf "$OUT/shots"; xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT/shots" >/dev/null 2>&1
echo "R=$R"; exit $R
