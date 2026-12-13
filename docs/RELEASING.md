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
   1. Create a **Developer ID Application** certificate (Account Holder role only): in Xcode →
      Settings → Accounts → Manage Certificates, or at developer.apple.com → Certificates with
      a certificate signing request from Keychain Access (Certificate Assistant → Request a
      Certificate From a Certificate Authority → Saved to disk). If Xcode says only the
      Account Holder can, even for the Account Holder, the website may still work.
   2. Export it from Keychain Access (My Certificates, with its private key) as a `.p12` with a
      password.
3. **App Store Connect API key.**
   1. In App Store Connect → Users and Access → Integrations → App Store Connect API, create a
      key with the **Admin** role.
   2. Download the `.p8` (you can only download it once), and note the Key ID and Issuer ID.

   The build uses this key to make the Developer ID provisioning profiles, and `notarytool`
   uses it to notarize.
4. **Secrets, in the `release` environment.** The quickest way is
   `scripts/set-signing-secrets.sh` (next section), which does this step for both
   repositories. By hand:
   1. Settings → Environments → New environment, named `release`.
   2. Under **Deployment branches and tags**, choose "Selected branches and tags" and allow
      the branch `main` and tags matching `v*`. Pull requests and other branches then can't
      reach the keys.
   3. Add these as **environment secrets** (not repository secrets):

   | Secret | Value |
   |---|---|
   | `DEVELOPER_ID_CERTIFICATE_P12` | `base64 -i certificate.p12 \| pbcopy` |
   | `DEVELOPER_ID_CERTIFICATE_PASSWORD` | the `.p12` password |
   | `APPLE_TEAM_ID` | your 10-character Team ID |
   | `ASC_KEY_P8` | `base64 -i AuthKey_XXXX.p8 \| pbcopy` |
   | `ASC_KEY_ID` | the API key's Key ID |
   | `ASC_ISSUER_ID` | the Issuer ID, on the same Team Keys page, above the list of keys |

   The team and bundle ID prefix themselves are in `Config/Shared.xcconfig`; the build checks
   `APPLE_TEAM_ID` against it.

   These are the same six secrets, with the same values, as
   [MIDI Player Piano](https://github.com/BradAF/midi-player-piano)'s: one certificate and one
   API key serve both. **The certificate expires yearly** (Developer ID certificates from
   Apple's G2 authority last about 13 months): make a new one, then replace
   `DEVELOPER_ID_CERTIFICATE_P12` and its password in both repositories.

## Setting the secrets with the script

`scripts/set-signing-secrets.sh` sets the six secrets in both repositories at once, with the
GitHub command (`brew install gh`, then `gh auth login`):

```sh
scripts/set-signing-secrets.sh --check-only   # checks the files and key with Apple; uploads nothing
scripts/set-signing-secrets.sh                # the same, then sets up both repositories
```

- **It asks for:** where the `.p12` and the `.p8` are (offering the newest in Downloads or on
  the Desktop; a file dragged in from Finder works too), the `.p12`'s password (not shown), and
  the Issuer ID (on App Store Connect's Team Keys page, above the list of keys).
- **It works out:** the team ID, from the certificate, and the Key ID, from the `.p8`'s name
  (`AuthKey_<Key ID>.p8`).
- **It checks, before uploading anything:** the password opens the `.p12`; it holds a
  Developer ID Application certificate with its private key, not expired (and warns if it's
  from Apple's older authority, which ends 2027-02-01); and Apple accepts the API key (a
  read-only request for the notarization history).
- **On GitHub, for each repository:** it creates the `release` environment if it's missing and
  limits it to `main` and `v*` tags (asking first), sets the six secrets, and offers to remove
  secrets under the old names (`APPLE_CERTIFICATE`, `APPLE_ID` and the like).
- **Other repositories:** name them, e.g. `scripts/set-signing-secrets.sh BradAF/legacy-midi`.

**Each year,** when the certificate is renewed, run it again with the new `.p12`; the API key
stays. Afterwards, delete the `.p12` and `.p8`, or keep them only in a password manager.

## Making a release

The whole path, with the checks before it: [WORKFLOW.md](WORKFLOW.md).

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
archives, exports with Developer ID, checks the driver isn't using the development entitlement
and that its profile grants vendor ID 1177, notarizes, staples and zips.

**The provisioning profiles.** The export signs manually, with two Developer ID profiles,
`<prefix> Developer ID` and `<prefix>.Driver Developer ID`, which
`scripts/developer-id-profiles.py` makes through the API key and installs: it finds the
account's certificate matching the one in the keychain, reuses the profiles while they include
it, and replaces them after the certificate is renewed. (Automatic signing with an API key
didn't work: Xcode didn't see the Developer ID certificate, tried to make a cloud-managed one,
and Apple refused with "Cloud signing permission error".) The driver's profile is the one place
the approved vendor ID shows: `security cms -D -i <profile>` lists `idVendor` 1177.

**The team and bundle ID prefix** come from the project: `Config/Shared.xcconfig` holds the
official ones (neither is secret: both are in every signed copy), and `Config/Local.xcconfig`
replaces them for anyone building under another team. They must come from a config file: Xcode
names the driver it embeds in the app from these files only, so passed with `-xcconfig` or on
the command line, the app looked for `org.example.legacymidi.Driver.dext`. The version and
build number are passed on the command line. GitHub builds on the `xcode-27` runner, to match
the Xcode the project needs.

```sh
MARKETING_VERSION=1.2.0 BUILD_NUMBER=100 \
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
