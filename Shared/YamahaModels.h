// YamahaModels.h
//
// Per-model knowledge, shared by the driver and the tests: friendly names for tested
// models, products the driver must never claim, and per-model quirks.
//
// The driver does not need an entry here to support a keyboard. Any Yamaha interface
// matched by Driver/Info.plist whose descriptors contain USB-MIDI is used automatically.
// See docs/SUPPORTING-A-KEYBOARD.md for when to add an entry.
//
// Keep kTestedModels in sync with USBDeviceWatcher.testedModels in the app; the test
// suite checks this.
//
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <stdint.h>
#include <stddef.h>

namespace legacymidi {

constexpr uint16_t kYamahaVendorID = 0x0499;

struct TestedModel {
    uint16_t productID;
    const char* name;
};

// Models confirmed working on real hardware.
constexpr TestedModel kTestedModels[] = {
    { 0x1031, "DGX-205" },
};

// Products the driver must refuse even if their descriptors look like USB-MIDI, for example
// devices that have a better dedicated driver. 0x0000 is a placeholder so the array is never
// empty; it is not a valid product ID.
constexpr uint16_t kNeverClaim[] = {
    0x0000,
};

// Quirk flags.
enum : uint32_t {
    // The vendor-specific interface has bulk endpoints but no MIDIStreaming class
    // descriptors. Treat it as USB-MIDI with one cable per endpoint.
    kQuirkNoClassDescriptors = 1u << 0,
};

struct ModelQuirk {
    uint16_t productID;
    uint32_t flags;
};

// 0x0000 is a placeholder so the array is never empty.
constexpr ModelQuirk kModelQuirks[] = {
    { 0x0000, 0 },
};

inline const char* TestedModelName(uint16_t productID)
{
    for (const TestedModel& m : kTestedModels) {
        if (m.productID == productID) return m.name;
    }
    return nullptr;
}

inline bool IsNeverClaim(uint16_t productID)
{
    if (productID == 0) return false;
    for (uint16_t pid : kNeverClaim) {
        if (pid == productID) return true;
    }
    return false;
}

inline uint32_t QuirksFor(uint16_t productID)
{
    if (productID == 0) return 0;
    for (const ModelQuirk& q : kModelQuirks) {
        if (q.productID == productID) return q.flags;
    }
    return 0;
}

// Name shown to apps: the tested-model name if known, otherwise the USB product string with a
// leading "YAMAHA " removed (the manufacturer is shown separately), otherwise a generic name.
// Output is truncated to fit and always NUL-terminated; nothing is written if outSize is 0.
inline void DisplayNameFor(uint16_t productID, const char* usbProductString, char* out, size_t outSize)
{
    if (out == nullptr || outSize == 0) return;
    auto copy = [&](const char* src) {
        size_t i = 0;
        for (; src[i] != '\0' && i + 1 < outSize; ++i) out[i] = src[i];
        out[i] = '\0';
    };
    if (const char* tested = TestedModelName(productID)) { copy(tested); return; }
    const char* name = usbProductString != nullptr ? usbProductString : "";
    const char prefix[] = "YAMAHA ";
    size_t p = 0;
    while (prefix[p] != '\0' && name[p] == prefix[p]) ++p;
    if (prefix[p] == '\0') name += p;
    copy(name[0] != '\0' ? name : "Yamaha USB-MIDI");
}

}  // namespace legacymidi
