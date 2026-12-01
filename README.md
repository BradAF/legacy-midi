# Legacy MIDI for Yamaha Keyboards

An open-source, Apple Silicon–native macOS driver for **older Yamaha USB keyboards** that macOS doesn't recognise on its own, such as the **DGX-205**. It replaces Yamaha's discontinued "USB-MIDI Driver" and its Intel-only "USB-MIDI Patch" settings panel.

Once installed, the keyboard appears as a normal MIDI device in **GarageBand**, **Logic**, other music apps, and **piano-lesson websites** (in Chrome, Edge or Firefox).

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

## Building from source

Requirements: macOS 27+, Xcode 27+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and an Apple Developer account.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # set your Team ID and bundle ID prefix
xcodegen generate
open YamahaLegacyMIDI.xcodeproj
make -C Tests                                            # protocol unit tests, no hardware needed
```

**About Apple's driver permissions:** macOS only loads drivers that are signed with DriverKit *entitlements* granted by Apple. Development builds work on your own Mac. Distributing a build to other people requires your team to request the entitlements from Apple (`com.apple.developer.driverkit.transport.usb` for vendor ID 1177 and `com.apple.developer.driverkit.family.midi`). Most people should use the signed release instead of building.

## Adding a keyboard

1. With the keyboard connected, run the descriptor probe:
   ```sh
   cd tools/usb-probe
   clang -I/opt/homebrew/include/libusb-1.0 -L/opt/homebrew/lib -lusb-1.0 dump-descriptors.c -o dump
   # edit the product ID in dump-descriptors.c first
   ./dump
   ```
2. If the interface is class `ff` (vendor specific) but contains a `07 24 01 …` MIDIStreaming header and bulk endpoints, it's very likely compatible. Open an issue with the output.
3. Add its product ID (in decimal) to `idProductArray` in `Driver/Info.plist` and to `supportedProducts` in `App/Sources/USBDeviceWatcher.swift`.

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
