// LegacyMIDIProtocol.h
//
// Dependency-free C++ shared by the driver (DriverKit) and the tests (macOS). It avoids the
// C++ standard library so it compiles unchanged in DriverKit.
//
// Three jobs:
//   1. Parse the USB configuration descriptor of a "vendor-specific but really USB-MIDI"
//      interface (the pattern used by older Yamaha keyboards such as the DGX-205).
//   2. Convert USB-MIDI 1.0 event packets (4 bytes each) -> Universal MIDI Packets (UMP),
//      which is what MIDIDriverKit's IOUserMIDISource::Send() expects.
//   3. Convert UMP -> USB-MIDI 1.0 event packets for data going back to the keyboard.
//
// References (public specifications):
//   - USB Device Class Definition for MIDI Devices, Release 1.0 (usb.org), section 4 (event packets)
//   - Universal MIDI Packet (UMP) Format and MIDI 2.0 Protocol, v1.1 (midi.org)
//
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <stdint.h>
#include <stddef.h>

namespace legacymidi {

// ============================================================================
// 1. Descriptor parsing
// ============================================================================

constexpr uint8_t kDescTypeInterface   = 0x04;
constexpr uint8_t kDescTypeEndpoint    = 0x05;
constexpr uint8_t kDescTypeCSInterface = 0x24;  // class-specific interface (MIDIStreaming)
constexpr uint8_t kDescTypeCSEndpoint  = 0x25;  // class-specific endpoint  (MIDIStreaming)
constexpr uint8_t kMSSubtypeHeader     = 0x01;
constexpr uint8_t kMSSubtypeGeneral    = 0x01;  // MS_GENERAL endpoint descriptor
constexpr uint8_t kMaxCables           = 16;    // a USB-MIDI endpoint carries at most 16 virtual cables

struct MIDIInterfaceInfo {
    bool     hasMIDIStreamingHeader = false;  // found the 0x24/0x01 header inside the interface
    bool     headerAssumed = false;          // no header, but a quirk said to treat it as MIDI
    uint8_t  inEndpoint   = 0;               // device -> host (address has bit 7 set), 0 if none
    uint8_t  outEndpoint  = 0;               // host -> device, 0 if none
    uint16_t inMaxPacket  = 0;
    uint16_t outMaxPacket = 0;
    uint8_t  inCables     = 0;               // number of virtual cables on the IN endpoint
    uint8_t  outCables    = 0;               // number of virtual cables on the OUT endpoint

