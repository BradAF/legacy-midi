# From a change to a release

The steps, in order, for checking a change, merging it and releasing it. Each step says what
it catches. For the signing keys and how releases are built, see [RELEASING.md](RELEASING.md).

The Xcode app isn't needed for any of this: the scripts use Xcode's command-line tools. To work
in Xcode, run `xcodegen generate` and open `LegacyMIDI.xcodeproj`.

## 1. Check it on your Mac

In Terminal, in the project folder:

```sh
scripts/test.sh            # every automated test: the driver's C++ and the app's Swift
scripts/build-unsigned.sh  # the app and driver compile, as CI builds them
```

These are what GitHub runs on a pull request. They need no keyboard and no signing.

## 2. Try it with the keyboard

```sh
scripts/make-dmg.sh        # a dev-signed build, in a .dmg that opens when done
```

1. Drag the app to Applications, replacing the old one.
2. **Eject the disk image** before clicking Install Driver (macOS may otherwise find the copy
   on the disk image and refuse it).
3. Open Legacy MIDI, click **Install Driver**, and run through the
   [hardware test](../Tests/Hardware/README.md) with the keyboard: ports appear, notes go both
   ways, the driver stops cleanly when the keyboard is switched off.

The development build runs only on Macs registered in the developer account
(`Config/Local.xcconfig`).

## 3. A signed build on your Mac (before the first release, and after signing changes)

The release build signs with the Developer ID certificate, makes or reuses the app's and
driver's Developer ID provisioning profiles through the API key (with the approved
entitlements), checks the driver is limited to Yamaha's vendor ID
(1177), and has Apple notarize it. Doing it here first means a problem shows up in minutes,
not halfway through a GitHub run:

```sh
TEAM_ID=UTMYDL859R BUNDLE_ID_PREFIX=org.legacymidi.app MARKETING_VERSION=0.1.0 BUILD_NUMBER=1 \
ASC_KEY_PATH=~/path/to/AuthKey_XXXXXXXXXX.p8 ASC_KEY_ID=XXXXXXXXXX ASC_ISSUER_ID=<issuer id> \
scripts/release-build.sh
```

It ends with `build/release/LegacyMIDI-<version>.zip`. If it says the certificate is
ambiguous, two valid Developer ID certificates are in the keychain: delete the older one in
Keychain Access. Installing this build on a Mac that has never had a development build is
the truest test.

## 4. Branch, pull request, merge

```sh
git switch -c short-description-of-the-change
git add -A
git commit -m "What changed and why"
git push -u origin HEAD
```

GitHub prints a link to open a pull request; open it. CI runs the tests and an unsigned build.
When it's green, **Merge**, then locally:

```sh
git switch main && git pull
git branch -d short-description-of-the-change
```

Once the signing secrets are set, every merge to `main` also publishes a signed **Latest
build** pre-release (the update check doesn't offer pre-releases).

## 5. Release

1. **The version.** Set `MARKETING_VERSION` in `Config/Shared.xcconfig` and merge that. (The
   first release is 0.1.0, already set.)
2. **The signing keys,** once (and again each year for the certificate):
   `scripts/set-signing-secrets.sh` ([RELEASING.md](RELEASING.md#setting-the-secrets-with-the-script)).
3. **The hardware test** (step 2) on the commit being released.
4. **Tag it:**
   ```sh
   git switch main && git pull
   git tag v0.1.0
   git push origin v0.1.0
   ```
   The workflow tests, builds, signs, notarizes and **publishes** the release, with notes
   generated from the merged pull requests (edit them on GitHub if needed).
5. **Download it** from the release on a Mac that has never had a development build, and run
   through the README's Install steps.

## 6. Test the update check

The app offers an update only when the published release is newer than itself, so the
release just published won't announce itself. Either:

- **A build that's older** (quickest): `MARKETING_VERSION=0.0.9 scripts/make-dmg.sh`, install
  it, and use **Check for Updates…**. It should offer the published release.
- **Or the next release:** keep the release installed, and when the next one is published, it
  should offer it.

## When GitHub's checks fail without a change of yours

This project uses no third-party code libraries, so there's no dependency advisory check to
turn red by itself. What can change underneath it is GitHub's macOS runner: a new Xcode or
macOS image can break the build. The failing step's log says what; the runner image's
release notes say what changed.
