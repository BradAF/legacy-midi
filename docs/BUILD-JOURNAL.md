# Build Journal: A Modern Driver for Older Yamaha USB-MIDI Keyboards

This journal records each step of the project: what was done, the exact commands, what came back, and why. It's meant for anyone who wants to follow along or check the reasoning. Entries are in the order they happened.

The test keyboard is a **Yamaha DGX-205** (early 2000s), connected to a **MacBook (Apple M4)** running **macOS 27.2.1**.

---

## 0. The problem

- Without Yamaha's "USB-MIDI Driver", the DGX-205 doesn't appear in GarageBand, Audio MIDI Setup or piano-teaching websites.
- The Mac's app inventory listed part of Yamaha's software as an Intel app. Apple is phasing out Rosetta, the layer that lets Intel apps run on Apple Silicon. Intel-only software is expected to stop working in macOS 28.
- Yamaha no longer updates this driver.

**Goal:** an open-source replacement built on Apple's current driver technology (MIDIDriverKit), plus a small native app to replace Yamaha's settings panel, packaged so other owners of older Yamaha keyboards can use it.

---

## 1. What was installed

### Commands

```sh
ls -la "/Library/Audio/MIDI Drivers/"
pkgutil --pkgs | grep -i yamaha
pkgutil --files jp.co.yamaha.USBMIDIPatch
file  "/Library/Audio/MIDI Drivers/YAMAHA-USBMIDIDriver.plugin/Contents/MacOS/YAMAHA-USBMIDIDriver"
lipo -archs "/Library/Audio/MIDI Drivers/YAMAHA-USBMIDIDriver.plugin/Contents/MacOS/YAMAHA-USBMIDIDriver"
plutil -p "/Library/Audio/MIDI Drivers/YAMAHA-USBMIDIDriver.plugin/Contents/Info.plist"
codesign -dv --verbose=2 "/Library/Audio/MIDI Drivers/YAMAHA-USBMIDIDriver.plugin"
file  "/Library/PreferencePanes/YAMAHA-USBMIDIPatch.prefPane/Contents/MacOS/YAMAHA-USBMIDIPatch"
```

### Why these commands

- **`/Library/Audio/MIDI Drivers/`** is where macOS's MIDI system has always loaded third-party MIDI drivers from, so it's the first place to look.
- **`pkgutil`** reads the receipts macOS keeps for every installer package. It showed that Yamaha's installer put in two packages, and listed every file each one installed. That's how the second component (the settings panel) turned up.
- **`file` and `lipo`** read the header of a compiled program. A Mac program can contain several copies of its code, one per processor type (a "universal binary"). These tools list the copies. This is how "Intel-only" gets decided: if there's no `arm64` copy, an Apple Silicon Mac needs Rosetta to run it.
- **`plutil -p Info.plist`** prints the bundle's metadata: version, build tools used, and what kind of plug-in it is.
- **`codesign -dv`** shows who signed the code and when.

### Results

| Component | What it is | CPU types inside | Built with |
|---|---|---|---|
| `YAMAHA-USBMIDIDriver.plugin` (v1.5.0) | The driver | `x86_64` + **`arm64`** | Xcode 12.2, macOS 11 SDK; signed by Yamaha Corporation, 21 Mar 2021 |
| `YAMAHA-USBMIDIPatch.prefPane` (v1.5.0) | A System Settings panel for routing ports | `x86_64`, `i386`, `ppc` only (**no arm64**) | Mac OS X 10.6-era SDK (around 2010) |

**Finding:** the driver already runs natively on Apple Silicon. Only the settings panel is Intel-only, and it's optional. That's what the app inventory was flagging.

---

## 2. How we know Yamaha's driver is the older style, not MIDIDriverKit

Three separate pieces of evidence, all from metadata (no code was disassembled):

1. **Bundle format and location.** It's a `.plugin` bundle in `/Library/Audio/MIDI Drivers/`, which MIDIServer (the macOS process that runs MIDI) loads directly. MIDIDriverKit drivers are `.dext` bundles that ship inside an app and get activated as *system extensions*, a different mechanism.
2. **The plug-in type ID.** The Info.plist registers under `CFPlugInTypes` → `ECDE9574-0FE4-11D4-BB1A-0050E4CEA526`. Apple's own header file defines that ID as the older MIDI driver interface:

   ```sh
   grep -n -A3 "define kMIDIDriverTypeID" \
     "$(xcrun --sdk macosx --show-sdk-path)/System/Library/Frameworks/CoreMIDI.framework/Headers/MIDIDriver.h"
   # 268:#define kMIDIDriverTypeID ...
   # 270:/* ECDE9574-0FE4-11D4-BB1A-0050E4CEA526 */
   ```
3. **Build date.** It was built in 2021 with the macOS 11 SDK. The SDK it was built with couldn't have produced a MIDIDriverKit driver.

### A deliberate choice: Yamaha's code isn't used

Yamaha's driver binary was **not** disassembled or decompiled, and nothing from it is reused. There are two reasons:

- **Legal:** it's Yamaha's copyrighted code. Rebuilding it from the binary and publishing it under an open-source license would be a problem.
- **Not needed:** everything required can be learned from the keyboard itself (sections 4 and 5) and from public specifications.

This approach is called a clean-room implementation. The old driver's only role is as a working reference on the same Mac: if something behaves oddly, we can compare against how the keyboard behaves with Yamaha's driver.

---

## 3. Checking that MIDIDriverKit exists

In an earlier conversation, MIDIDriverKit was named *before* it had been verified against the SDK. This step verified it.

```sh
xcodebuild -version                                    # Xcode 27.2
ls "$(xcrun --sdk driverkit --show-sdk-path)/System/DriverKit/System/Library/Frameworks"
```

The DriverKit SDK includes `MIDIDriverKit.framework` next to `USBDriverKit.framework`. Its headers define `IOUserMIDIDriver`, `IOUserMIDIDevice`, `IOUserMIDIEntity`, `IOUserMIDISource` and `IOUserMIDIDestination`. Two details from the headers shape the design:

- The driver needs the entitlement **`com.apple.developer.driverkit.family.midi`**. This is stated in `IOUserMIDIDriver.iig`.
- Sources send data as **UMP words** (`IOUserMIDISource::Send(IOUserMIDIUMPWord const*, size_t)`). UMP is the MIDI 2.0 "Universal MIDI Packet" format, which can also carry ordinary MIDI 1.0 messages. So the driver will translate the keyboard's USB-MIDI packets into UMP (see section 7).

**About "the SDK":** the SDKs (macOS, DriverKit and others) come inside Xcode. Xcode is free from the App Store; on this Mac it was installed on 19 Oct 2026. The paid Apple Developer account is only needed for signing and distribution (section 8).

---

## 4. Finding the keyboard on USB

### First attempt: no device