    bool usable() const {
        return hasMIDIStreamingHeader && inEndpoint != 0 && inMaxPacket >= 4 && inCables > 0;
    }
};

// Walks a full configuration descriptor and describes interface `interfaceNumber`
// (alternate setting 0). Returns false if the interface was not found or the data is malformed.
//
// Endpoints without a class-specific (0x25) descriptor are assumed to carry one cable; some
// Yamaha devices omit it. If `assumeMIDIStreaming` is set (see kQuirkNoClassDescriptors in
// YamahaModels.h), an interface with no MIDIStreaming header is still treated as USB-MIDI.
inline bool ParseMIDIInterface(const uint8_t* config, size_t length, uint8_t interfaceNumber,
                               MIDIInterfaceInfo* out, bool assumeMIDIStreaming = false)
{
    if (config == nullptr || out == nullptr || length < 9) return false;
    *out = MIDIInterfaceInfo{};

    bool inside = false, found = false, reachedNextInterface = false;
    uint8_t lastEndpoint = 0;  // endpoint the next 0x25 descriptor refers to
    size_t i = 0;
    while (i + 2 <= length) {
        const uint8_t bLength = config[i];
        const uint8_t bType   = config[i + 1];
        if (bLength < 2 || i + bLength > length) return false;  // malformed
        const uint8_t* d = config + i;

        if (bType == kDescTypeInterface && bLength >= 9) {
            if (inside) { reachedNextInterface = true; break; }  // done
            if (d[2] == interfaceNumber && d[3] == 0 /* alt setting */) { inside = true; found = true; }
        } else if (inside) {
            if (bType == kDescTypeCSInterface && bLength >= 7 && d[2] == kMSSubtypeHeader) {
                out->hasMIDIStreamingHeader = true;
            } else if (bType == kDescTypeEndpoint && bLength >= 7) {
                const uint8_t addr = d[2];
                const uint8_t xfer = d[3] & 0x03;            // 2 = bulk, 3 = interrupt
                const uint16_t maxPacket = (uint16_t)(d[4] | (d[5] << 8)) & 0x07FF;
                if (xfer == 2 || xfer == 3) {
                    if (addr & 0x80) { out->inEndpoint = addr;  out->inMaxPacket = maxPacket;  out->inCables = 1; }
                    else             { out->outEndpoint = addr; out->outMaxPacket = maxPacket; out->outCables = 1; }
                    lastEndpoint = addr;
                }
            } else if (bType == kDescTypeCSEndpoint && bLength >= 4 && d[2] == kMSSubtypeGeneral && lastEndpoint) {
                uint8_t n = d[3];  // bNumEmbMIDIJack
                if (n == 0) n = 1;
                if (n > kMaxCables) n = kMaxCables;
                if (lastEndpoint & 0x80) out->inCables = n; else out->outCables = n;
            }
        }
        i += bLength;
    }
    if (!reachedNextInterface && i != length) return false;  // a partial record at the end
    if (found && assumeMIDIStreaming && !out->hasMIDIStreamingHeader) {
        out->hasMIDIStreamingHeader = true;
        out->headerAssumed = true;
    }
    return found;
}

// ============================================================================
// 2. USB-MIDI 1.0 event packet -> UMP
// ============================================================================

// Number of MIDI bytes carried by a USB-MIDI packet, indexed by Code Index Number (CIN).
// 0 means "reserved / ignore" (CIN 0 and 1 are reserved; all-zero padding has CIN 0).
inline uint8_t MIDIByteCountForCIN(uint8_t cin)
{
    static const uint8_t kLength[16] = { 0, 0, 2, 3, 3, 1, 2, 3, 3, 3, 3, 3, 2, 2, 3, 1 };
    return kLength[cin & 0x0F];
}

// Number of 32-bit words in a UMP message, indexed by message type (top 4 bits of word 0).
inline uint8_t UMPWordCount(uint32_t firstWord)
{
    static const uint8_t kWords[16] = { 1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4 };
    return kWords[(firstWord >> 28) & 0x0F];
}

// UMP SysEx7 (message type 3) status values.
enum : uint8_t { kSysExComplete = 0, kSysExStart = 1, kSysExContinue = 2, kSysExEnd = 3 };

inline uint32_t MakeUMPSystem(uint8_t group, uint8_t status, uint8_t d1, uint8_t d2)
{
    return (0x1u << 28) | ((uint32_t)(group & 0xF) << 24) | ((uint32_t)status << 16)
         | ((uint32_t)(d1 & 0x7F) << 8) | (uint32_t)(d2 & 0x7F);
}

inline uint32_t MakeUMPChannelVoice1(uint8_t group, uint8_t status, uint8_t d1, uint8_t d2)
{
    return (0x2u << 28) | ((uint32_t)(group & 0xF) << 24) | ((uint32_t)status << 16)
         | ((uint32_t)(d1 & 0x7F) << 8) | (uint32_t)(d2 & 0x7F);
}

// Converts a stream of USB-MIDI packets into UMP. Keeps SysEx state per cable, because
// a single SysEx message is spread across many USB packets.
//
// `emit` is any callable: void emit(uint8_t cable, const uint32_t* words, size_t count)
class USBMIDIToUMP {
public:
    void Reset() { for (auto& s : mSysEx) s = SysExState{}; }

    template <typename Emit>
    void ProcessPacket(const uint8_t packet[4], Emit&& emit)
    {
        const uint8_t cable = packet[0] >> 4;
        const uint8_t cin   = packet[0] & 0x0F;
        const uint8_t count = MIDIByteCountForCIN(cin);
        if (count == 0) return;  // padding or reserved
        const uint8_t* b = packet + 1;

        switch (cin) {
            case 0x4:  // SysEx start or continue: 3 bytes
            case 0x6:  // SysEx ends with following 2 bytes
            case 0x7:  // SysEx ends with following 3 bytes
                for (uint8_t i = 0; i < count; ++i) SysExByte(cable, b[i], emit);
                return;
            case 0x5:  // single-byte System Common, or SysEx ends with following single byte (F7)
            case 0xF:  // single byte (some devices send everything this way)
                if (b[0] >= 0xF8) { EmitSystem(cable, b[0], 0, 0, emit); return; }  // real-time
                if (b[0] == 0xF0 || b[0] == 0xF7 || (b[0] < 0x80 && mSysEx[cable].active)) {
                    SysExByte(cable, b[0], emit);
                    return;
                }
                if (b[0] == 0xF6) {  // Tune Request
                    AbortSysEx(cable, emit);
                    EmitSystem(cable, 0xF6, 0, 0, emit);
                }
                return;
            case 0x2:  // 2-byte System Common (MTC quarter frame F1, Song Select F3)
            case 0x3:  // 3-byte System Common (Song Position F2)
                if (b[0] >= 0xF1 && b[0] <= 0xF3) {
                    AbortSysEx(cable, emit);
                    EmitSystem(cable, b[0], b[1], count == 3 ? b[2] : 0, emit);
                }
                return;
            default:   // 0x8-0xE: channel voice messages
                if ((b[0] >> 4) < 0x8 || (b[0] >> 4) > 0xE) return;  // malformed status
                {
                    // Any status byte other than real-time ends an unfinished SysEx (MIDI 1.0).
                    AbortSysEx(cable, emit);
                    const uint32_t w = MakeUMPChannelVoice1(cable, b[0], b[1], count == 3 ? b[2] : 0);
                    emit(cable, &w, 1);
                }
                return;
        }
    }

