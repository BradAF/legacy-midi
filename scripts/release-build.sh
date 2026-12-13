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

# Settings for this build only, in Config/Build.xcconfig, which Shared.xcconfig includes after
# Local.xcconfig (so they win) and which is removed when the script ends. They can't be passed
# with -xcconfig or on the command line: Xcode names the driver it embeds in the app from the
# project's config files only, so it would look for org.example.legacymidi.Driver.dext.
trap 'rm -f Config/Build.xcconfig' EXIT
cat > Config/Build.xcconfig <<XC
DEVELOPMENT_TEAM = $TEAM_ID
BUNDLE_ID_PREFIX = $BUNDLE_ID_PREFIX
MARKETING_VERSION = $MARKETING_VERSION
CURRENT_PROJECT_VERSION = $BUILD_NUMBER
XC

xcodegen generate --quiet
xcodebuild -project LegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration Release \
  -archivePath "$ARCHIVE" "${AUTH[@]}" archive

# Exported with manual signing: the Developer ID profiles for the certificate in the keychain,
# made or reused through the API key (scripts/developer-id-profiles.py says why).
SIGNING=$(python3 -I scripts/developer-id-profiles.py "$ASC_KEY_PATH" "$ASC_KEY_ID" "$ASC_ISSUER_ID" \
  "$TEAM_ID" "$BUNDLE_ID_PREFIX" "$BUNDLE_ID_PREFIX.Driver")
CERT_SHA1=$(plutil -extract certificate raw -o - - <<<"$SIGNING")
APP_PROFILE=$(plutil -extract "profiles.${BUNDLE_ID_PREFIX//./\\.}" raw -o - - <<<"$SIGNING")
DRIVER_PROFILE=$(plutil -extract "profiles.${BUNDLE_ID_PREFIX//./\\.}\\.Driver" raw -o - - <<<"$SIGNING")

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>$CERT_SHA1</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>$BUNDLE_ID_PREFIX</key><string>$APP_PROFILE</string>
    <key>$BUNDLE_ID_PREFIX.Driver</key><string>$DRIVER_PROFILE</string>
  </dict>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export"

# The release driver must carry the vendor-specific entitlement, never the development wildcard.
DEXT=("$APP"/Contents/Library/SystemExtensions/*.dext)
if codesign -d --entitlements - --xml "${DEXT[1]}" 2>/dev/null | grep -q '<string>\*</string>'; then
  echo "The driver is signed with the development USB entitlement (idVendor \"*\"); refusing to release." >&2
  exit 1
fi
# And Apple's profile must grant Yamaha's vendor ID (1177); the developer portal doesn't show it.
if ! security cms -D -i "${DEXT[1]}/embedded.provisionprofile" 2>/dev/null \
    | plutil -extract Entitlements.com\\.apple\\.developer\\.driverkit\\.transport\\.usb xml1 -o - - \
    | grep -q '<integer>1177</integer>'; then
  echo "The driver's provisioning profile doesn't grant USB vendor ID 1177; refusing to release." >&2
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
