# Tests

| Folder | Kind | Run |
|---|---|---|
| `Unit/` | **Unit tests** for each C++ function in `Shared/`: valid input gives exactly the expected output; invalid input is rejected or ignored safely | `make -C Tests unit` |
| `Integration/` + `Fixtures/` | **Integration tests**: real and synthetic USB descriptions and byte streams, each with its expected result (format: `Fixtures/README.md`) | `make -C Tests integration` |
| `Fuzz/` | **Fuzz tests**: seeded random and corrupted input; no crashes, well-formed output | `make -C Tests fuzz` |
| `Hardware/` | **End-to-end test** with a real keyboard | `swift Tests/Hardware/hardware-test.swift` |
| `../Packages/LegacyMIDICore/Tests/` | The Swift app logic: unit, fixture, fuzz and consistency tests | `swift test --package-path Packages/LegacyMIDICore` |

`scripts/test.sh` runs everything except the hardware test. The C++ suites are built with
AddressSanitizer and UndefinedBehaviorSanitizer, so any out-of-bounds access or undefined
behaviour fails the run, even when the result happens to look right.

For a longer fuzz run: `FUZZ_ITERATIONS=1000000 make -C Tests fuzz`.