    // Convenience: process a whole USB transfer (multiple of 4 bytes, zero-padded).
    template <typename Emit>
    void ProcessBuffer(const uint8_t* data, size_t length, Emit&& emit)
    {
        for (size_t i = 0; i + 4 <= length; i += 4) ProcessPacket(data + i, emit);
    }

private:
    struct SysExState {
        uint8_t buffer[6] = {};
        uint8_t count = 0;
        bool active = false;   // between F0 and F7
        bool emitted = false;  // a Start chunk has already been sent for this message
    };
    SysExState mSysEx[kMaxCables];

    template <typename Emit>
    void EmitSystem(uint8_t group, uint8_t status, uint8_t d1, uint8_t d2, Emit&& emit)
    {
        const uint32_t w = MakeUMPSystem(group, status, d1, d2);
        emit(group, &w, 1);
    }

    template <typename Emit>
    void EmitSysExChunk(uint8_t group, uint8_t status, Emit&& emit)
    {
        SysExState& s = mSysEx[group];
        uint8_t d[6] = {};
        for (uint8_t i = 0; i < s.count; ++i) d[i] = s.buffer[i] & 0x7F;
        const uint32_t words[2] = {
            (0x3u << 28) | ((uint32_t)(group & 0xF) << 24) | ((uint32_t)status << 20)
                | ((uint32_t)s.count << 16) | ((uint32_t)d[0] << 8) | d[1],
            ((uint32_t)d[2] << 24) | ((uint32_t)d[3] << 16) | ((uint32_t)d[4] << 8) | d[5],
        };
        emit(group, words, 2);
        s.count = 0;
    }

    // An interrupted SysEx (F0 or another status byte before F7) is closed with an End chunk if
    // a Start was already sent, so receivers never wait for an end that won't come; if nothing
    // was sent yet, the fragment is dropped.
    template <typename Emit>
    void AbortSysEx(uint8_t group, Emit&& emit)
    {
        SysExState& s = mSysEx[group];
        if (s.active && s.emitted) EmitSysExChunk(group, kSysExEnd, emit);
        s = SysExState{};
    }

    template <typename Emit>
    void SysExByte(uint8_t group, uint8_t byte, Emit&& emit)
    {
        SysExState& s = mSysEx[group];
        if (byte == 0xF0) {
            AbortSysEx(group, emit);
            mSysEx[group].active = true;
        } else if (byte == 0xF7) {
            if (s.active) EmitSysExChunk(group, s.emitted ? kSysExEnd : kSysExComplete, emit);
            s = SysExState{};
        } else if (byte < 0x80) {
            if (!s.active) return;  // stray data byte
            if (s.count == 6) {     // only flush a full chunk once we know more data follows
                EmitSysExChunk(group, s.emitted ? kSysExContinue : kSysExStart, emit);
                s.emitted = true;
            }
            s.buffer[s.count++] = byte;
        } else {
            AbortSysEx(group, emit);
        }
    }
};

// ============================================================================
// 3. UMP -> USB-MIDI 1.0 event packets
// ============================================================================

// `emit` is any callable: void emit(const uint8_t packet[4])
class UMPToUSBMIDI {
public:
    void Reset() { for (auto& s : mSysEx) s = Pending{}; }

    // Process a buffer of UMP words (may contain several messages), mapping UMP group N to
    // USB cable N. Messages for groups >= `cables`, and message types that have no MIDI 1.0
    // byte-stream equivalent (utility, MIDI 2.0 channel voice, flex data, ...), are skipped.
    template <typename Emit>
    void ProcessWords(const uint32_t* words, size_t count, uint8_t cables, Emit&& emit)
    {
        Walk(words, count, emit, [cables](uint32_t w0, uint8_t* cable) {
            *cable = (w0 >> 24) & 0xF;
            return *cable < cables;
        });
    }

    // Same, but every message goes to one fixed USB cable regardless of its UMP group.
    // Used when each MIDI destination corresponds to exactly one cable.
    template <typename Emit>
    void ProcessWordsOnCable(const uint32_t* words, size_t count, uint8_t fixedCable, Emit&& emit)
    {
        if (fixedCable >= kMaxCables) return;
        Walk(words, count, emit, [fixedCable](uint32_t, uint8_t* cable) {
            *cable = fixedCable;
            return true;
        });
    }

private:
    struct Pending { uint8_t bytes[3] = {}; uint8_t count = 0; bool active = false; };
    Pending mSysEx[kMaxCables];

