#!/bin/zsh
# Build a signed development copy and install it in /Applications for testing.
#
# Why this script exists: macOS only installs drivers from apps in /Applications, and it
# finds the driver by bundle ID. If Xcode's build copy is still around, macOS can pick that
# copy instead and refuse it ("cannot allow apps outside /Applications"). So after copying,
# the build copy is unregistered from Launch Services and deleted.
set -euo pipefail
cd "$(dirname "$0")/.."

DD=build/DD
APP="$DD/Build/Products/Debug/Legacy MIDI.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

xcodegen generate --quiet
xcodebuild -project YamahaLegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration Debug \
  -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet build

osascript -e 'tell application id "'"$(defaults read "$PWD/$APP/Contents/Info" CFBundleIdentifier)"'" to quit' 2>/dev/null || true
rm -rf "/Applications/Legacy MIDI.app"
ditto "$APP" "/Applications/Legacy MIDI.app"
codesign --verify --deep --strict "/Applications/Legacy MIDI.app"

"$LSREGISTER" -u "$APP" 2>/dev/null || true
rm -rf "$APP"
"$LSREGISTER" -f "/Applications/Legacy MIDI.app"

echo "Installed /Applications/Legacy MIDI.app"
