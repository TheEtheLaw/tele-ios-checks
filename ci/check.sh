#!/bin/bash
# Builds the app and its tests, starts the stand-in TV, and runs what ci/what.txt says: a line for each simulated iPhone,
# its name (and "dark", to have it dark) and then the tests to run on it (none: all); "archive" builds the app for real iPhones too.
set -o pipefail
mkdir -p out build
# A new simulated iPhone takes minutes to start the first time, so they all start now, while the app is built.
N=0
while IFS='|' read -r PHONE TESTS; do
    [ -n "$PHONE" ] && [ "$PHONE" != archive ] || continue
    N=$((N + 1))
    xcrun simctl create "Phone $N" "${PHONE% dark}" 2> /dev/null > "build/phone-$N" && xcrun simctl boot "$(cat "build/phone-$N")"
done < ci/what.txt
xcodebuild -version | tee out/xcode.txt
xcodebuild build-for-testing -project HomeRemote.xcodeproj -scheme HomeRemote -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build ONLY_ACTIVE_ARCH=YES ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO > out/build.log 2>&1
BUILT=$?
grep -E '(error|warning): ' out/build.log | sed "s#$PWD/##" | sort -u | head -120 | tee out/build.txt
[ $BUILT = 0 ] || exit 1
echo "Built."

nohup standin/run.sh "Living Room" 18791 6467 6466 18799 > out/standin.txt 2>&1 &
for i in $(seq 60); do curl -s http://127.0.0.1:18799/state > /dev/null && break; sleep 1; done
ID=$(curl -s http://127.0.0.1:18799/state | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
nohup dns-sd -R "Living Room" _ethanhome._tcp local 18791 "id=$ID" v=1 > out/bonjour.txt 2>&1 &

ALL=0
N=0
while IFS='|' read -r PHONE TESTS; do
    [ -n "$PHONE" ] || continue
    if [ "$PHONE" = archive ]; then # the build for real iPhones
        bash ci/archive.sh 2>&1 | tee out/archive.txt || ALL=1
        continue
    fi
    N=$((N + 1))
    SIM=$(cat "build/phone-$N")
    [ -n "$SIM" ] || { ALL=1; echo "No $PHONE"; continue; }
    xcrun simctl bootstatus "$SIM" -b > /dev/null
    echo "$(date +%T) $PHONE is up" | tee -a out/tests.txt
    [ "$PHONE" = "${PHONE% dark}" ] || xcrun simctl ui "$SIM" appearance dark
    xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4 --operatorName "" || true
    # Without iOS's own first-time tips over the keyboard.
    xcrun simctl spawn "$SIM" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
    FILTER=()
    for t in $TESTS; do FILTER+=("-only-testing:$t"); done
    xcodebuild test-without-building -project HomeRemote.xcodeproj -scheme HomeRemote -destination "id=$SIM" \
        -derivedDataPath build -resultBundlePath "out/$N.xcresult" ${FILTER[@]+"${FILTER[@]}"} > "out/test-$N.log" 2>&1 || ALL=1
    echo "== $PHONE" | tee -a out/tests.txt
    grep -E "Test Case .*(passed|failed)|error: |Executed |TEST FAILED|crashed" "out/test-$N.log" | sed "s#$PWD/##" | head -80 | tee -a out/tests.txt
    xcrun simctl spawn "$SIM" log show --last 20m --style compact --predicate 'process CONTAINS "HomeRemote" AND subsystem != "com.apple.dt.xctest"' 2>/dev/null \
        | grep -vE 'CoreAnimation|RunningBoard|BackBoard|TextInput|com.apple.dt.xctest' > "build/phone.all" || true
    grep 'TELE' build/phone.all > "out/tele-$N.log" || true
    tail -400 build/phone.all > "out/phone-$N.log" || true
    mkdir -p "out/pictures-$N"
    xcrun xcresulttool export attachments --path "out/$N.xcresult" --output-path "out/pictures-$N" > /dev/null 2>&1 || true
    xcrun simctl shutdown "$SIM"
done < ci/what.txt
exit $ALL
