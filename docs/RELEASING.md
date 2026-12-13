# Releasing

Releases are built, signed and notarized by GitHub Actions (`.github/workflows/release.yml`):

| Event | Result |
|---|---|
| CI passes on `main` | The **latest-build** pre-release is replaced with a build of that commit |
| A `v*` tag is pushed | The tests run, then a permanent release such as **Legacy MIDI 1.2.0** is published |

## Signing

Distributing the driver needs DriverKit entitlements that Apple approves for the signing team:
`com.apple.developer.driverkit.transport.usb` (vendor ID 1177) and
`com.apple.developer.driverkit.family.midi`. Without them, `main` runs skip the signed build
with a notice, and tag runs fail.

The keys are secrets in the repository's `release` environment, which only `main` and `v*`
tags can use; pull requests never reach them.

| Secret | What it is |
|---|---|
| `DEVELOPER_ID_CERTIFICATE_P12`, `DEVELOPER_ID_CERTIFICATE_PASSWORD` | The Developer ID Application certificate (`.p12`, as base64) and its password |
| `APPLE_TEAM_ID` | The signing team, checked against `Config/Shared.xcconfig` |
| `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | An App Store Connect API key (Admin role): it makes the Developer ID provisioning profiles and notarizes |

`scripts/set-signing-secrets.sh` sets them from the `.p12` and `.p8` files, checking them with
Apple first.

## Making a release

1. Set `MARKETING_VERSION` in `Config/Shared.xcconfig` and merge that.
2. Run the [hardware test](../Tests/Hardware/README.md) with a real keyboard on that commit.
3. Tag `main` and push the tag: `git tag v1.2.0 && git push origin v1.2.0`.

**Build numbers** are the workflow's run number. A driver's build number must use the old kext
format (up to four digits, then up to two per part) and must increase, so macOS replaces the
installed driver.

## Building a release locally

`scripts/release-build.sh` is what the workflow runs:

```sh
MARKETING_VERSION=1.2.0 BUILD_NUMBER=100 \
ASC_KEY_PATH=~/keys/AuthKey_XXXX.p8 ASC_KEY_ID=… ASC_ISSUER_ID=… \
scripts/release-build.sh
```

It archives, exports with the Developer ID profiles that `scripts/developer-id-profiles.py`
makes or reuses through the API key, checks the driver is limited to vendor ID 1177, then
notarizes, staples and zips. The team and bundle ID prefix come from `Config/Shared.xcconfig`
(or `Config/Local.xcconfig` when building under another team).

## Dependencies

The project uses no third-party code libraries: only Apple's SDKs. Dependabot proposes updates
to the GitHub Actions the workflows use. New Xcode and macOS versions are checked by hand each
summer with the betas.
