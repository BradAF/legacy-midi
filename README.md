# Legacy MIDI for Yamaha Keyboards

An open-source, Apple Silicon–native macOS driver for **older Yamaha USB keyboards** that macOS doesn't recognise on its own, such as the **DGX-205**. It replaces Yamaha's discontinued "USB-MIDI Driver" and its Intel-only "USB-MIDI Patch" settings panel.

Once installed, the keyboard (tested: DGX-205; other older Yamaha USB keyboards are likely to work) appears as a normal MIDI device in **GarageBand**, **Logic**, other music apps, and **piano-lesson websites** (in Chrome, Edge or Firefox).

> Not affiliated with or endorsed by Yamaha Corporation. "Yamaha" and model names are used only to identify compatible hardware.

## Status

Early development. Built with Apple's **MIDIDriverKit** (a DriverKit system extension). It doesn't touch the macOS kernel and doesn't use Rosetta.

| Keyboard | USB product ID | Status |
|---|---|---|
| DGX-205 | `0x1031` | In testing |

Have a different older Yamaha keyboard that only works with Yamaha's old driver? See [Adding a keyboard](#adding-a-keyboard).

## Installing (most people)

1. Download the latest **Legacy MIDI** release from this repository's *Releases* page.
2. Move **Legacy MIDI.app** to your **Applications** folder and open it.
3. Click **Install Driver**, then approve it in **System Settings → General → Login Items & Extensions → Driver Extensions**.
4. Connect the keyboard's **USB TO HOST** port and turn it on. The app should show **Ready**.

The released app is signed and notarized by Apple, which is required for macOS to load a driver.

### Web lessons

Piano-lesson websites use **Web MIDI**. Safari doesn't support Web MIDI, so use **Chrome** or **Edge**. Firefox also works, but first asks you to install a small "site permission" add-on for each website: that is how Firefox asks permission for MIDI, and declining it is fine if you use Chrome or Edge instead.

### Removing Yamaha's old software (optional, after this works)

```sh
sudo rm -rf "/Library/Audio/MIDI Drivers/YAMAHA-USBMIDIDriver.plugin"
sudo rm -rf "/Library/PreferencePanes/YAMAHA-USBMIDIPatch.prefPane"
sudo pkgutil --forget jp.co.yamaha.USBMIDIDriver
sudo pkgutil --forget jp.co.yamaha.USBMIDIPatch
```

## The app

- **Setup:** install or remove the driver; see connected Yamaha keyboards and whether the driver is running for each.
- **Monitor:** watch notes arrive from the keyboard, and send a test note to it.
- **Routing:** forward one MIDI port to another. macOS keeps routes running after the app is closed. This replaces Yamaha's USB-MIDI Patch panel.
- **Updates:** when the app opens, it asks GitHub whether a newer release of Legacy MIDI is published, and shows a banner with a download link if so. Nothing else is sent. Turn it off, or check by hand, under *Setup → Updates* (also **Legacy MIDI → Check for Updates…**).

## Building from source

Requirements: macOS 27+, Xcode 27+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and an Apple Developer account.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # set your Team ID and bundle ID prefix
xcodegen generate
open YamahaLegacyMIDI.xcodeproj
make -C Tests                                            # protocol unit tests, no hardware needed
```

**About Apple's driver permissions:** macOS only loads drivers that are signed with DriverKit *entitlements* granted by Apple. Development builds work on your own Mac. Distributing a build to other people requires your team to request the entitlements from Apple (`com.apple.developer.driverkit.transport.usb` for vendor ID 1177 and `com.apple.developer.driverkit.family.midi`). Most people should use the signed release instead of building.

## Other Yamaha keyboards

The driver isn't limited to a list of models. macOS offers it every Yamaha USB interface that is
labelled "vendor specific" in the way Yamaha's older keyboards use (class `0xFF`, subclass `0x00`,
protocol `0xFF`). The driver then reads that interface's own description and only takes it if it
contains standard USB-MIDI. Anything else is left alone, and so are products on a short
never-claim list in the driver.

So many older Yamaha keyboards should just work. **Tested so far:** DGX-205.

**If you try another model**, open Legacy MIDI. Each connected keyboard has a
**Copy Diagnostic Info** button that copies a report with no personal information, including the
keyboard's raw USB description. Please paste it into a GitHub issue and say whether the keyboard
worked. Working models get added to the tested list (`kKnownModels` in the driver and
`testedModels` in the app). Models that don't work yet can usually be supported from the report
alone.

Developers can also capture the same information with the libusb tools in `tools/usb-probe/`.

## How it works

See **[docs/BUILD-JOURNAL.md](docs/BUILD-JOURNAL.md)** for the full story: how the keyboard was examined, why macOS ignores it, the byte-level protocol, and the driver's design. In short, these keyboards speak standard USB-MIDI 1.0 but label their USB interface "vendor specific", so macOS's built-in driver skips them. This driver claims the interface, reads the standard 4-byte USB-MIDI packets, converts them to Universal MIDI Packets, and publishes them through MIDIDriverKit.

| Path | Contents |
|---|---|
| `Driver/` | The DriverKit driver (C++) |
| `Shared/LegacyMIDIProtocol.h` | Descriptor parsing and USB-MIDI ⇄ UMP conversion (no dependencies; unit tested) |
| `App/` | The SwiftUI companion app |
| `Tests/` | Unit tests using bytes captured from real hardware |
| `tools/usb-probe/` | libusb tools for examining a keyboard |

## License

MIT. See [LICENSE](LICENSE).