```sh
ioreg -p IOUSB -w0
system_profiler SPUSBHostDataType
```

**`ioreg`** prints the I/O Registry, macOS's live tree of every piece of hardware and the driver attached to each. `-p IOUSB` limits it to USB. The first check showed three empty USB buses, meaning nothing was plugged in at all. The keyboard turned out to be on a hub attached to a different MacBook.

There was no "waiting" for the device. Each check was run once, when the user said the keyboard was connected.

### Second attempt: found

```
USB2.0 Hub (VIA Labs)
  └─ YAMAHA DGX205_3      idVendor = 1177 (0x0499)   idProduct = 4145 (0x1031)
                          bcdUSB = 0x0110 (USB 1.1)  Device Speed = 1 (Full Speed, 12 Mbit/s)
```

Then the device's interfaces:

```sh
ioreg -p IOService -l -w0 -r -n "YAMAHA DGX205_3@00140000"
```

```
IOUSBHostInterface@0   bInterfaceClass = 255   bInterfaceSubClass = 0   bInterfaceProtocol = 255   bNumEndpoints = 2
```

**This is the cause of the whole problem.** USB devices say what kind of device they are with a *class code*. The USB spec gives MIDI devices **class 1 (Audio), subclass 3 (MIDIStreaming)**, and macOS's built-in MIDI driver looks for exactly that. The DGX-205 reports **class 255, "vendor specific"**, which means "only the manufacturer's own driver knows how to talk to me." So macOS doesn't attach anything to it, and Yamaha's driver used to fill that gap.

---

## 5. Reading the keyboard's full self-description (USB descriptors)

`ioreg` shows a summary. The full detail lives in the **USB descriptors**, a block of bytes every USB device hands to the computer when it's plugged in. A small C program using **libusb** (an open-source USB library, already installed through Homebrew) reads them: `tools/usb-probe/dump-descriptors.c`.

```sh
clang -I/opt/homebrew/include/libusb-1.0 -L/opt/homebrew/lib -lusb-1.0 \
      tools/usb-probe/dump-descriptors.c -o dump && ./dump
```

This is **read-only**: it asks the device to describe itself and sends no MIDI.

### Raw configuration descriptor (54 bytes)

```
09 02 36 00 01 01 00 c0 00   09 04 00 00 02 ff 00 ff 00
07 24 01 00 01 24 00   06 24 02 02 01 00   09 24 03 02 01 01 01 01 00
07 05 01 02 40 00 01   07 05 82 02 40 00 01
```

### Decoded