    template <typename Emit, typename Route>
    void Walk(const uint32_t* words, size_t count, Emit&& emit, Route&& route)
    {
        size_t i = 0;
        while (i < count) {
            const uint32_t w0 = words[i];
            const uint8_t n = UMPWordCount(w0);
            if (i + n > count) return;  // truncated message
            const uint8_t type = (w0 >> 28) & 0xF;
            uint8_t cable = 0;
            if (route(w0, &cable)) {
                if (type == 0x1)      System(cable, w0, emit);
                else if (type == 0x2) ChannelVoice(cable, w0, emit);
                else if (type == 0x3) SysEx7(cable, w0, words[i + 1], emit);
            }
            i += n;
        }
    }

    template <typename Emit>
    static void Packet(uint8_t cable, uint8_t cin, uint8_t b0, uint8_t b1, uint8_t b2, Emit&& emit)
    {
        const uint8_t p[4] = { (uint8_t)((cable << 4) | (cin & 0xF)), b0, b1, b2 };
        emit(p);
    }

    template <typename Emit>
    static void System(uint8_t cable, uint32_t w, Emit&& emit)
    {
        const uint8_t s = (w >> 16) & 0xFF, d1 = (w >> 8) & 0x7F, d2 = w & 0x7F;
        switch (s) {
            case 0xF1: case 0xF3: Packet(cable, 0x2, s, d1, 0, emit); break;   // 2 bytes
            case 0xF2:            Packet(cable, 0x3, s, d1, d2, emit); break;  // 3 bytes
            case 0xF6:            Packet(cable, 0x5, s, 0, 0, emit); break;    // Tune Request
            default:
                if (s >= 0xF8) Packet(cable, 0xF, s, 0, 0, emit);              // real-time
                break;
        }
    }

    template <typename Emit>
    static void ChannelVoice(uint8_t cable, uint32_t w, Emit&& emit)
    {
        const uint8_t s = (w >> 16) & 0xFF, d1 = (w >> 8) & 0x7F, d2 = w & 0x7F;
        const uint8_t kind = s >> 4;
        if (kind < 0x8 || kind > 0xE) return;
        const bool twoBytes = (kind == 0xC || kind == 0xD);  // Program Change, Channel Pressure
        Packet(cable, kind, s, d1, twoBytes ? 0 : d2, emit);
    }

    template <typename Emit>
    void SysExPush(uint8_t cable, uint8_t byte, Emit&& emit)
    {
        Pending& p = mSysEx[cable];
        p.bytes[p.count++] = byte;
        if (byte == 0xF7) {           // end: CIN 5/6/7 for 1/2/3 bytes
            Packet(cable, (uint8_t)(0x4 + p.count), p.bytes[0],
                   p.count > 1 ? p.bytes[1] : 0, p.count > 2 ? p.bytes[2] : 0, emit);
            p = Pending{};
        } else if (p.count == 3) {    // start/continue: CIN 4
            Packet(cable, 0x4, p.bytes[0], p.bytes[1], p.bytes[2], emit);
            p.bytes[0] = p.bytes[1] = p.bytes[2] = 0;
            p.count = 0;
        }
    }

    // Out-of-order SysEx7 packets (Continue/End without a Start, or an unknown status) are
    // dropped rather than sent as stray data bytes. A new Start closes an unfinished message.
    template <typename Emit>
    void SysEx7(uint8_t cable, uint32_t w0, uint32_t w1, Emit&& emit)
    {
        const uint8_t status = (w0 >> 20) & 0xF;
        if (status > kSysExEnd) return;
        Pending& p = mSysEx[cable];
        const bool starts = status == kSysExComplete || status == kSysExStart;
        if (!starts && !p.active) return;
        if (starts && p.active) SysExPush(cable, 0xF7, emit);

        uint8_t n = (w0 >> 16) & 0xF;
        if (n > 6) n = 6;
        const uint8_t data[6] = {
            (uint8_t)((w0 >> 8) & 0x7F), (uint8_t)(w0 & 0x7F),
            (uint8_t)((w1 >> 24) & 0x7F), (uint8_t)((w1 >> 16) & 0x7F),
            (uint8_t)((w1 >> 8) & 0x7F), (uint8_t)(w1 & 0x7F),
        };
        if (starts) {
            SysExPush(cable, 0xF0, emit);
            mSysEx[cable].active = true;
        }
        for (uint8_t i = 0; i < n; ++i) SysExPush(cable, data[i], emit);
        if (status == kSysExComplete || status == kSysExEnd) SysExPush(cable, 0xF7, emit);  // resets state
    }
};

}  // namespace legacymidi
