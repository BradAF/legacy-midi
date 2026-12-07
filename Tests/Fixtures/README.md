# Test fixtures

Plain-text inputs with their expected results. Both test suites read them:

- `Tests/Integration/FixtureTests.cpp` (the C++ code the driver uses)
- `Packages/LegacyMIDICore/Tests` (the Swift code the app uses)

So the driver and the app must agree on every case. To cover a new keyboard, add its
diagnostic report's configuration descriptor as a new file in `descriptors/`.

## Format

One `key: value` per line. Lines starting with `#` are comments. Hex values are
space-separated bytes or words.

### `descriptors/*.txt`

| Key | Meaning |
|---|---|
| `product` | USB product ID; selects quirks from `Shared/YamahaModels.h` |
| `quirks` | (optional) `no-class-descriptors` to force that quirk; otherwise quirks come from the product ID |
| `interface` | Interface number to parse |
| `config` | Raw configuration descriptor (hex bytes) |
| `expect.parsed` | `yes` if the interface exists and the descriptor is well formed |
| `expect.usable` | `yes` if the driver would claim the interface |
| `expect.header-assumed` | `yes` if a quirk supplied the missing MIDIStreaming header |
| `expect.in` / `expect.out` | `<endpoint> <max packet> <cables>`, or `none` |
| `expect.kind` | How the app classifies the whole device: `needsThisDriver`, `worksWithoutDriver` or `notMIDI` |

### `streams/*.txt`

| Key | Meaning |
|---|---|
| `direction` | `usb-to-ump` or `ump-to-usb` |
| `cables` | (`ump-to-usb`) number of cables; UMP group N goes to cable N |
| `fixed-cable` | (`ump-to-usb`) send everything to this cable instead |
| `input` | USB-MIDI bytes or UMP words (hex) |
| `expect` | Expected UMP words or USB-MIDI bytes (hex); `none` for no output |

### `systemextensionsctl/*.txt`

Real `systemextensionsctl list` output. The expected results are in the Swift tests.

### `reports/*.txt`

Expected "Copy Diagnostic Info" output for fixed inputs, defined in
`Packages/LegacyMIDICore/Tests/LegacyMIDICoreTests/DiagnosticReportTests.swift`. If you
change the report format on purpose, update these files to match and review the diff.