Every descriptor begins with its length, then its type. `0x24` marks a class-specific *interface* descriptor (here, MIDI's own descriptors).

| Bytes | Meaning |
|---|---|
| `09 02 36 00 01 01 00 c0 00` | **Configuration:** 54 bytes in total, 1 interface, self-powered (`c0`), draws 0 mA from USB. The keyboard runs on its own power. |
| `09 04 00 00 02 ff 00 ff 00` | **Interface 0:** 2 endpoints, class `ff` (vendor specific). |
| `07 24 01 00 01 24 00` | **MIDIStreaming header**, MIDI spec version 1.00. This is a *standard* USB-MIDI descriptor. |
| `06 24 02 02 01 00` | **MIDI IN jack:** external, ID 1. |
| `09 24 03 02 01 01 01 01 00` | **MIDI OUT jack:** external, ID 1, fed from jack 1. |
| `07 05 01 02 40 00 01` | **Endpoint 0x01 OUT**, bulk transfer, 64 bytes. This is the Mac → keyboard pipe. |
| `07 05 82 02 40 00 01` | **Endpoint 0x82 IN**, bulk transfer, 64 bytes. This is the keyboard → Mac pipe. |

**Key insight:** the interface *says* it's vendor specific, but inside it are **standard USB-MIDI 1.0 descriptors**. The keyboard is a nearly standard USB-MIDI device with a nonstandard label. Linux's open-source USB-MIDI driver has a special case for this pattern in older Yamaha devices: it reads those embedded MIDI descriptors and treats the device as standard. That's the hypothesis the next step tests.

One quirk to handle: standard devices also include a small descriptor after each endpoint saying which jacks it carries (type `0x25`). The DGX-205 leaves these out, so the driver has to assume the defaults: one virtual cable (cable 0) in each direction.

---

## 6. Listening to the keyboard

### Why listening tells us anything

If the keyboard really speaks standard USB-MIDI, then the data on endpoint 0x82 should be **4-byte USB-MIDI event packets**, as defined in the USB "Device Class Definition for MIDI Devices" 1.0 spec. Each packet is:

```
byte 0: high 4 bits = cable number, low 4 bits = Code Index Number (CIN, the kind of message)
bytes 1-3: the MIDI message itself, padded with 00
```

The keyboard doesn't need to be played to test this. Many Yamaha keyboards constantly send two kinds of background message:

- **Active Sensing (`FE`)**, about every 300 ms. It means "I'm still connected."
- **Timing Clock (`F8`)**, many times a second. It's a tempo pulse.

Both are single-byte system messages. In USB-MIDI they should arrive as **`0F FE 00 00`** and **`0F F8 00 00`** (cable 0, CIN `F` = "single byte").

### The tool

`tools/usb-probe/listen.c` claims interface 0, reads endpoint 0x82 for 3 seconds, and prints what arrives. It **sends nothing**, so the piano doesn't make a sound or change any settings.

```sh
clang -I/opt/homebrew/include/libusb-1.0 -L/opt/homebrew/lib -lusb-1.0 \
      tools/usb-probe/listen.c -o listen && ./listen
```

### Result

```
claim interface 0: LIBUSB_SUCCESS
IN 64 bytes: 00 00 00 00 ...            ← empty transfer, all padding
IN 64 bytes: 0f f8 00 00 00 00 ...      ← Timing Clock
IN 64 bytes: 0f f8 00 00 ...
IN 64 bytes: 0f fe 00 00 ...            ← Active Sensing
IN 64 bytes: 0f f8 00 00 ...
...
transfers received: 13
```

**The hypothesis is confirmed.** The data is standard USB-MIDI 1.0 packets on cable 0, exactly as predicted. Three details matter for the driver:

- Each USB transfer is a full 64 bytes padded with zeros. Packets that are all zeros (CIN 0) must be skipped.
- The keyboard sends Timing Clock continuously. That's normal, and apps that don't care about it ignore it.
- Yamaha's old driver didn't block the test (libusb could claim the interface). That makes testing the new driver alongside the old one easier.

---

## 7. Design of the new driver

```
DGX-205 ──USB──▶ YamahaLegacyMIDI.dext  ──MIDIDriverKit──▶ MIDIServer ──▶ GarageBand, Chrome/Edge/Firefox (Web MIDI), ...
                 (USBDriverKit + MIDIDriverKit)
                         ▲
                         │ activates / reports status
              Yamaha Legacy MIDI.app (native Apple Silicon)
              • installs and turns on the driver
              • shows whether the keyboard is connected
              • port routing (replaces the Intel settings panel)
```

### The driver (`.dext`)

1. **Matching.** macOS loads the driver when it sees a USB *interface* with `idVendor = 1177` and `idProduct = 4145`. The ID list lives in the driver's Info.plist, so other older Yamaha models can be added later. Each one needs its own descriptors checked the same way (sections 4 and 5).
2. **Startup.** Open interface 0 with USBDriverKit, open bulk pipes 0x82 (in) and 0x01 (out), and create one MIDI device in MIDIDriverKit with one entity holding one source and one destination, named "DGX-205".
3. **Keyboard → Mac.** Keep a read on 0x82 at all times. For each 4-byte packet: skip it if the CIN is 0, otherwise convert it to UMP and call `IOUserMIDISource::Send()`.
   - Notes, controllers and other channel messages become UMP type 2 (MIDI 1.0 channel voice).
   - System real-time and common messages (clock, active sensing) become UMP type 1.
   - SysEx is split across several USB packets (CIN 4/5/6/7) and gets reassembled into UMP type 3 (7-bit data).
4. **Mac → keyboard.** Data sent to the destination (for example a lesson website playing notes back) is converted from UMP back into USB-MIDI packets and written to 0x01, at most 16 packets per 64-byte transfer.
5. **Unplugging.** When the keyboard disappears, stop cleanly and remove the MIDI device.

### The app

- Uses Apple's `SystemExtensions` framework to ask macOS to install and enable the driver. macOS shows the user an approval prompt (System Settings → General → Login Items & Extensions). Drivers can only be installed through an app like this.
- Shows the driver's state and whether the keyboard is connected.
- **Routing:** Yamaha's panel connected ports to each other. The app does the same with CoreMIDI *thru connections*, a built-in macOS feature that keeps routes in place even when the app isn't running.

### Relationship to Yamaha's driver

None in code. The two can be installed side by side during testing. Once the new driver works, Yamaha's driver and settings panel can be removed.

---

## 8. Signing, Apple's approval, and what it means for people downloading from GitHub

### The vendor ID in decimal

Apple's form asks for the USB vendor ID in decimal: **1177** (= 0x0499, Yamaha). In the driver's entitlements file it's written as the number `1177` under `idVendor`.

### Why Apple makes you ask

A DriverKit driver talks straight to hardware. A malicious or buggy driver that grabbed any USB device could log keystrokes from a keyboard or read files off a USB drive. So Apple:

- grants driver permissions (*entitlements*) to a specific developer team,
- limits USB access to specific vendor IDs, so this driver can only ever touch Yamaha devices,
- requires the finished driver to be signed with that team's certificate and **notarized** (scanned by Apple) before macOS will load it.

### What it means for an open-source project

| Who | What they can do |
|---|---|
| **Most users** | Download the **signed, notarized release** (a `.pkg` or `.dmg`) from the GitHub *Releases* page. It was built and signed with the project owner's approved entitlements, so it installs normally. |
| **Developers building from source** | Can build and test on their own Mac using *development* signing with their own Apple ID. It can't be given to others unless their own team gets the same approval from Apple. |
| **Someone who downloads the source and builds it with no Apple account** | The driver won't load. The only workaround is disabling System Integrity Protection, which shouldn't be recommended to regular users. |

This is how other open-source Mac driver projects work. The source on GitHub is there for transparency and contributions, and the signed release is what people install. The README will say this clearly.

---

### Can one team request more than one set of driver permissions?

Yes. Each request is reviewed on its own. A team can later request other vendor IDs or other driver families (audio, serial and so on). The approval isn't exclusive: other teams can request Yamaha's vendor ID too. Because we aren't Yamaha, Apple may ask for a justification. The honest one is strong: an open-source replacement for a discontinued driver for Yamaha's older keyboards.

---

## 10. Reading Apple's MIDIDriverKit API

MIDIDriverKit is new, and there's no Apple sample project for it in Xcode, so the headers were the reference.

```sh
F="$(xcrun --sdk driverkit --show-sdk-path)/System/DriverKit/System/Library/Frameworks/MIDIDriverKit.framework/Headers"
less "$F/IOUserMIDIDriver.iig" "$F/IOUserMIDIDevice.iig" "$F/IOUserMIDIEntity.iig" "$F/IOUserMIDISource.iig" "$F/IOUserMIDIDestination.iig"
```

The object model, as the headers describe it:

```
IOUserMIDIDriver  (our class subclasses this; it's the IOService macOS loads)
 └─ IOUserMIDIDevice          "DGX-205"            ← AddObject(device) registers it with MIDIServer
     └─ IOUserMIDIEntity       one per USB cable    ← Create(..., numSources, numDestinations) makes the ports
         ├─ IOUserMIDISource       keyboard → Mac   ← we call Send(umpWords, count)
         └─ IOUserMIDIDestination  Mac → keyboard   ← we register SetIOBlock(^(words, count){...})
```

Points the headers state explicitly, which the design depends on:

- MIDIServer finds the driver through an `IOUserMIDIDriverUserClientProperties` dictionary in the driver's Info.plist.
- The destination callback "is called on the real-time thread … should not do any blocking operations". That's why outgoing data goes through a lock-free ring buffer (section 12).
- `StartIO()` and `StopIO()` are how MIDIServer tells the driver to begin and end I/O.

**What the headers don't say:** whether entities and ports also have to be added with `AddObject()`, or whether adding the device covers them. The driver adds only the device, which matches the "Create … with driver" factory pattern. **This will be confirmed on the first real run.** If the keyboard shows up in Audio MIDI Setup with no ports, this is the first thing to change.

### Apple's own drivers as references

- **USB matching:** none of the drivers built into macOS use MIDIDriverKit, but Apple's USB-serial driver (`com.apple.DriverKit-AppleUSBFTDI.dext`) matches a USB *interface* exactly the way ours needs to. Its Info.plist and entitlements were used as a model for the matching keys (`IOProviderClass = IOUSBHostInterface`, `idVendor`, `idProductArray`, `bConfigurationValue`, `bInterfaceNumber`).
  ```sh
  plutil -p /System/Library/DriverExtensions/com.apple.DriverKit-AppleUSBFTDI.dext/Info.plist
  codesign -d --entitlements - /System/Library/DriverExtensions/com.apple.DriverKit-AppleUSBFTDI.dext
  ```
- **A surprise:** Apple's own driver for standard USB-MIDI devices, `/System/Library/Extensions/AppleMIDIUSBDriver.plugin`, still uses the *older* plug-in format on macOS 27. So the older format isn't being removed yet. MIDIDriverKit is still the right choice for a new driver, because it's the direction Apple is heading and it runs in its own protected process.
- **Confirming the system side exists:** a search of macOS's system library cache found `IOUserMIDIDriverUserClient` and `IOUserMIDIDriverUserClientProperties`, so macOS 27's MIDIServer does include the code that connects to MIDIDriverKit drivers.

---

## 11. Project layout and tools

| Path | What |
|---|---|
| `Shared/LegacyMIDIProtocol.h` | Descriptor parser and USB-MIDI ⇄ UMP converters. Pure C++ with no standard library, so the same file compiles in DriverKit and in the tests. |
| `Tests/` | Unit tests built from the **real bytes captured in sections 5 and 6**. Run with `make -C Tests`. |
| `Driver/` | The DriverKit driver: `.iig` interface, `.cpp` implementation, `Info.plist` (matching), `Driver.entitlements`. |
| `App/` | SwiftUI companion app. |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) definition; `xcodegen generate` creates the Xcode project. Installed with `brew install xcodegen`. Using a text file makes changes easy to review on GitHub. |
| `Config/` | Shared build settings. Each developer puts their Team ID and bundle ID in `Config/Local.xcconfig`, which isn't committed. |

