# Supporting a keyboard: reading a diagnostic report

People report keyboards by pasting the output of **Copy Diagnostic Info**. This guide explains
what each part of the report means and what to change, if anything. You don't need the
keyboard yourself: the report contains its complete USB description.

## Decision guide

Start with the report's **Assessment** and **Decoded** lines.

| Report says | Meaning | What to do |
|---|---|---|
| `Driver attached: yes` and the reporter says it works | Works already | Add it to the tested list (see [below](#adding-a-tested-model)). Thank the reporter. |
| `Driver attached: yes`, but something doesn't work | Driver claims it; behaviour is wrong | Ask which direction fails (keys → Mac, or Mac → keyboard), and whether SysEx is involved. A capture with `tools/usb-probe/listen` helps; compare it with the fixtures in `Tests/Fixtures/streams`. |
| `standard USB-MIDI; macOS supports it without this driver` | Class-compliant keyboard | No change. Tell the reporter macOS supports it directly. If it doesn't appear, the problem is elsewhere (cable, USB port, keyboard setting). |
| `Driver would claim interface N: yes`, but `Driver attached: no` | Should work, but the driver isn't running | Usually the driver isn't installed or enabled (see the `Driver:` line). Ask them to click Install Driver, enable it in System Settings, and switch the keyboard off and on. |
| `would work with the no-class-descriptors quirk` | Vendor interface without MIDI descriptors | Add a quirk (see [below](#adding-a-quirk)). Ask the reporter to test the next build. |
| `No interface matches the driver` and not standard USB-MIDI | Different interface layout | Read the **Interfaces** lines. If one is class `0xFF` with a different subclass/protocol and has bulk endpoints, it may still be MIDI. That needs a second personality in `Driver/Info.plist`, plus a hardware capture to confirm. |
| `no (no usable IN endpoint)` | No way to receive from the keyboard | Probably not a MIDI interface. Ask for `tools/usb-probe/dump-descriptors` output for more detail. |
| `Malformed descriptor` | The bytes don't add up | Ask for a second report. If it repeats, the device really is malformed and needs a special case. |

## Line by line

The example is the DGX-205.

```
App: 0.1.0 (335.13.38)
```
The app's version (build number in brackets). Tells you which code produced the report.

```
macOS: Version 27.2.1 (Build 26B131)
Mac: Mac16,5
```
macOS version and Mac model identifier, for problems that only occur on certain systems.

```
Driver: installed and enabled
```
The driver's state from macOS. Anything other than `installed and enabled` (not installed,
waiting for approval, updated / waiting for reconnect, failed: …) explains a missing driver by
itself.

```
Device: DGX-205
Manufacturer: YAMAHA Corporation
```
The name shown in apps, and the manufacturer string the keyboard reports. Tested models use
their friendly name; others show the keyboard's own product string (for example
`YAMAHA DGX205_3`).

```
Vendor ID: 0x0499  Product ID: 0x1031  Device version: 0x0100
```
- **Vendor ID:** `0x0499` is Yamaha. Every report has this.
- **Product ID:** identifies the model. This is the key for the tested-model list, quirks and
  the never-claim list.
- **Device version** (`bcdDevice`): a firmware or revision number. Rarely matters; useful if
  two reports for the same model behave differently.

```
Tested model: yes
Driver attached: yes
Assessment: working with this driver
```
- **Tested model:** whether the product ID is in the tested list.
- **Driver attached:** whether the driver is running for this keyboard right now.
- **Assessment:** the app's one-line conclusion.

```
Interfaces:
  #0  class 0xFF  subclass 0x00  protocol 0xFF  endpoints 2
```
The device's USB interfaces, as macOS sees them. Each is a separate function of the device:

| Class | Meaning |
|---|---|
| `0x01` subclass `0x01` | Audio Control (usually alongside MIDI or audio) |
| `0x01` subclass `0x03` | **Standard USB-MIDI** (macOS supports it directly) |
| `0x03` | HID (buttons, keyboards, mice) |
| `0xFF` | **Vendor-specific**: the manufacturer defines it. Older Yamaha keyboards put standard MIDI inside a `0xFF/0x00/0xFF` interface; that's what this driver handles. |

```
Configuration descriptor (54 bytes):
  09 02 36 00 01 01 00 c0 00 09 04 00 00 02 ff 00
  ...
```
The complete, raw USB description of the device. Everything else in the report is derived
from it, so it's the part to trust if anything looks inconsistent. See
[Reading the configuration descriptor](#reading-the-configuration-descriptor).

```
Decoded:
  Interface 0 (alt 0): vendor-specific 0xFF/0x00/0xFF, MIDIStreaming header: yes
    Endpoint 0x01 OUT bulk, 64 bytes, cables: not declared (1 assumed)
    Endpoint 0x82 IN  bulk, 64 bytes, cables: not declared (1 assumed)
  Driver would claim interface 0: yes (USB-MIDI descriptors present)
```
The descriptor translated by the same rules the driver uses:
- **MIDIStreaming header:** whether the interface contains the standard USB-MIDI header.
- **Endpoints:** the data channels.
  - `IN` means keyboard → Mac; `OUT` means Mac → keyboard.
  - `bulk` and `interrupt` endpoints are usable for MIDI.
  - `64 bytes` is the largest single transfer.
- **Cables:** how many separate MIDI ports share an endpoint. Larger instruments have several.
  Many Yamaha keyboards don't declare this, and the driver then assumes one.
- **Driver would claim:** the bottom line, with the reason.

## Reading the configuration descriptor

The descriptor is a list of records. Each record starts with two bytes: its **length** and its
**type**. To walk it, read the length, take that many bytes, and repeat.

| Type | Record | Key fields (byte offsets within the record) |
|---|---|---|
| `02` | Configuration | `[2..3]` total length (little-endian), `[4]` number of interfaces |
| `04` | Interface | `[2]` number, `[3]` alternate setting, `[4]` endpoint count, `[5]` class, `[6]` subclass, `[7]` protocol |
| `05` | Endpoint | `[2]` address (bit 7 set = IN), `[3]` transfer type (`02` bulk, `03` interrupt), `[4..5]` max packet size |
| `24` | Class-specific interface | For MIDI: `[2]` subtype: `01` header, `02` IN jack, `03` OUT jack; for jacks `[3]` type (`01` embedded, `02` external), `[4]` jack ID |
| `25` | Class-specific endpoint | For MIDI: `[2]` = `01` (general), `[3]` number of cables, then jack IDs |

The DGX-205's 54 bytes, split into records:

```
09 02 36 00 01 01 00 c0 00   Configuration: 0x36 = 54 bytes total, 1 interface, self-powered
09 04 00 00 02 ff 00 ff 00   Interface 0, alt 0, 2 endpoints, class ff / subclass 00 / protocol ff
07 24 01 00 01 24 00         MIDIStreaming header (version 1.00)     <- standard MIDI inside
06 24 02 02 01 00            MIDI IN jack, type 02 = external, ID 1
09 24 03 02 01 01 01 01 00   MIDI OUT jack, type 02 = external, ID 1, input from jack 1
07 05 01 02 40 00 01         Endpoint 0x01: OUT, bulk, 0x0040 = 64 bytes
07 05 82 02 40 00 01         Endpoint 0x82: IN,  bulk, 64 bytes
```

There are no `25` records, so the cable count isn't declared and the driver assumes one
cable per endpoint.

### What to look for

1. **An interface record (`09 04 …`) with `ff 00 ff`** at bytes 5–7. That's what the driver is
   offered.
2. **A `24 01` record after it** (the MIDIStreaming header). If it's there, the driver will
   claim the interface. If not, see [Adding a quirk](#adding-a-quirk).
3. **An endpoint (`07 05 …`) whose address has the top bit set** (`8x`), with type `02` or `03`.
   Without an IN endpoint there's nothing to receive.
4. **`25 01 n` records** after the endpoints, if any. `n` is the number of MIDI ports (cables).

## What to change

### Adding a tested model

When a reporter confirms that a model works:

1. Add `{ 0xPPPP, "Model-Name" }` to `kTestedModels` in `Shared/YamahaModels.h`.
2. Add `0xPPPP: "Model-Name"` to `YamahaModels.tested` in
   `Packages/LegacyMIDICore/Sources/LegacyMIDICore/YamahaModels.swift`. The tests fail if the
   two lists differ.
3. Copy the report's configuration descriptor into a new fixture,
   `Tests/Fixtures/descriptors/<model>.txt`. Use `dgx205.txt` as a template; the expected values
   come from the report's Decoded section.
4. Add the model to the table in `README.md`.
5. Run `scripts/test.sh`.

This only changes the name shown in apps and the "tested" label. The driver already supported
the model.

### Adding a quirk

When the report says `would work with the no-class-descriptors quirk`:

1. Add `{ 0xPPPP, kQuirkNoClassDescriptors }` to `kModelQuirks` in `Shared/YamahaModels.h`.
2. Add a descriptor fixture with `expect.usable: yes` and `expect.header-assumed: yes`. Both test
   suites read the quirk list from the header, so the fixture checks the real entry.
3. Release a build and ask the reporter to confirm.

If a device needs different handling, add a new quirk flag in `Shared/YamahaModels.h` and
handle it in `ParseMIDIInterface`. Mirror the change in `USBConfiguration.midiInterface`
(Swift) and add fixtures for it.

### Never claiming a device

If the driver claims a device that it shouldn't (for example one that has its own, better
driver), add its product ID to `kNeverClaim` in `Shared/YamahaModels.h`. The driver then refuses
it before opening anything.

## Asking for more information

- **Raw traffic:** `tools/usb-probe/listen 0xPPPP`, run while the driver is removed. It shows
  exactly what the keyboard sends. Turn interesting captures into fixtures in
  `Tests/Fixtures/streams/`.
- **Full descriptor detail:** `tools/usb-probe/dump-descriptors 0xPPPP`. It works even while the
  driver is running.
- **Driver log:** `log show --last 10m --predicate 'eventMessage CONTAINS "YamahaLegacyMIDI:"'`.
  It shows whether the driver started, why it declined a device (`not a USB-MIDI style
  interface`, `never-claim list`), and USB errors.
