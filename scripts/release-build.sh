#!/bin/zsh
# Builds a signed, notarized release of Legacy MIDI: build/release/LegacyMIDI-<version>.zip
#
# Requires DriverKit entitlements approved by Apple for the signing team (docs/RELEASING.md),
# a "Developer ID Application" certificate in the keychain, and an App Store Connect API key
# (Admin role) so Xcode can create the Developer ID provisioning profiles.
#
# The team and bundle ID prefix are the project's own (Config/Shared.xcconfig, or
# Config/Local.xcconfig when building under another team).
#
# Environment:
#   MARKETING_VERSION    e.g. 1.2.0
#   BUILD_NUMBER         driver version format: up to 4 digits, then up to 2 per part (e.g. 42)
#   ASC_KEY_PATH         path to the App Store Connect API key (.p8)
#   ASC_KEY_ID, ASC_ISSUER_ID
#   TEAM_ID              optional: checked against the project's team
set -euo pipefail
cd "$(dirname "$0")/.."

: "${MARKETING_VERSION:?}" "${BUILD_NUMBER:?}"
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

xcodegen generate --quiet
# The project's team and bundle ID prefix.
setting() {
  xcodebuild -project LegacyMIDI.xcodeproj -target LegacyMIDI -configuration Release \
    -showBuildSettings 2>/dev/null | awk -v k="$1" '$1 == k { print $3; exit }'
}
BUNDLE_ID_PREFIX=$(setting BUNDLE_ID_PREFIX)
PROJECT_TEAM=$(setting DEVELOPMENT_TEAM)
if [[ -n "${TEAM_ID:-}" && "$TEAM_ID" != "$PROJECT_TEAM" ]]; then
  echo "TEAM_ID $TEAM_ID isn't the project's team ($PROJECT_TEAM, in Config/*.xcconfig)." >&2
  exit 1
fi
TEAM_ID=$PROJECT_TEAM
echo "Building $BUNDLE_ID_PREFIX $MARKETING_VERSION ($BUILD_NUMBER) for team $TEAM_ID"

# The version and build number can be given on the command line (unlike the prefix: Xcode
# names the driver it embeds from the config files only).
xcodebuild -project LegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration Release \
  -archivePath "$ARCHIVE" "${AUTH[@]}" \
  MARKETING_VERSION="$MARKETING_VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive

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
