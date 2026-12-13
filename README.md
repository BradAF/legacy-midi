# Legacy MIDI

[![CI](https://github.com/BradAF/legacy-midi/actions/workflows/ci.yml/badge.svg)](https://github.com/BradAF/legacy-midi/actions/workflows/ci.yml)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

**Modern macOS support for older USB MIDI keyboards, starting with Yamaha.**

Legacy MIDI is a driver and companion app for older Yamaha USB keyboards. These keyboards send
standard USB-MIDI, but they label their USB interface "vendor specific", so macOS's built-in
driver ignores them. Yamaha's own "USB-MIDI Driver" for them has been discontinued. The same
approach can support other makers' older devices with this problem in the future.

Legacy MIDI uses Apple's current driver technology
([MIDIDriverKit](https://developer.apple.com/documentation/mididriverkit)), so the keyboard works
with **GarageBand**, **Logic Pro**, other music apps, and **piano-lesson websites** (Web MIDI)
in both directions.

> **Not affiliated with Yamaha.** Legacy MIDI is an independent open-source project. It is not
> made, endorsed, supported or reviewed by Yamaha Corporation or its subsidiaries. "Yamaha" and
> model names are trademarks of their owners and are used only to identify compatible hardware.
> Legacy MIDI contains no Yamaha code: it was written from public specifications and from
> observing the keyboard's own USB descriptions. Use it at your own risk (see [License](#license)).

## Features

- **Driver:** makes supported keyboards appear as standard MIDI devices in every app.
  - Notes, controls and SysEx work in both directions.
  - Runs only while a keyboard is connected; nothing runs otherwise.
- **Setup:** installs, updates and removes the driver in one click. It can also remove
  Yamaha's old driver, and it recovers on its own from a driver that is stuck shutting down.
- **Monitor:** shows incoming MIDI messages and sends a test note to the keyboard.
- **Routing:** forwards one MIDI port to another, replacing Yamaha's old "USB-MIDI Patch"
  panel. Routes keep working when the app is closed.
- **Diagnostics:** **Copy Diagnostic Info** copies a report for bug reports and
  new-keyboard requests. It contains no personal information.
- **Uninstall:** **Uninstall Legacy MIDI** removes everything the app added.

## Supported keyboards

| Model | USB product ID | Status |
|---|---|---|
| DGX-205 | `0x1031` | Tested |

Other older Yamaha USB keyboards are **likely to work** without changes. The driver is offered
every Yamaha USB interface laid out like these keyboards' MIDI interface. It reads each one's
own description and only uses interfaces that really contain MIDI.

If you try another model, please
[report it](https://github.com/BradAF/legacy-midi/issues/new?template=keyboard-report.yml),
whether or not it works. Paste the output of **Copy Diagnostic Info** (on the keyboard's row in
the Setup tab).

Keyboards with a standard ("class-compliant") USB-MIDI interface already work with macOS and
don't need Legacy MIDI. The app tells you when that's the case.

## Requirements

- A Mac running **macOS 27** or later.
- A USB cable from the keyboard's **USB TO HOST** port to the Mac (adapters and hubs are fine).

## Install

Download the latest numbered release from the
[Releases](https://github.com/BradAF/legacy-midi/releases) page. A **Latest build**
pre-release is also available, built automatically from every change to `main`; use it
only if you want to try a fix before it's released.

> Signed downloads will appear once Apple has approved the project's DriverKit entitlements.
> Until then, Legacy MIDI can be [built from source](#building-from-source).

1. Move **Legacy MIDI.app** to your **Applications** folder and open it. macOS only installs
   drivers from apps in Applications.
2. If Yamaha's old driver is installed, click **Remove Yamaha's Old Driver…** and enter your
   password.
3. Click **Install Driver**. If macOS asks, open **System Settings → General → Login Items &
   Extensions → Driver Extensions** and turn on **Legacy MIDI**.
4. Turn the keyboard on. It should show **Ready**.

## Use

- **GarageBand and other music apps** find the keyboard automatically once it shows Ready.
- **Piano-lesson websites** use Web MIDI. Use **Chrome**, **Edge** or another Chromium-based
  browser. Firefox also works, but first asks you to install a small "site permission" add-on
  for each website. Safari doesn't support Web MIDI.
- **Monitor tab:** choose the keyboard under *Listen to* and play; messages appear in the
  list. *Play Middle C* sends a note to the keyboard.
- **Routing tab:** forward one MIDI port to another, for example to play a software instrument
  from the keyboard while another app is listening. Routes stay active after you quit the app.

The app is only needed for setup, monitoring and routing. You don't need to keep it open.

## Updating

When it opens, the app asks GitHub whether a newer release is published and, if so, shows a
banner with a link to download it. Nothing else is sent. You can turn this off, or check by
hand, under *Setup → Updates* (also **Legacy MIDI → Check for Updates…**).

Install the new version of the app, open it and click **Install Driver**. If the keyboard is on,
macOS keeps the previous driver running until the keyboard is switched off. The app says so;
switch the keyboard off and on to finish the update.

## Uninstalling

Click **Uninstall Legacy MIDI…** at the bottom of the Setup tab. It removes:
- your routes;
- the driver;
- the app's settings;
- the app itself, which goes to the Trash.

## Troubleshooting

| Symptom | What to do |
|---|---|
| Keyboard stays on **Waiting for driver** | Check that the driver is enabled in System Settings → General → Login Items & Extensions → Driver Extensions. Switch the keyboard off and on. If it still doesn't change, your model may not be recognised yet: use **Copy Diagnostic Info** and [report it](https://github.com/BradAF/legacy-midi/issues/new?template=keyboard-report.yml). |
| "Updated. Turn your keyboard off and on…" | Normal after an update; see [Updating](#updating). |
| Install fails with error 4 | A previous driver version didn't shut down. The app offers to stop it (it asks for your password) and retries. If that doesn't help, restart the Mac. |
| The keyboard doesn't appear in a website | Use Chrome or Edge, and allow MIDI access when the site asks. |

## Building from source

**Step by step, from a change to a release:** [docs/WORKFLOW.md](docs/WORKFLOW.md).

### Prerequisites

- **Xcode 27** or later, with the DriverKit SDK (included with Xcode).
- [**XcodeGen**](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
- An **Apple Developer account**. Your development provisioning profile can sign DriverKit
  drivers for Macs registered to your team, so you can build and run Legacy MIDI on your own Mac
  without special approval. Distributing builds to other people needs DriverKit entitlements
  that Apple must approve for your team: `com.apple.developer.driverkit.transport.usb` (vendor
  ID 1177) and `com.apple.developer.driverkit.family.midi`.

### Build and install on your Mac

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
# Edit Config/Local.xcconfig: set DEVELOPMENT_TEAM and a BUNDLE_ID_PREFIX you control
# (the project's maintainer can skip this: Config/Shared.xcconfig has the official ones).
scripts/dev-install.sh
```

This generates the Xcode project, builds a signed Debug build, and installs it in
`/Applications`. Then open Legacy MIDI and click **Install Driver**. To work in Xcode, run
`xcodegen generate` and open `LegacyMIDI.xcodeproj`.

To get the same build as a disk image instead, run `scripts/make-dmg.sh`. It opens
`build/dmg/LegacyMIDI-<version>-<build>.dmg`; drag the app to Applications, then eject the disk
image before clicking **Install Driver** (macOS may otherwise find the copy on the disk image and
refuse it).

### Tests

```sh
scripts/test.sh                                   # every automated test; no hardware or signing needed
make -C Tests unit                                # or one C++ suite at a time: unit, integration, fuzz
scripts/build-unsigned.sh                         # check that the app and driver compile
swift Tests/Hardware/hardware-test.swift          # end to end with a real keyboard
```

| Kind | What it checks | Where |
|---|---|---|
| **Unit** | Each function on its own: correct input gives exactly the expected output, and malformed input (truncated, oversized, out of order, garbage) is rejected or ignored safely | `Tests/Unit` (C++), `Packages/LegacyMIDICore/Tests` (Swift) |
| **Integration** | Parts working together on realistic data: real and synthetic USB descriptions and captured byte streams, each with its expected result. The driver's C++ and the app's Swift read the same files, so they must agree. | `Tests/Integration`, `Tests/Fixtures` |
| **Fuzz** | Thousands of random and corrupted inputs per run; nothing may crash, and every output must be well formed | `Tests/Fuzz` (C++), `FuzzTests.swift` |
| **Consistency** | Facts repeated across files agree (models, matching rule, entitlements, license headers) | `ConsistencyTests.swift` |
| **End to end (hardware)** | The real chain with a real keyboard: ports appear, notes flow both ways, the driver shuts down cleanly, nothing crashes | `Tests/Hardware` |

The C++ tests run with AddressSanitizer and UndefinedBehaviorSanitizer, which stop the run on any
out-of-bounds memory access or undefined behaviour. CI runs everything except the hardware test
on every pull request and every push to `main`.

### Continuous integration and releases

| Event | What happens |
|---|---|
| Pull request | Tests and an unsigned build must pass before merging |
| Merge to `main` | Tests run again. Once signing is configured, a signed, notarized **Latest build** pre-release replaces the previous one; merges in quick succession only build the newest. |
| Version tag (`v1.2.0`) | Tests, then a signed, notarized, permanent **Legacy MIDI 1.2.0** release |
| Monthly | Dependabot proposes updates to the GitHub Actions the workflows use |

See [docs/RELEASING.md](docs/RELEASING.md).

### Project layout

| Path | Contents |
|---|---|
| `Driver/` | The DriverKit driver (C++), its `Info.plist` matching rule and entitlements |
| `Shared/` | Dependency-free C++ used by the driver and tests: descriptor parsing, USB-MIDI ⇄ UMP conversion, model table and quirks |
| `App/` | The SwiftUI app |
| `Packages/LegacyMIDICore/` | The app's platform-independent logic, as a Swift package with tests |
| `Tests/` | C++ tests, shared fixtures, hardware test |
| `tools/usb-probe/` | libusb tools to dump a device's descriptors and capture raw traffic |
| `tools/icon/` | Draws the app icon |
| `docs/` | [Architecture](docs/ARCHITECTURE.md), [supporting a new keyboard](docs/SUPPORTING-A-KEYBOARD.md), [releasing](docs/RELEASING.md) |
| `project.yml` | XcodeGen project definition (the `.xcodeproj` is generated, not committed) |

## Contributing

Contributions are welcome, especially reports from people with other Yamaha keyboards. See
[CONTRIBUTING.md](CONTRIBUTING.md). Please report security issues as described in
[SECURITY.md](SECURITY.md).

## License

Copyright © Legacy MIDI contributors.

Legacy MIDI is free software: you can redistribute it and/or modify it under the terms of the
**GNU General Public License** as published by the Free Software Foundation, either **version 3**
of the License, or (at your option) any later version.

It is distributed in the hope that it will be useful, but **WITHOUT ANY WARRANTY**; without even
the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE](LICENSE)
for details.

## Acknowledgements

- *USB Device Class Definition for MIDI Devices*, Release 1.0 (USB Implementers Forum).
- *Universal MIDI Packet (UMP) Format and MIDI 2.0 Protocol* (The MIDI Association).
- The Linux `snd-usb-audio` maintainers, whose long-standing support for these keyboards
  confirmed the "vendor-specific interface with standard MIDI descriptors" pattern. No Linux code
  is used.
