#!/bin/zsh
# Builds a signed development copy and installs it in /Applications for testing on this Mac.
# Requires XcodeGen. Signs with the team in Config/Shared.xcconfig, or your own in
# Config/Local.xcconfig (see Config/Local.xcconfig.example).
#
# macOS only installs drivers from apps in /Applications and finds them by bundle ID, so the
# build copy is unregistered from Launch Services and deleted after copying; otherwise macOS
# may pick it and refuse it ("cannot allow apps outside /Applications").
set -euo pipefail
cd "$(dirname "$0")/.."

DD=build/DD
CONFIG=${CONFIG:-Debug}
APP="$DD/Build/Products/$CONFIG/Legacy MIDI.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

xcodegen generate --quiet
# Each build needs a new driver version or macOS may keep the installed one. Drivers use the
# kext version format (up to 4 digits, then up to 2 per part), so: <day of year>.<hour>.<minute>.
BUILD_NUMBER="$((10#$(date +%j))).$((10#$(date +%H))).$((10#$(date +%M)))"
xcodebuild -project LegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration "$CONFIG" \
  -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" build

# Quit the installed app before replacing it. Match by path, not bundle ID: a copy built with a
# different bundle ID would otherwise keep running and act on a driver that no longer exists.
osascript -e 'tell application "Legacy MIDI" to quit' 2>/dev/null || true
pkill -f "/Applications/Legacy MIDI.app/Contents/MacOS/" 2>/dev/null || true
rm -rf "/Applications/Legacy MIDI.app"
ditto "$APP" "/Applications/Legacy MIDI.app"
codesign --verify --deep --strict "/Applications/Legacy MIDI.app"

"$LSREGISTER" -u "$APP" 2>/dev/null || true
rm -rf "$APP"
"$LSREGISTER" -f "/Applications/Legacy MIDI.app"

echo "Installed /Applications/Legacy MIDI.app (build $BUILD_NUMBER)"
