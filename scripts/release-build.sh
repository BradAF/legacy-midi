#!/bin/zsh
# Builds a signed, notarized release of Legacy MIDI: build/release/LegacyMIDI-<version>.zip
#
# Requires DriverKit entitlements approved by Apple for the signing team (docs/RELEASING.md),
# a "Developer ID Application" certificate in the keychain, and an App Store Connect API key
# (Admin role) so Xcode can create the Developer ID provisioning profiles.
#
# Environment:
#   TEAM_ID              Apple Developer Team ID
#   BUNDLE_ID_PREFIX     e.g. org.legacymidi.app
#   MARKETING_VERSION    e.g. 1.2.0
#   BUILD_NUMBER         driver version format: up to 4 digits, then up to 2 per part (e.g. 42)
#   ASC_KEY_PATH         path to the App Store Connect API key (.p8)
#   ASC_KEY_ID, ASC_ISSUER_ID
set -euo pipefail
cd "$(dirname "$0")/.."

: "${TEAM_ID:?}" "${BUNDLE_ID_PREFIX:?}" "${MARKETING_VERSION:?}" "${BUILD_NUMBER:?}"
: "${ASC_KEY_PATH:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"

if [[ ! "$BUILD_NUMBER" =~ '^[0-9]{1,4}(\.[0-9]{1,2}){0,2}$' ]]; then
  echo "BUILD_NUMBER '$BUILD_NUMBER' is not a valid driver version (NNNN.NN.NN)" >&2
  exit 1
fi

OUT=build/release
ARCHIVE=$OUT/LegacyMIDI.xcarchive
APP="$OUT/export/Legacy MIDI.app"
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
rm -rf "$OUT" && mkdir -p "$OUT"

# Settings for this build only, passed with -xcconfig so they override the project's settings
# without touching Config/Local.xcconfig.
cat > "$OUT/Release.xcconfig" <<XC
DEVELOPMENT_TEAM = $TEAM_ID
BUNDLE_ID_PREFIX = $BUNDLE_ID_PREFIX
MARKETING_VERSION = $MARKETING_VERSION
CURRENT_PROJECT_VERSION = $BUILD_NUMBER
XC

xcodegen generate --quiet
xcodebuild -project LegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration Release \
  -xcconfig "$OUT/Release.xcconfig" -archivePath "$ARCHIVE" "${AUTH[@]}" archive

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" "${AUTH[@]}"

# The release driver must carry the vendor-specific entitlement, never the development wildcard.
DEXT=("$APP"/Contents/Library/SystemExtensions/*.dext)
if codesign -d --entitlements - --xml "${DEXT[1]}" 2>/dev/null | grep -q '<string>\*</string>'; then
  echo "The driver is signed with the development USB entitlement (idVendor \"*\"); refusing to release." >&2
  exit 1
fi

ZIP="$OUT/LegacyMIDI-$MARKETING_VERSION.zip"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
xcrun notarytool submit "$OUT/notarize.zip" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" \
  --issuer "$ASC_ISSUER_ID" --wait
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Release: $ZIP"
