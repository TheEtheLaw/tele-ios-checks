#!/bin/bash
# check.sh PHONE [TESTS [IOS [OLDER]]]: builds the app and its tests, starts the stand-in TV, and runs the tests (none named:
# all) on a new simulated iPhone of that name ("iPhone 17 Pro dark": with it dark). IOS ("27.2"): with that iOS, by the Xcode
# of that number; "26.5 by 27.2": iOS 26.5, by Xcode 27.2. OLDER: the app isn't built here, it's in build/Build/Products as an
# older Xcode built it ("build" for the phone's name makes that). "archive" for the name builds the app for real iPhones.
set -o pipefail
PHONE=$1
TESTS=$2
IOS=$3
OLDER=$4
BY=${IOS##* by }
IOS=${IOS%% by *}
[ -n "$BY" ] && export DEVELOPER_DIR=/Applications/Xcode_$BY.app/Contents/Developer
mkdir -p out build
xcodebuild -version | tee out/xcode.txt
if [ "$PHONE" = archive ]; then
    bash ci/archive.sh 2>&1 | tee out/archive.txt
    exit
fi
build() {
    xcodebuild build-for-testing -project HomeRemote.xcodeproj -scheme HomeRemote -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath build ONLY_ACTIVE_ARCH=YES ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO > out/build.log 2>&1
    BUILT=$?
    grep -E '(error|warning): ' out/build.log | sed "s#$PWD/##" | sort -u | head -120 | tee out/build.txt
    [ $BUILT = 0 ] || exit 1
    echo "Built."
}
[ "$PHONE" = build ] && { build; exit; }
if [ -n "$IOS" ] && ! xcrun simctl list runtimes | grep -q "^iOS $IOS "; then # not on this Mac yet: from Apple, a few minutes
    echo "$(date +%T) fetching iOS $IOS"
    xcodebuild -downloadPlatform iOS -buildVersion "$IOS" -architectureVariant arm64 > out/ios.txt 2>&1 || xcodebuild -downloadPlatform iOS -buildVersion "$IOS" >> out/ios.txt 2>&1
    tail -2 out/ios.txt | cut -c1-200
    # Its system files are made ready first: done by themselves at its first start, they'd take the Mac's whole strength for many minutes.
    xcrun simctl runtime dyld_shared_cache update --all > /dev/null 2>&1 || echo "(not made ready ahead)"
    echo "$(date +%T) $(xcrun simctl list runtimes | grep "^iOS $IOS ")"
fi
# It takes minutes to start the first time, so it starts now, while the app is built.
SIM=$(xcrun simctl create "Phone" "${PHONE% dark}" ${IOS:+"com.apple.CoreSimulator.SimRuntime.iOS-${IOS//./-}"}) || exit 1
xcrun simctl boot "$SIM"
WHAT=(-project HomeRemote.xcodeproj -scheme HomeRemote -derivedDataPath build)
if [ -n "$OLDER" ]; then WHAT=(-xctestrun "$(ls build/Build/Products/*.xctestrun | head -1)"); else build; fi

nohup standin/run.sh "Living Room" 18791 6467 6466 18799 > out/standin.txt 2>&1 &
for i in $(seq 60); do curl -s http://127.0.0.1:18799/state > /dev/null && break; sleep 1; done
ID=$(curl -s http://127.0.0.1:18799/state | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
nohup dns-sd -R "Living Room" _ethanhome._tcp local 18791 "id=$ID" v=1 > out/bonjour.txt 2>&1 &

# (The simulators' own service can stop in the middle of it, most of all when an iOS that was just fetched starts for the first time.)
for i in 1 2 3; do
    xcrun simctl bootstatus "$SIM" -b > /dev/null 2>&1
    sleep 5
    xcrun simctl list devices | grep "$SIM" | grep -q Booted && break
    echo "$(date +%T) it isn't up: once more"
    xcrun simctl boot "$SIM"
done
echo "$(date +%T) $PHONE is up${IOS:+, with iOS $IOS}" | tee out/tests.txt
[ "$PHONE" = "${PHONE% dark}" ] || xcrun simctl ui "$SIM" appearance dark
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4 --operatorName "" || true
# Without iOS's own first-time tips over the keyboard.
xcrun simctl spawn "$SIM" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
FILTER=()
for t in $TESTS; do FILTER+=("-only-testing:$t"); done
for i in 1 2 3; do
    rm -rf out/tests.xcresult
    xcodebuild test-without-building "${WHAT[@]}" -destination "id=$SIM" -resultBundlePath out/tests.xcresult \
        ${FILTER[@]+"${FILTER[@]}"} > out/test.log 2>&1
    GOOD=$?
    grep -q "Unable to find a device matching" out/test.log || break # Xcode's look at the simulators came to nothing
    echo "$(date +%T) Xcode didn't find it: once more"
    xcrun simctl list devices | grep -A3 "iOS ${IOS:-2}" | head -6
    sleep 30
    xcrun simctl boot "$SIM" 2> /dev/null
    xcrun simctl bootstatus "$SIM" -b > /dev/null 2>&1
done
grep -E "Test Case .*(passed|failed)|error: |Executed |TEST FAILED|crashed" out/test.log | sed "s#$PWD/##" | head -80 | tee -a out/tests.txt
xcrun simctl spawn "$SIM" log show --last 20m --style compact --predicate 'process CONTAINS "HomeRemote" AND subsystem != "com.apple.dt.xctest"' 2>/dev/null \
    | grep -vE 'CoreAnimation|RunningBoard|BackBoard|TextInput|com.apple.dt.xctest' | tail -400 > out/phone.log || true
mkdir -p out/pictures
xcrun xcresulttool export attachments --path out/tests.xcresult --output-path out/pictures > /dev/null 2>&1 || true
exit $GOOD
