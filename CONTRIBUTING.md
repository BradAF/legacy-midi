# Contributing to Legacy MIDI

Thank you for helping! The most valuable contribution is often the simplest: **trying Legacy
MIDI with a keyboard we haven't tested** and reporting what happened.

## Reporting a keyboard

Open a [keyboard report](https://github.com/BradAF/legacy-midi/issues/new?template=keyboard-report.yml)
and paste the output of **Copy Diagnostic Info** (Setup tab, on the keyboard's row). Please
report keyboards that work, too.

## Reporting a bug

Open a [bug report](https://github.com/BradAF/legacy-midi/issues/new?template=bug-report.yml).
Include the diagnostic info and, if possible, the driver log:

```sh
log show --last 10m --predicate 'eventMessage CONTAINS "YamahaLegacyMIDI:"'
```

For security problems, see [SECURITY.md](SECURITY.md) instead.

## Changing the code

1. Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). To add or fix support for a model, read
   [docs/SUPPORTING-A-KEYBOARD.md](docs/SUPPORTING-A-KEYBOARD.md).
2. Set up a build as described in the README's **Building from source** section.
3. Keep changes focused. Before opening a pull request:
   - `scripts/test.sh` passes;
   - `scripts/build-unsigned.sh` builds with no warnings (warnings are errors);
   - if you changed `Driver/` or `Shared/`, `swift Tests/Hardware/hardware-test.swift` passes
     with a real keyboard. Say which keyboard in the pull request.
4. Add or update tests with your change. Every function that's changed or added needs **unit
   tests for both valid and invalid input**. Show the exact result for correct input, and show
   that malformed input (truncated, oversized, out of order, garbage) is rejected or ignored
   without crashing.
   - **C++ in `Shared/`:** unit tests in `Tests/Unit/<Function>Tests.cpp` (see `TestKit.h`). If
     the function reads outside data, extend `Tests/Fuzz/FuzzTests.cpp` too.
   - **Byte-stream behaviour:** a fixture in `Tests/Fixtures/streams/`.
   - **Descriptor handling:** a fixture in `Tests/Fixtures/descriptors/`; both the C++ and Swift
     suites run it. If you change `ParseMIDIInterface`, make the same change in
     `USBConfiguration.midiInterface` (Swift).
   - **App logic:** tests in `Packages/LegacyMIDICore/Tests/`. Keep logic out of SwiftUI views
     and IOKit/CoreMIDI glue so it can be tested there.

### Style

- **C++ in `Driver/` and `Shared/`:** no C++ standard library in `Shared/`, because it must
  compile for DriverKit. Nothing may block or allocate on the real-time I/O path.
- **Swift:** Swift 6 language mode with strict concurrency. CoreMIDI and IOKit callbacks don't
  run on the main thread.
- **Every source file** starts with `SPDX-License-Identifier: GPL-3.0-or-later`. A test checks
  this.
- **Comments** explain *why*, not what.

## Licensing of contributions

Legacy MIDI is licensed under the GNU General Public License, version 3 or later. By submitting
a contribution, you agree that it is licensed under the same terms.

Don't submit code or data derived from Yamaha's drivers or other proprietary software.
Everything here must come from public specifications or from observing hardware.

## Conduct

Be kind and patient. Many people reporting keyboards aren't developers, and they're helping by
taking the time to report.