**Why the protocol code is separate:** the driver can only run once it's signed and approved, but the conversion logic can be tested right away on any Mac. The tests run with AddressSanitizer and UndefinedBehaviorSanitizer, which catch memory errors that would crash a driver. They cover:

- the DGX-205's real descriptor (endpoints 0x82/0x01, 64 bytes, one cable, missing class-specific endpoint descriptors)
- rejecting a vendor interface that has no MIDI header
- the captured idle traffic (`0f f8 00 00`, `0f fe 00 00`, all-zero padding)
- note on/off, program change, pitch bend
- SysEx of 0, 1, 3, 5, 6, 7, 12, 13 and 100 data bytes, round-tripped USB → UMP → USB byte for byte. These lengths sit on the edges of the 3-byte (USB) and 6-byte (UMP) chunk sizes, where off-by-one bugs live.
- UMP → USB: 2-byte messages, system messages, skipping MIDI 2.0 and utility messages, cable selection

---

## 12. The driver, step by step

Source: `Driver/YamahaLegacyMIDIDriver.cpp`

1. **`Start()`**: macOS calls this when the keyboard's interface matches `Info.plist`.
   - Opens the interface and reads the full configuration descriptor.
   - Runs `ParseMIDIInterface()`. If the MIDIStreaming header or a bulk IN endpoint is missing, it **refuses the device**. This is a second safety check in case the product ID list is ever wrong.
   - Reads the USB product string ("YAMAHA DGX205_3") and replaces it with a friendly name for known models ("DGX-205").
   - Opens the two pipes and creates one 64-byte buffer each way.
   - Builds the MIDI objects (section 10) and calls `RegisterService()` so MIDIServer can connect.
2. **`StartIO()`**: MIDIServer is ready, so the driver queues the first USB read.
3. **`ReadComplete()`**: each 64-byte transfer is split into 4-byte packets, converted to UMP, and passed to `IOUserMIDISource::Send()`. Then the next read is queued.
   - **Why 64-byte reads:** a USB bulk read finishes when the buffer fills or a short packet arrives. The keyboard always sends full, zero-padded 64-byte packets. A 512-byte request would wait for eight packets before returning anything, delaying every note.
4. **Mac → keyboard:** MIDIServer calls the destination's block on a real-time thread. The block converts UMP into USB packets and puts them in a 1024-entry **lock-free ring buffer**: no locks, no memory allocation, no waiting. It then wakes the driver's normal queue, which copies up to 16 packets (64 bytes) into the OUT buffer and sends them. When a send finishes, the next batch goes.
5. **Errors:**
   - A *stall* (the device rejected a transfer) is cleared and reading continues.
   - "Device gone" errors stop reading quietly.
   - **A bug found by review before the first run:** if MIDIServer stopped and restarted I/O quickly, the old read's "aborted" notice could arrive *after* the restart. The first version then stopped reading, so the keyboard would go silent until it was replugged. Fixed: an aborted read is re-queued if I/O is running again.
6. **`Stop()`**: unplugging aborts the pipes, closes the interface and removes the MIDI device.

### Build problems hit, and fixes

| Error | Cause | Fix |
|---|---|---|
| `use of undeclared identifier 'snprintf'` | DriverKit's C library is cut down; `snprintf` is there but needs `<stdio.h>` included explicitly | Added the include |
| `undeclared identifier 'kIOUSBPipeStalled'` | That's the name in the old kernel USB API. DriverKit calls it `kUSBHostReturnPipeStalled` | Found by searching the SDK headers |
| Swift 6: `sending 'request' risks causing data races` | The SystemExtensions callbacks hand over objects Swift can't prove are thread-safe | Requests are submitted on the main queue, so the callbacks run there. They now pass only plain values (an ID and yes/no flags) into the app's state |
| `cannot convert … Unmanaged<CFData>?` | Two CoreMIDI routing functions take a non-optional out-pointer | Start with a placeholder value |

---

## 13. The companion app

Source: `App/Sources/`

- **`DriverManager.swift`** asks macOS to install or remove the driver (`OSSystemExtensionRequest`) and reports its state: not installed, waiting for approval, enabled, needs restart. macOS requires the app to be in `/Applications` for this, and the app says so.
- **`USBDeviceWatcher.swift`** watches the I/O Registry, the same data `ioreg` shows, for Yamaha devices (vendor 0x0499). It shows whether our driver is attached by walking the tree *device → interface → our driver*.
- **`MIDIManager.swift`**:
  - **Monitor:** connects to a MIDI source and turns UMP words into readable lines like "Note On ch 1 C4 velocity 100". Clock and active sensing are hidden by default, since the DGX-205 sends them constantly.
  - **Test note:** sends middle C to a chosen destination to check the Mac → keyboard direction.
  - **Routing:** creates CoreMIDI *thru connections* with a "persistent owner" ID. MIDIServer keeps these running after the app quits, which is what Yamaha's USB-MIDI Patch panel was for.

---

## 15. First signed build and first install attempt

### Signing

```sh
xcodebuild ... -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
```

Three problems, in order:

1. **"The login details for account … were rejected."** Xcode's saved Apple ID session had expired. Fixed by signing in again in Xcode → Settings → Accounts.
2. **"Device … isn't registered in your developer account."** Development builds only run on Macs listed in the account. `-allowProvisioningDeviceRegistration` lets Xcode add this Mac.
3. Then **BUILD SUCCEEDED**. Xcode registered the bundle IDs `org.legacymidi.yamaha` (app) and `org.legacymidi.yamaha.Driver` (driver) and created development profiles.

### Do we need to wait for Apple's approval? No, not for testing.

