# Hardware tests

The automated tests (`scripts/test.sh`) cover all of the code that doesn't need a keyboard.
This script covers the rest, end to end, on a real Mac with a real keyboard.

## Before you start

1. Install the app and driver: `scripts/dev-install.sh`, or a release build.
2. In Legacy MIDI, click **Install Driver**. Approve it in System Settings if asked.
3. Connect the keyboard and switch it on. Setup should show **Ready**.

## Run

```sh
swift Tests/Hardware/hardware-test.swift              # full test (about 1 minute, interactive)
swift Tests/Hardware/hardware-test.swift --automatic  # unattended steps only
swift Tests/Hardware/hardware-test.swift --driver-id com.yourname.legacymidi.Driver  # your own bundle ID prefix
```

The full test asks you to play a key, then to switch the keyboard off and back on. It exits
with status 0 only if every check passes.

| Step | What it proves |
|---|---|
| One version, `activated enabled` | No leftover version is stuck "terminating" (that would block every update) |
| Driver attached, one process | macOS matched the keyboard to the driver |
| Ports published, clean names | MIDIDriverKit objects were created; names aren't doubled ("DGX-205 DGX-205 Source 0") |
| Sending notes, process unchanged | The Mac → keyboard path works without crashing the driver. You should hear two notes. |
| Note received | The keyboard → Mac path works |
| Off: process exits, log says `freed` | The driver releases everything when the device goes away, so updates can complete |
| On: attached again, ports back | Reconnecting works |
| No new crash reports | No crash in the driver, MIDIServer or the app during the test |

Run it before each release, and after any change to `Driver/` or `Shared/`.
