# Releasing

Releases are built, signed and notarized by GitHub Actions (`.github/workflows/release.yml`):

| Event | Result |
|---|---|
| CI passes on `main` | The **latest-build** pre-release is replaced with a build of that commit. A newer merge cancels an older run still in progress, so several merges close together produce one build. |
| A `v*` tag is pushed | The tests run, then a permanent release such as **Legacy MIDI 1.2.0** is published with generated release notes |

Signing requires DriverKit entitlements approved by Apple for the team that signs, so this only
works after the one-time setup below. Until then, `main` runs skip the signed build with a
notice, and the CI workflow still uploads an unsigned build (it proves the code compiles, but it
can't be installed).

## One-time setup

1. **Entitlements.** Request them at
   [developer.apple.com/contact/request/system-extension](https://developer.apple.com/contact/request/system-extension/):
   - `com.apple.developer.driverkit.transport.usb` with `idVendor` 1177;
   - `com.apple.developer.driverkit.family.midi`.

   Apple replies by email. Once approved, the capabilities appear on the driver's App ID
   (`<prefix>.Driver`) under Certificates, Identifiers & Profiles.
2. **Developer ID certificate.**
   1. In Xcode → Settings → Accounts → Manage Certificates, create a **Developer ID Application**
      certificate (Account Holder role).
   2. Export it from Keychain Access as a `.p12` with a password.
3. **App Store Connect API key.**
   1. In App Store Connect → Users and Access → Integrations → App Store Connect API, create a
      key with the **Admin** role.
   2. Download the `.p8` (you can only download it once), and note the Key ID and Issuer ID.

   Xcode uses this key to create and update the Developer ID provisioning profiles, and
   `notarytool` uses it to notarize.
4. **Repository secrets** (Settings → Secrets and variables → Actions):

   | Secret | Value |
   |---|---|
   | `DEVELOPER_ID_CERTIFICATE_P12` | `base64 -i certificate.p12 \| pbcopy` |
   | `DEVELOPER_ID_CERTIFICATE_PASSWORD` | the `.p12` password |
   | `APPLE_TEAM_ID` | your 10-character Team ID |
   | `ASC_KEY_P8` | `base64 -i AuthKey_XXXX.p8 \| pbcopy` |
   | `ASC_KEY_ID` | the API key's Key ID |
   | `ASC_ISSUER_ID` | the API key's Issuer ID |

   Optionally, set the repository **variable** `BUNDLE_ID_PREFIX` if you don't use
   `org.legacymidi.app`.

## Making a release

1. Make sure `main` is green, and run the [hardware test](../Tests/Hardware/README.md) with a
   real keyboard on the commit you're releasing.
2. Set `MARKETING_VERSION` in `Config/Shared.xcconfig` to the new version and merge that change.
3. Tag and push:
   ```sh
   git tag v1.2.0
   git push origin v1.2.0
   ```
4. When the workflow finishes, edit the release notes on GitHub if needed.
5. Download the release on a Mac that has never had a development build, and run through the
   README's Install steps.

## Version numbers

- **Marketing version** (`1.2.0`, shown to people): from the tag for releases, and from
  `Config/Shared.xcconfig` for latest builds.
- **Build number** (`CFBundleVersion`): the workflow's run number. A driver's build number must
  use the old kext format (up to four digits, then up to two per part), and must increase so
  macOS replaces the installed driver.

## Building a release on your Mac

`scripts/release-build.sh` is the script the workflow runs, and it works locally too: it
archives, exports with Developer ID, checks the driver isn't using the development entitlement,
notarizes, staples and zips. It doesn't modify `Config/Local.xcconfig`.

```sh
TEAM_ID=… BUNDLE_ID_PREFIX=org.legacymidi.app MARKETING_VERSION=1.2.0 BUILD_NUMBER=100 \
ASC_KEY_PATH=~/keys/AuthKey_XXXX.p8 ASC_KEY_ID=… ASC_ISSUER_ID=… \
scripts/release-build.sh
```

## Dependencies

The project uses no third-party code libraries: only Apple's SDKs, which come with Xcode.

- **Dependabot** (`.github/dependabot.yml`) opens a monthly pull request when the GitHub Actions
  used by the workflows have new versions. Merge it when CI passes.
- **New Xcode and macOS versions** can't be handled by a bot. Each summer, install the macOS
  beta and run the tests and the hardware test. Fix anything Apple changed before the autumn
  release.