The development profile embedded in the driver grants all three permissions *before* Apple approves the request:

```sh
security cms -D -i ".../LegacyMIDIDriver.dext/embedded.provisionprofile" | plutil -extract Entitlements xml1 -o - - | plutil -p -
#   com.apple.developer.driverkit             => true
#   com.apple.developer.driverkit.family.midi => true
#   com.apple.developer.driverkit.transport.usb => [ { idVendor => "*" } ]   ← any vendor, development only
```

Apple's approval only matters for the Developer ID (release) build that other people install.

### Removing Yamaha's driver

The removal command was built from the installer receipts (section 1), not from Yamaha documentation. That raised a fair question: how would a normal user do this? They wouldn't. So the app now detects Yamaha's old files and offers a **Remove Yamaha's Old Driver…** button. It uses the standard macOS administrator password dialog and removes only the two paths from the receipts (`App/Sources/OldYamahaDriver.swift`).

### "Install Driver" spun briefly and went back to "Not installed"

The background log capture showed what sysextd, the system process that installs extensions, did with the request:

```
sysextd  client activation request for org.legacymidi.yamaha.Driver
sysextd  attempting to realize extension with identifier org.legacymidi.yamaha.Driver
sysextd  no policy, cannot allow apps outside /Applications
```

But the running app *was* in /Applications:

```sh
ps -o command -p <pid>   →  /Applications/Legacy MIDI.app/Contents/MacOS/Legacy MIDI
mdfind "kMDItemCFBundleIdentifier == 'org.legacymidi.yamaha'"
   →  .../build/DD/Build/Products/Debug/Legacy MIDI.app     ← Xcode's build copy
   →  /Applications/Legacy MIDI.app
```

**Diagnosis:** two copies of the app were registered under the same bundle ID. This is a hypothesis to be confirmed by the next attempt: macOS appears to have picked Xcode's build copy when looking up the driver, and refused it because of its location.

**Fixes:**

- `scripts/dev-install.sh` builds, copies to /Applications, then unregisters and deletes the build copy (`lsregister -u`).
- **A bug in the app:** it hid the failure and showed "Not installed". Error handling written for the *status check* (where "not found" is normal) was also being applied to the *install request*. Now install and removal failures always show the real error and its code.

---

## 16. Getting the driver installed and launched

### Error 4 continued, even with only one copy

After the build copy was removed, the error remained. That **disproved** the duplicate-copy hypothesis from section 15. A Release build (no debug-dylib launcher) failed the same way, ruling out the Debug layout as well.

The strings compiled into sysextd gave a more specific message, "Failing to realize … as the app requesting activation isn't in the /Applications folder and developer/groundhog mode isn't on":

```sh
strings -a /System/Library/Frameworks/SystemExtensions.framework/Versions/A/Helpers/sysextd | grep -iE "Applications|policy"
```

The cause was found by **comparing against extensions macOS accepts**:

| Extension | File name inside the app | Bundle ID |
|---|---|---|
| ProtonVPN (accepted) | `ch.protonvpn.mac.WireGuard-Extension.systemextension` | `ch.protonvpn.mac.WireGuard-Extension` |
| Apple USB-serial driver | `com.apple.DriverKit-AppleUSBFTDI.dext` | `com.apple.DriverKit-AppleUSBFTDI` |
| Ours | `LegacyMIDIDriver.dext` ✗ | `org.legacymidi.yamaha.Driver` |

**Root cause:** macOS finds an extension by looking for `<bundle ID>.dext` inside the app. Ours wasn't there under that name, hence "not found" (error 4). sysextd then fell back to a search that only developer mode allows, which logged the misleading "outside /Applications" message.

**Fix:** `PRODUCT_NAME: $(PRODUCT_BUNDLE_IDENTIFIER)` for the driver target in `project.yml`.

**Lesson:** a log message can describe the *last* check that failed rather than the real problem. Comparing against something that works was faster than reasoning from the message.

### Driver matched the keyboard, then was blocked from launching

After the rename, macOS asked for approval and `systemextensionsctl list` showed the driver `[activated enabled]`. The log showed macOS **matching the driver to the DGX-205's interface and launching it**, so the Info.plist matching works. Then:

```
taskgated-helper  Provisioning Profile Validation: profile 'UTMYDL859R.org.legacymidi.yamaha.Driver' is not provisioned for this device
taskgated-helper  embedded provisioning profile not valid: … "Provisioning profile does not allow this device."
amfid             … "No matching profile found"
kernel            AMFI: … code signature validation failed fatally
kernelmanagerd    Error launching dext "org.legacymidi.yamaha.Driver": … "Exec format error"
```

(The "Exec format error" is misleading. The binary is fine; the launch was refused because of its signature.)

Comparing this Mac's hardware ID with the lists in the two profiles:

```sh
system_profiler SPHardwareDataType | grep "Provisioning UDID"   # 00006041-0018412C0150801C
security cms -D -i <bundle>/embedded.provisionprofile | plutil -p - | grep -A3 ProvisionedDevices
```

- **App profile** (created 13:30:11 UTC): includes this Mac ✓
- **Driver profile** (created 13:30:01 UTC): two other devices only ✗

The driver's profile was made during the build that failed because this Mac wasn't registered yet, and Xcode kept reusing it.

**Fixes:**
- Deleted the cached profiles from `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` so Xcode had to fetch fresh ones. The new driver profile includes this Mac.
- `scripts/dev-install.sh` now gives every test build a unique build number (`CURRENT_PROJECT_VERSION=YYYYMMDDHHMM`), so macOS always replaces the installed driver rather than keeping an older copy with the same version.

### App bug fixed along the way

The app said "No Yamaha USB device connected" while the keyboard was plugged in. Tested on its own, a matching dictionary with a bare `idVendor` key found **0** devices; the same key inside `IOPropertyMatch` found **1**. A bare property key works in a driver's Info.plist personality, but when an app *searches* the registry it has to go inside `IOPropertyMatch`.

---

## 17. First runs of the driver: crashes, and what the framework actually expects

### The USB permission: specific vendor vs. wildcard

With the profile fixed, the launch was refused for a new reason:

```
taskgated-helper  org.legacymidi.yamaha.Driver: Unsatisfied entitlements: com.apple.developer.driverkit.transport.usb
```

The development profile grants USB access as `idVendor = "*"`. The driver requested `idVendor = 1177`. macOS compares the two **literally**, so a specific ID doesn't count as covered by the wildcard. Fix: `Driver/Driver-Development.entitlements` (wildcard) for Debug builds; `Driver/Driver.entitlements` (1177) stays for Release, to match the distribution profile Apple will issue. The Info.plist matching still limits the driver to the DGX-205.

