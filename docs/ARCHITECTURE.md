# Architecture

## Components

```
┌──────────────────────── Legacy MIDI.app (/Applications) ────────────────────────┐
│ SwiftUI app                                     Contents/Library/SystemExtensions/ │
│  DriverManager    install/update/remove driver   └ <bundle id>.Driver.dext        │
│  USBDeviceWatcher keyboards + driver attachment                                   │
│  MIDIManager      monitor, test note, routes                                      │
│  StuckDriver      detect/clear a version stuck shutting down                      │
│  Diagnostics      "Copy Diagnostic Info"                                          │
│  LegacyMIDICore   (Swift package) pure, tested logic                              │
└───────────────────────────────────────────────────────────────────────────────────┘
            │ OSSystemExtensionRequest                    │ CoreMIDI
            ▼                                             ▼
   sysextd / kernelmanagerd                           MIDIServer ◀──▶ apps, browsers
            │ launches on match                           ▲
            ▼                                             │ MIDIDriverKit
   YamahaLegacyMIDIDriver (.dext, own sandboxed process) ─┘
            │ USBDriverKit
            ▼
   Yamaha keyboard (USB interface 0xFF/0x00/0xFF with USB-MIDI descriptors)
```

## The driver

`Driver/YamahaLegacyMIDIDriver.cpp` subclasses `IOUserMIDIDriver`.

### Matching

`Driver/Info.plist` has one personality:
- `IOProviderClass IOUSBHostInterface`
- `idVendor 1177`
- `bInterfaceSubClass 0`
- `bInterfaceProtocol 255`

For vendor-specific (class `0xFF`) interfaces, USB matching only allows this combination of
keys. Drivers that match by product ID score higher, so they win.

### Start

1. **Refuse never-claim products.** If the product ID is in `kNeverClaim`
   (`Shared/YamahaModels.h`), return an error before opening anything.
2. **Open the interface and parse it.** `ParseMIDIInterface` (`Shared/LegacyMIDIProtocol.h`)
   reads the configuration descriptor and requires:
   - a MIDIStreaming class-specific header, or the `kQuirkNoClassDescriptors` quirk;
   - a bulk or interrupt IN endpoint.

   Otherwise `Start` fails and macOS offers the interface to other drivers.
3. **Create the MIDI objects.** One `IOUserMIDIDevice`, then one `IOUserMIDIEntity` per cable,
   each with a source and/or destination. Endpoint names equal the entity name, so CoreMIDI
   shows "DGX-205" rather than "DGX-205 DGX-205 Source 0".
4. **Register the service.** `RegisterService()` lets MIDIServer connect.

### I/O

`StartIO`/`StopIO` are called by MIDIServer. The driver must call
`IOUserMIDIDevice::StartIO()` itself, because the base class doesn't. That call maps the shared
buffers MIDIServer uses.

- **Keyboard → Mac:**
  1. One bulk IN read of one max-size packet is always pending. A larger read would wait for
     several packets and add latency.
  2. `ReadComplete` passes the 4-byte USB-MIDI packets through `USBMIDIToUMP`.
  3. The result goes to `IOUserMIDISource::Send`, with the UMP group set to 0 because each
     source is its own port.
- **Mac → keyboard:**
  1. MIDIServer calls the destination's I/O block on a real-time thread.
  2. `UMPToUSBMIDI` converts the messages into a lock-free single-producer/single-consumer
     ring buffer.
  3. The driver's default queue drains the ring into bulk OUT transfers. The OUT buffer is
     created `InOut`; `Out` would map it read-only in the driver.

### Shutdown

`Stop` aborts the pipes, removes the MIDI device and **releases the device and sources**. They
retain the driver, so keeping them would stop `free()` from ever running. Then the process
couldn't exit, and macOS couldn't finish an update. `free()` logs `freed`; the hardware test
checks for it.

## Install and update lifecycle

- **Install:** the app submits an `OSSystemExtensionRequest`. macOS copies the `.dext` into
  `/Library/SystemExtensions/<UUID>/` and registers its personality. Nothing runs until a
  matching device appears.
- **Update:** the delegate returns `.replace`. If the old version is serving a keyboard, macOS
  marks it `terminating for upgrade via delegate` and keeps it running until the device goes
  away. The app shows this as "turn your keyboard off and on".
- **Stuck version:** if an old version's process never exits, every request fails with error 4.
  `StuckDriver` finds:
  - terminating versions, from `systemextensionsctl list`;
  - driver processes from those versions, using `proc_pidpath` and each copy's `Info.plist`.

  It ends them with `kill` through an administrator prompt, then retries once.
- **Version numbers:** a driver's `CFBundleVersion` must use the kext format (up to four
  digits, then up to two per part). Development builds use `<day of year>.<hour>.<minute>`.

## The app

- **Threading:** CoreMIDI callbacks run on CoreMIDI's threads. Their blocks are created in
  `nonisolated` functions and hop to the main actor. Main-actor state touched from a
  background callback is a crash under Swift 6, so the app builds with warnings as errors.
- **Device matching:** IOKit lookups from the app must put properties inside
  `IOPropertyMatch`. A bare `idVendor` key only works in driver personalities.
- **Diagnostics:** the raw configuration descriptor is read with IOUSBLib's
  `GetConfigurationDescriptorPtr`. That works without opening the device and while the driver
  owns it.
- **Routes:** routes are CoreMIDI thru connections owned by `<bundle id>.routes`. MIDIServer
  persists them across restarts.

## Entitlements and signing

| Target | Entitlement | Debug | Release |
|---|---|---|---|
| Driver | `com.apple.developer.driverkit` | ✓ | ✓ |
| Driver | `com.apple.developer.driverkit.transport.usb` | `idVendor "*"` | `idVendor 1177` |
| Driver | `com.apple.developer.driverkit.family.midi` | ✓ | ✓ |
| App | `com.apple.developer.system-extension.install` | ✓ | ✓ |

Development provisioning profiles grant USB transport as `"*"`, and macOS compares
entitlements to the profile literally. That's why Debug builds use
`Driver/Driver-Development.entitlements`.

The `.dext` must be named `<bundle identifier>.dext`. The project sets
`PRODUCT_NAME = $(PRODUCT_BUNDLE_IDENTIFIER)` for this, and a test checks it.

## Shared code and tests

- **`Shared/`:** C++ with no standard library, so it compiles for DriverKit and for the tests.
- **`Packages/LegacyMIDICore`:** pure Swift used by the app.
  - Its `USBConfiguration.midiInterface` follows the same rules as `ParseMIDIInterface`.
  - Both are tested against the same fixtures in `Tests/Fixtures/descriptors`, so they can't
    drift apart.
