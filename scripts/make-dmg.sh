#!/bin/zsh
# Builds a signed development copy and puts it in a disk image to drag into Applications:
# build/dmg/LegacyMIDI-<version>-<build>.dmg, opened when done. Like dev-install.sh, the copy
# only runs on Macs registered in the developer account (Config/Local.xcconfig); public
# releases are built by scripts/release-build.sh.
#
# After dragging the app to Applications, eject the disk image before clicking Install Driver:
# macOS finds the driver by bundle ID and may pick the copy on the disk image, which it refuses
# ("cannot allow apps outside /Applications").
#
# MARKETING_VERSION=0.0.9 scripts/make-dmg.sh builds it as another version, e.g. an older one to
# test the update check against a published release.
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/.."

DD=build/DD
CONFIG=${CONFIG:-Debug}
APP="$DD/Build/Products/$CONFIG/Legacy MIDI.app"
STAGE=build/dmg/stage
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

xcodegen generate --quiet
# A new driver version for every build, or macOS may keep the installed one (see dev-install.sh).
BUILD_NUMBER="$((10#$(date +%j))).$((10#$(date +%H))).$((10#$(date +%M)))"
xcodebuild -project LegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration "$CONFIG" \
  -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" ${MARKETING_VERSION:+MARKETING_VERSION=$MARKETING_VERSION} build
codesign --verify --deep --strict "$APP"
VERSION=$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)

# The disk image holds the app and a link to Applications, to drag it onto.
rm -rf "$STAGE" && mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Legacy MIDI.app"
ln -s /Applications "$STAGE/Applications"
DMG="build/dmg/LegacyMIDI-$VERSION-$BUILD_NUMBER.dmg"
rm -f "$DMG"
hdiutil create -quiet -volname "Legacy MIDI $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"

# Don't leave build copies registered, so macOS only ever finds the one in Applications.
for copy in "$APP" "$STAGE/Legacy MIDI.app"; do
  "$LSREGISTER" -u "$copy" 2>/dev/null || true
done
rm -rf "$APP" "$STAGE"

echo "Built $DMG (version $VERSION, build $BUILD_NUMBER)"
open "$DMG"