A related mistake in an earlier fix: the unique build number `202611300854` was rejected with *"CFBundleVersion must be a valid kext version"*. Drivers use the old kext format: up to 4 digits, then at most 2 per part. Dev builds now use `<day of year>.<hour>.<minute>`, e.g. `334.9.19`.

### First launch: the driver started, then crashed 3 ms later

```
YamahaLegacyMIDI: started for DGX-205 (0x0499:0x1031), IN ep 0x82 x1 cable(s), OUT ep 0x01 x1 cable(s)
DK: YamahaLegacyMIDIDriver::start(IOUSBHostInterface) ok
YamahaLegacyMIDI: I/O started
DK: YamahaLegacyMIDIDriver:force close
Driver org.legacymidi.yamaha.Driver has crashed 1 time(s)
```

The USB side worked: matching, opening the interface, and descriptor parsing (correct endpoints and cable count on real hardware). The crash came when MIDIServer connected. MIDIServer then crashed too, in its own cleanup code (`MIDIDriverPlugin_DriverKit::DeviceIO::stop()` → `os_eventlink_cancel` on a null pointer). That left the Mac with no MIDI at all, which is why the app's dropdowns were empty and a test client got `-2` ("null connection").

**Where to find crash reports:** apps crash to `~/Library/Logs/DiagnosticReports/`; drivers, which run as a system user, crash to `/Library/Logs/DiagnosticReports/`.

The driver's crash report:

```
EXC_BAD_ACCESS  KERN_INVALID_ADDRESS at 0x28      (a null object)
0 DriverKit      IOMemoryMap::GetAddress()
1 MIDIDriverKit  IOUserMIDIDevice::_GetIOBuffer(...)
2 MIDIDriverKit  IOUserMIDIIOObject::init(...)
3 MIDIDriverKit  … IOUserMIDIDevice::_RegisterIOThread()
…               IOUserMIDIDriverUserClient::ExternalMethod     ← MIDIServer calling in
```

The device's shared I/O memory hadn't been *mapped* when MIDIServer asked for it.

### Reading the framework to find out why

The headers don't say what makes that memory ready, so the framework's compiled code was examined. DriverKit libraries live in their own shared cache. Xcode includes Apple's extractor, which can pull a single library out:

```sh
# dsc_extractor.bundle ships inside Xcode (here under the visionOS platform)
dyld_shared_cache_extract_dylibs_progress(
    "/System/Volumes/Preboot/Cryptexes/OS/System/DriverKit/System/Library/dyld/dyld_shared_cache_arm64e", outDir)
xcrun llvm-objdump -d -C .../MIDIDriverKit.framework/MIDIDriverKit
```

What the disassembly showed:

1. **`IOUserMIDIDevice::init`** (run by `Create()`) allocates the buffers: two 16 KB data buffers and two 192-byte status buffers. It doesn't map them.
2. **`_GetIOBuffer`** reads the two **memory maps** from the device's internal data (offsets `0x78`/`0x80`). These were null.
3. The only code that fills those map slots is the block inside **`IOUserMIDIDevice::StartIO()`**. It takes the buffer, creates a mapping, stores it at `0x78`, and calls `_PropertiesChanged` to tell MIDIServer.
4. **`IOUserMIDIDriver::StartIO(OSArray*)`**, the base-class method our driver's `StartIO` called through to, is a single `ret` instruction. It does nothing.

**Root cause:** the driver is responsible for calling `StartIO()` on each of its devices from its own `StartIO()`, and `StopIO()` from `StopIO()`. Ours didn't, so the device's buffers were never mapped. The header comment "Tells the device to start MIDI I/O" is accurate, but it doesn't say the driver has to make that call itself.

This is a clean-room approach: Apple's framework, which our driver links against, was read to understand the interface it expects. No Yamaha code was involved.

### A stuck upgrade

Installing the fixed build while the keyboard was connected left the **old** (crashing) build in the state `terminating for upgrade via delegate`. It kept being relaunched and crashing; the new crash reports showed version 334.9.0, the build *without* the fix. After that, every install attempt failed with error 4, and sysextd logged:

```
activateDecision found two entries for teamID("UTMYDL859R") org.legacymidi.yamaha.Driver in state: …
```

The stuck entry needs a restart to clear. **Lesson for testing:** unplug the keyboard before installing a new driver build, so no running instance has to be replaced.

### App fixes from this round

- The app connected to MIDIServer once, at launch. If MIDIServer was down, the app stayed disconnected ("CoreMIDI setup failed (-304)"). It now retries every two seconds.
- The error 4 message used to blame a duplicate app copy. It now explains the usual cause (a previous version still being removed) and the fix.

---

## 18. After the restart: it works, and one last app crash

After the restart the stuck old driver was gone. The fixed driver (build 334.9.22) installed cleanly with the keyboard unplugged. When the keyboard was turned on, the **driver** worked, but the **app** crashed every time.

**How I knew which part failed:** the system crash-report folder (`/Library/Logs/DiagnosticReports`) had no new driver or MIDIServer reports. Only the app's own folder (`~/Library/Logs/DiagnosticReports`) had new `Legacy MIDI-….ips` files. The crashing thread was a CoreMIDI thread (`MIDIInPortThread`) running our "message received" block. It stopped in `dispatch_assert_queue` with `EXC_BREAKPOINT`.

That crash was actually good news. It meant notes were travelling from keyboard to USB to the driver to MIDIServer, and into the app.

**Why it crashed:** `MIDIManager` is marked `@MainActor`, meaning its code runs only on the main thread. In Swift 6, a closure written inside such a class is also treated as main-thread code, and Swift inserts a check that stops the program if it runs anywhere else. CoreMIDI calls the receive block on its own thread, so the check fired on the first note.

**Fix:** the two CoreMIDI blocks are now built in `nonisolated` helper functions (`makeReceiveBlock`, `makeNotifyBlock`). They decode on CoreMIDI's thread and then hand the text to the main thread.

**Confirmation:**
- A small CoreMIDI listing script shows `DGX-205 … Source 0` and `DGX-205 … Destination 0`.
- The driver log shows `I/O started` when MIDIServer connects.
- The Monitor shows notes as keys are played.

The driver's earlier "I/O stopped" / "Failed to wait on host eventlink" lines lined up exactly with the app crashes. MIDIServer was shutting the device's I/O down cleanly when the app's client went away; the driver itself hadn't failed.

---

## 19. Sending to the keyboard crashed the driver

Clicking "Play Middle C" played nothing, and the DGX-205 vanished from the app's lists for a moment. The vanishing was the driver crashing and macOS relaunching it.

The crash report (`/Library/Logs/DiagnosticReports/org.legacymidi.yamaha.Driver-….ips`) showed:
- `EXC_BAD_ACCESS (KERN_PROTECTION_FAILURE)` inside `QueueWriteIfNeeded`.
- The crash came from the block that `EnqueueOutgoing` dispatches.

