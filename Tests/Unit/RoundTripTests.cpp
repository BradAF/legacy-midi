// Round trips: messages a keyboard could send, converted USB -> UMP -> USB, must come back
// byte for byte. Covers SysEx of every length from 0 to 40 data bytes on every cable.
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/LegacyMIDIProtocol.h"
#include "TestKit.h"

#include <vector>

using namespace legacymidi;

namespace {

using Bytes = std::vector<uint8_t>;

// Encodes a SysEx message (F0 ... F7) into USB-MIDI packets as the specification describes.
Bytes EncodeSysEx(const Bytes& message, uint8_t cable)
{
    Bytes usb;
    for (size_t i = 0; i < message.size(); i += 3) {
        const size_t left = message.size() - i;
        usb.push_back((uint8_t)((cable << 4) | (left <= 3 ? 0x4 + left : 0x4)));
        for (size_t k = 0; k < 3; ++k) usb.push_back(k < left ? message[i + k] : 0);
    }
    return usb;
}

Bytes RoundTrip(const Bytes& usb, uint8_t cables)
{
    std::vector<uint32_t> ump;
    USBMIDIToUMP toUMP;
    toUMP.ProcessBuffer(usb.data(), usb.size(), [&](uint8_t, const uint32_t* w, size_t n) { ump.insert(ump.end(), w, w + n); });
    Bytes back;
    UMPToUSBMIDI toUSB;
    toUSB.ProcessWords(ump.data(), ump.size(), cables, [&](const uint8_t p[4]) { back.insert(back.end(), p, p + 4); });
    return back;
}

}  // namespace

TEST(RoundTrip, SysExOfEveryLengthOnEveryCable)
{
    for (uint8_t cable = 0; cable < 16; ++cable) {
        for (size_t length = 0; length <= 40; ++length) {
            Bytes message = { 0xF0 };
            for (size_t i = 0; i < length; ++i) message.push_back((uint8_t)((i * 37 + cable) & 0x7F));
            message.push_back(0xF7);
            const Bytes usb = EncodeSysEx(message, cable);
            CHECK_EQ(RoundTrip(usb, 16), usb);
        }
    }
}

TEST(RoundTrip, EveryChannelVoiceMessageOnEveryChannel)
{
    for (uint8_t kind = 0x8; kind <= 0xE; ++kind) {
        for (uint8_t channel = 0; channel < 16; ++channel) {
            const bool twoBytes = kind == 0xC || kind == 0xD;
            const Bytes usb = { kind, (uint8_t)((kind << 4) | channel), 0x45, (uint8_t)(twoBytes ? 0 : 0x12) };
            CHECK_EQ(RoundTrip(usb, 1), usb);
        }
    }
}

TEST(RoundTrip, SystemMessages)
{
    const Bytes usb = { 0x02,0xF1,0x23,0x00, 0x03,0xF2,0x01,0x02, 0x02,0xF3,0x07,0x00, 0x05,0xF6,0x00,0x00,
                        0x0F,0xF8,0x00,0x00, 0x0F,0xFA,0x00,0x00, 0x0F,0xFB,0x00,0x00, 0x0F,0xFC,0x00,0x00,
                        0x0F,0xFE,0x00,0x00, 0x0F,0xFF,0x00,0x00 };
    CHECK_EQ(RoundTrip(usb, 1), usb);
}
