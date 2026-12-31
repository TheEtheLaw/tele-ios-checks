#!/bin/bash
# The app built for real iPhones, as it goes to Apple, and a look at what's in it. The export signs it with Apple's own
# certificate (ci/release.sh); until then it carries what the app may do (its App Group) in a signature of no one's.
set -euo pipefail
mkdir -p out
xcodebuild archive -project HomeRemote.xcodeproj -scheme HomeRemote -destination 'generic/platform=iOS' -derivedDataPath build \
    -archivePath build/HomeRemote.xcarchive CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
    > out/archive.log 2>&1 || { grep -E 'error: ' out/archive.log | sort -u | head -40; exit 1; }
A=build/HomeRemote.xcarchive/Products/Applications/HomeRemote.app
for x in "$A/PlugIns/HomeRemoteShare.appex" "$A"; do
    codesign --force --sign - --entitlements Config/HomeRemote.entitlements --generate-entitlement-der "$x"
done
p() { /usr/libexec/PlistBuddy -c "Print $1" "$2/Info.plist" 2>/dev/null | tr '\n' ' '; }
for x in "$A" "$A/PlugIns/HomeRemoteShare.appex"; do
    echo "$(basename "$x"): $(du -sh "$x" | cut -f1), $(p CFBundleIdentifier "$x"), version $(p CFBundleShortVersionString "$x")($(p CFBundleVersion "$x")), iOS $(p MinimumOSVersion "$x")+, SDK $(p DTSDKName "$x"), families $(p UIDeviceFamily "$x")"
    echo "  $(ls "$x" | tr '\n' ' ')"
    codesign -d --entitlements - --xml "$x" 2>/dev/null | plutil -convert json -o - - | head -c 300
    echo
done
echo "  network: $(p NSLocalNetworkUsageDescription "$A")| $(p NSBonjourServices "$A")| encryption $(p ITSAppUsesNonExemptEncryption "$A")| icon $(p CFBundleIcons "$A")"