"Protection failure" means the memory exists but writing to it isn't allowed.

**Cause:** the output buffer was created with `CreateIOBuffer(kIOMemoryDirectionOut, …)`. The direction is described from the device's side: "Out" means the device only reads this memory. DriverKit takes that literally and maps the buffer into the driver as read-only. Our driver has to write the outgoing packet into it before the device can read it, so the first write crashed.

**Fix:** create it with `kIOMemoryDirectionInOut`, as Apple's USB sample code does. The input buffer was never affected, which is why playing the keyboard into the Mac already worked.

**Also fixed in this build: port names.** The ports appeared as "DGX-205 DGX-205 Source 0". CoreMIDI builds the display name from the device name, the entity (port) name and the endpoint name, and our endpoints had the default names "Source 0" and "Destination 0". The source and destination are now named after the port as well.

---

## 20. Why the driver kept getting "stuck"

A DriverKit driver should only run while its device is present. macOS launches the driver process when the keyboard is plugged in and turned on, and ends it when the keyboard goes away. Nothing should keep running when the keyboard is off.

Ours didn't stop. After the keyboard was unplugged at 23:17:27, the log showed `stopping`, `Calling StopIO on device 2`, `IOUserMIDIDriverUserClient disconnected`, and then nothing. The driver process (pid 1888) was still alive minutes later. `ioreg` showed that the driver's service object was gone, but its host process (`IOUserServer(org.legacymidi.yamaha.Driver-…)`, retain 10) was still there.

That is why upgrades got stuck:
1. `systemextensionsctl` showed the old version as `terminating for upgrade via delegate`. macOS waits for the old process to exit before switching versions, and it never did.
2. kernelmanagerd kept matching the keyboard to the *old* version. Its files were already being removed, so the launch failed with `Exec format error`.
3. The keyboard stayed on "Waiting for driver" until a restart killed the old process.

**Cause: a reference cycle.**
- `IOUserMIDIDevice::Create(this, …)` makes the MIDI device keep a reference to the driver that owns it.
- The driver kept references to the device and its sources, and released them only in `free()`.
- `free()` only runs once nothing references the driver, which can't happen while the device still does. So the process never exited.

**Fix:** `Stop()` now releases the device and sources itself, right after `RemoveObject()`. `free()` now logs `freed`, so the logs show directly whether the driver really went away.

---

## 21. A safety net for a stuck driver

The section 20 fix should stop the driver from getting stuck in the first place. But a crash, or a future bug, could still leave an old driver process running, and a person shouldn't need a restart or Terminal to fix that. Running `sudo kill -9 <pid>` on the leftover process cleared the stuck state immediately. The upgrade finished and the keyboard worked without a restart. So the app now does the same thing itself (`App/Sources/StuckDriver.swift`).

1. **Detect** (no password needed):
   - `systemextensionsctl list` shows whether any version of our driver is `[terminating …]`.
   - The app lists running processes (`proc_listallpids` + `proc_pidpath`) and keeps the ones whose executable lives in `/Library/SystemExtensions/<UUID>/org.legacymidi.yamaha.Driver.dext/`.
   - It reads each one's build number from the `Info.plist` beside it. A process whose version is the terminating one, or whose files are already gone, is the stuck one.
2. **Clear:** the app runs `kill -9` on only those processes, as administrator, using macOS's standard password dialog. It's the same mechanism used to remove Yamaha's old driver (`AdminShell`).
3. **Retry:**
   - Install Driver and Remove Driver run the check first.
   - If macOS still answers with error 4, the app clears and retries once.
   - If the person cancels the password prompt, the app explains why the step matters.

---

## 22. Verified clean shutdown, uninstall, icon

**Shutdown verified.** We tested an update with the keyboard on, from 334.23.19 to 334.23.24, which is exactly the case that used to get stuck. It replaced the old version cleanly, with no password prompt and no restart. When the keyboard was turned off, the log showed `stopping` and then `freed` one millisecond later. Afterwards no driver process was running, and `systemextensionsctl list` showed a single version. The driver now uses no resources at all while the keyboard is off.

**Uninstall.** Routes aren't stored in the driver or the app. They are CoreMIDI "thru connections" that MIDIServer (part of macOS) keeps and runs, and they survive restarts. Deleting the app alone would leave them behind, so Setup now has an **Uninstall Legacy MIDI…** button. It:
- removes this app's routes;
- deactivates the driver, clearing a stuck copy first if needed;
- deletes the app's preferences and saved window state;
- moves the app to the Trash and quits.

**Icon.** `tools/icon/make-icon.swift` draws the icon in code: a MIDI 5-pin DIN connector with "LM", over piano keys. It's rendered at 1024 px and resized with `sips` into `App/Resources/Assets.xcassets/AppIcon.appiconset`. To change the icon, edit the script and re-run it.

**Measured sizes:**
- App: 1.9 MB on disk.
- Driver: 129 KB executable.
- Running app: about 35 MB memory footprint, idle CPU 0%.
- Driver: only runs while the keyboard is on.

---

## 23. Letting keyboards identify themselves

Until now the driver matched one product ID (0x1031, the DGX-205). Every new model would have
needed a code change and a new release, even though the driver never relied on anything
model-specific: it already learned the ports and endpoints from the keyboard's own descriptors.

### How macOS chooses a driver

When a USB device appears, macOS creates a registry entry for the device and for each of its
interfaces. For each interface it compares the interface's properties against the "personalities"
(matching dictionaries) that installed drivers register. Each personality has a score, and more
specific matches score higher. macOS tries the best-scoring driver first. If that driver's
`Start` fails, it tries the next one.

This is a dictionary comparison done once when the device appears. Nothing scans or waits, so a
broad rule can't slow anything down or lock anything up.

### Apple's rules for vendor-specific interfaces

Apple's USB matching only accepts certain combinations of keys. For a vendor-specific interface
(class `0xFF`) the meaning of subclass and protocol is up to the vendor, so they may only be
matched together with `idVendor`. The DGX-205's MIDI interface reads (from `ioreg` and the
descriptor bytes in section 4):

```
bInterfaceClass 0xFF   bInterfaceSubClass 0x00   bInterfaceProtocol 0xFF
```

The personality is now: `idVendor 1177` + `bInterfaceSubClass 0` + `bInterfaceProtocol 255`. That
means "any Yamaha vendor-specific interface shaped like the old keyboards' MIDI interface". It's a
general rule, so any driver that matches a device by exact product ID outranks it.

### The safeguards, inside the driver

1. **Never-claim list** (`kNeverClaim`): product IDs the driver must refuse outright. The check
   happens before the interface is opened, so those devices aren't touched at all.
2. **Descriptor check**, already present: the interface must contain a MIDIStreaming header and
   a usable IN endpoint, or `Start` fails and macOS moves on.
