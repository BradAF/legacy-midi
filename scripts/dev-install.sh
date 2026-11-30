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
CONFIG=${CONFIG:-Debug}
APP="$DD/Build/Products/$CONFIG/Legacy MIDI.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

xcodegen generate --quiet
# Every test build gets a new build number: macOS may keep the already-installed driver
# instead of replacing it if the version hasn't changed. Drivers must use the old kext
# version format (up to 4 digits, then up to 2 digits per part, e.g. 1.2.3), so the number
# is <day of year>.<hour>.<minute>, e.g. 334.8.58. (Resets at New Year; dev builds only.)
BUILD_NUMBER="$((10#$(date +%j))).$((10#$(date +%H))).$((10#$(date +%M)))"
xcodebuild -project YamahaLegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration "$CONFIG" \
  -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" build

osascript -e 'tell application id "'"$(defaults read "$PWD/$APP/Contents/Info" CFBundleIdentifier)"'" to quit' 2>/dev/null || true
rm -rf "/Applications/Legacy MIDI.app"
ditto "$APP" "/Applications/Legacy MIDI.app"
codesign --verify --deep --strict "/Applications/Legacy MIDI.app"

"$LSREGISTER" -u "$APP" 2>/dev/null || true
rm -rf "$APP"
"$LSREGISTER" -f "/Applications/Legacy MIDI.app"

echo "Installed /Applications/Legacy MIDI.app (build $BUILD_NUMBER)"