3. **No leftovers when declining:** the failed-`Start` path now releases the MIDI objects too,
   using the same helper as `Stop`, so the section 20 cycle can't leave a process behind for a
   declined device.

Models without a tested entry are named from their own USB product string, e.g.
"YAMAHA DGX205_3" becomes "DGX205_3".

### The app

- **Device type:** for each Yamaha device, `USBDeviceWatcher` now reads the interfaces from the
  registry and tells three cases apart:
  - a vendor-specific interface (needs this driver);
  - a standard USB-MIDI interface (class 1, subclass 3), which macOS handles itself;
  - nothing MIDI-like.
- **Copy Diagnostic Info** (`Diagnostics.swift`): copies a report containing:
  - app and macOS versions, Mac model, driver status;
  - vendor and product IDs, device version, and the interfaces;
  - the raw configuration descriptor.

  The descriptor is read through IOUSBLib's `GetConfigurationDescriptorPtr`. That doesn't open
  the device, needs no administrator rights, and works even while our driver is using the
  keyboard. Serial numbers and user or computer names are left out because the report is meant
  for public GitHub issues.

---

## 24. An update waits for the keyboard to reconnect, by design

After installing the build with the new matching rule while the keyboard was on, the app said
Ready, but `systemextensionsctl list` showed the previous version as
`[terminating for upgrade via delegate]`. The running driver process came from the previous
version's folder, and the keyboard's registry entry still showed the old `idProductArray`
personality.

The sysextd log shows this isn't a failure: the new version reached `activated_enabled`
straight away. macOS **does not stop a driver that's serving a device** just because a newer
version arrived. The old version keeps working until its device goes away; then the new
version matches when the device comes back. The earlier "stuck" episodes were this same waiting
state, except that the old process never exited (section 20), so the wait never ended.

The app now shows this case as its own status ("Updated. Turn your keyboard off and on again to
start using the new version."), checking every few seconds until the old version has gone. It
uses the same detection as the stuck-driver safety net: a terminating version whose process is
still running. Clicking Install Driver again in this state still works: the safety net ends the
old process (after a password prompt) and the new version takes over immediately.

## 25. Two copies, combined

On 6 December we found a second copy of the project in `~/src/legacy-midi`, with no git
history. It was a copy of the last commit here (1 December, 13:41), reworked that afternoon
for publishing as open source, and it is the copy that was installed and in use: its driver,
`org.legacymidi.app.Driver` 0.1.0 (335.16.23), was the one macOS had running. What it added:

- **Licence:** GPL-3.0-or-later instead of MIT, matching MIDI Player Piano.
- **Shared model table:** `Shared/YamahaModels.h` (tested models, never-claim list, quirks such
  as "no class descriptors"), read by the driver and checked against the app by a test.
- **`Packages/LegacyMIDICore`:** the app's pure logic (descriptor decoding, the
  `systemextensionsctl` parser, monitor text, diagnostic report), tested with `swift test`,
  including fuzz tests and consistency tests that compare facts repeated across the project.
- **Tests:** C++ unit, integration (fixture) and fuzz tests for the driver code, with captured
  descriptor, stream and report fixtures; a hardware test script.
- **GitHub:** CI and release workflows, Dependabot, issue templates for bug and keyboard
  reports, `CONTRIBUTING.md`, `SECURITY.md`.
- **Docs:** `ARCHITECTURE.md`, `RELEASING.md`, `SUPPORTING-A-KEYBOARD.md`.
- **Bundle ID prefix:** `org.legacymidi.app` (in the untracked `Config/Local.xcconfig`).

Nothing was only in this repository except this journal and the update check (below), so the
reworked copy was committed on top of the history here, with both added. Everything built and
every test passed before and after.

## 26. Checking for updates

The app now looks for a newer release when it opens, as MIDI Player Piano does. It asks
GitHub's "latest release" API for `BradAF/legacy-midi` (which skips drafts and pre-releases,
including the rolling "Latest build") and compares the release's tag with the app's
`CFBundleShortVersionString` (`MARKETING_VERSION` in `Config/Shared.xcconfig`). Nothing else
is sent; the request carries only a `LegacyMIDI/<version>` user agent.

- **Newer release:** a banner above the tabs with a Download button (the release's page) and a
  close button. *Setup → Updates* shows the version and the result, has Check Now and an
  on/off switch for the startup check (saved in the app's defaults,
  `checkForUpdatesOnStartup`), and the app menu has Check for Updates….
- **Quiet at startup:** no network, or no releases yet (GitHub answers 404), shows nothing.
  Checking by hand says why.
- **Logic in `LegacyMIDICore`** (`Updates.swift`): reading GitHub's answer, and comparing
  versions as numbers ("0.10" after "0.9"), a leading "v" allowed, a pre-release before its
  release. Tested in `UpdatesTests.swift`. `App/Sources/UpdateChecker.swift` does the asking.
- **Releasing:** tag each release `vX.Y.Z` to match `MARKETING_VERSION`, or the app won't
  see it as newer.

---

## Status and next steps

- [x] Inventory of the installed Yamaha software
- [x] Confirmed MIDIDriverKit is available (Xcode 27.2, DriverKit 27.2 SDK)
- [x] Identified the keyboard: 0x0499 / 0x1031, vendor-specific interface with standard USB-MIDI inside
- [x] Confirmed the data format by listening (standard USB-MIDI 1.0 packets, cable 0)
- [x] Project folder and git repository created; diagnostic tools saved in `tools/usb-probe/`
- [x] DriverKit entitlement request sent to Apple (vendor ID 1177, MIDI family)
- [x] Protocol layer written and unit-tested against captured hardware bytes
- [x] Driver written; compiles cleanly for DriverKit with warnings treated as errors
- [x] Companion app written; builds with the driver embedded at `Contents/Library/SystemExtensions/`
- [x] README and MIT license
- [x] Bundle ID prefix: `org.legacymidi.yamaha`
- [x] First signed development build (Xcode registers the app and driver IDs and creates a development profile)
- [x] Driver installs, matches the DGX-205, opens its USB interface and parses its descriptors on real hardware
- [x] Found and fixed the first crash: the driver must call `IOUserMIDIDevice::StartIO()` itself (section 17)
- [x] Restart, install the fixed build with the keyboard unplugged, then confirm the device and ports appear and notes reach the Monitor (section 18)
- [x] Mac -> keyboard (test note) and keyboard -> Mac (Monitor) both work
- [x] Driver process exits when the keyboard is turned off; updating with the keyboard on works
- [ ] Test with GarageBand and a Web MIDI site in Chrome
- [x] Combined with the reworked copy (section 25); update check against GitHub releases (26)
- [ ] Release build: Developer ID signing, notarization, installer package
- [ ] Find the oldest macOS version MIDIDriverKit supports (the SDK doesn't say; currently targeting 27.0)
