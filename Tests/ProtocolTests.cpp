// Unit tests for Shared/LegacyMIDIProtocol.h.
// These run on an ordinary Mac with no driver installed:
//     make -C Tests
// The descriptor and packet bytes below were captured from a real Yamaha DGX-205
// (see docs/BUILD-JOURNAL.md, sections 5 and 6).
//
// SPDX-License-Identifier: MIT

#include "../Shared/LegacyMIDIProtocol.h"

#include <cstdio>
#include <cstring>
#include <vector>

using namespace legacymidi;

static int gFailures = 0;
#define CHECK(cond) do { if (!(cond)) { std::printf("  FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond); ++gFailures; } } while (0)

struct UMPCapture {
    std::vector<uint32_t> words;
    void operator()(uint8_t, const uint32_t* w, size_t n) { words.insert(words.end(), w, w + n); }
};
struct PacketCapture {
    std::vector<uint8_t> bytes;
    void operator()(const uint8_t p[4]) { bytes.insert(bytes.end(), p, p + 4); }
};

// Raw configuration descriptor read from the DGX-205 (product ID 0x1031).
static const uint8_t kDGX205Config[] = {
    0x09,0x02,0x36,0x00,0x01,0x01,0x00,0xc0,0x00, 0x09,0x04,0x00,0x00,0x02,0xff,0x00,0xff,0x00,
    0x07,0x24,0x01,0x00,0x01,0x24,0x00, 0x06,0x24,0x02,0x02,0x01,0x00, 0x09,0x24,0x03,0x02,0x01,0x01,0x01,0x01,0x00,
    0x07,0x05,0x01,0x02,0x40,0x00,0x01, 0x07,0x05,0x82,0x02,0x40,0x00,0x01,
};

static void TestDescriptorDGX205()
{
    std::printf("descriptor: DGX-205\n");
    MIDIInterfaceInfo info;
    CHECK(ParseMIDIInterface(kDGX205Config, sizeof kDGX205Config, 0, &info));
    CHECK(info.hasMIDIStreamingHeader);
    CHECK(info.inEndpoint == 0x82);
    CHECK(info.outEndpoint == 0x01);
    CHECK(info.inMaxPacket == 64);
    CHECK(info.outMaxPacket == 64);
    CHECK(info.inCables == 1);   // no 0x25 descriptors -> assume one cable
    CHECK(info.outCables == 1);
    CHECK(info.usable());
    CHECK(!ParseMIDIInterface(kDGX205Config, sizeof kDGX205Config, 1, &info));  // no interface 1
}

static void TestDescriptorRejectsNonMIDI()
{
    std::printf("descriptor: vendor interface without MIDI header is rejected\n");
    const uint8_t cfg[] = {
        0x09,0x02,0x20,0x00,0x01,0x01,0x00,0xc0,0x00, 0x09,0x04,0x00,0x00,0x02,0xff,0x00,0xff,0x00,
        0x07,0x05,0x01,0x02,0x40,0x00,0x01, 0x07,0x05,0x82,0x02,0x40,0x00,0x01,
    };
    MIDIInterfaceInfo info;
    CHECK(ParseMIDIInterface(cfg, sizeof cfg, 0, &info));
    CHECK(!info.usable());
    const uint8_t truncated[] = { 0x09,0x02,0x20,0x00,0x01,0x01,0x00,0xc0,0x00, 0x09,0x04,0x00 };
    CHECK(!ParseMIDIInterface(truncated, sizeof truncated, 0, &info));
}

static void TestCapturedIdleTraffic()
{
    std::printf("usb->ump: captured idle traffic (zero padding, F8 clock, FE active sensing)\n");
    uint8_t transfer[64] = {};  // first transfer seen from the device: all padding
    UMPCapture out; USBMIDIToUMP conv;
    conv.ProcessBuffer(transfer, sizeof transfer, out);
    CHECK(out.words.empty());
    transfer[0] = 0x0f; transfer[1] = 0xf8;  // 0f f8 00 00 + 60 bytes of padding
    conv.ProcessBuffer(transfer, sizeof transfer, out);
    transfer[1] = 0xfe;
    conv.ProcessBuffer(transfer, sizeof transfer, out);
    CHECK(out.words.size() == 2);
    CHECK(out.words[0] == 0x10F80000u);
    CHECK(out.words[1] == 0x10FE0000u);
}

static void TestChannelVoice()
{
    std::printf("usb->ump: note on/off, program change, pitch bend\n");
    const uint8_t pkts[] = {
        0x09, 0x90, 0x3C, 0x64,   // Note On  ch1, middle C, velocity 100
        0x08, 0x80, 0x3C, 0x40,   // Note Off ch1
        0x0C, 0xC2, 0x05, 0x00,   // Program Change ch3 -> 5
        0x0E, 0xE0, 0x00, 0x40,   // Pitch Bend center
    };
    UMPCapture out; USBMIDIToUMP conv;
    conv.ProcessBuffer(pkts, sizeof pkts, out);
    CHECK(out.words.size() == 4);
    CHECK(out.words[0] == 0x20903C64u);
    CHECK(out.words[1] == 0x20803C40u);
    CHECK(out.words[2] == 0x20C20500u);
    CHECK(out.words[3] == 0x20E00040u);
}

static void TestSysExRoundTrip(size_t dataLength)
{
    std::printf("round trip: SysEx with %zu data bytes\n", dataLength);
    std::vector<uint8_t> msg = { 0xF0 };
    for (size_t i = 0; i < dataLength; ++i) msg.push_back((uint8_t)(i * 7 & 0x7F));
    msg.push_back(0xF7);

    // Encode to USB-MIDI packets the way the spec says a device would.
    std::vector<uint8_t> usb;
    for (size_t i = 0; i < msg.size(); i += 3) {
        const size_t left = msg.size() - i;
        uint8_t cin = 0x4;
        if (left <= 3) cin = (uint8_t)(0x4 + left);  // 5, 6, 7 end packets
        usb.push_back(cin);
        for (size_t k = 0; k < 3; ++k) usb.push_back(k < left ? msg[i + k] : 0);
    }

    UMPCapture ump; USBMIDIToUMP toUMP;
    toUMP.ProcessBuffer(usb.data(), usb.size(), ump);
    CHECK(!ump.words.empty() && ump.words.size() % 2 == 0);
    // First chunk must be Complete (fits in one) or Start.
    const uint8_t firstStatus = (ump.words[0] >> 20) & 0xF;
    CHECK(firstStatus == (dataLength <= 6 ? kSysExComplete : kSysExStart));

    PacketCapture back; UMPToUSBMIDI toUSB;
    toUSB.ProcessWords(ump.words.data(), ump.words.size(), 1, back);
    CHECK(back.bytes == usb);
}

static void TestUMPToUSB()
{
    std::printf("ump->usb: channel voice, system, skipped types, groups\n");
    const uint32_t words[] = {
        0x20913C64u,                     // Note On ch2
        0x20D13000u,                     // Channel Pressure ch2 (2-byte message)
        0x10F20102u,                     // Song Position
        0x10F80000u,                     // Clock
        0x00000000u,                     // Utility NOOP: skipped
        0x40903C00u, 0xFFFF0000u,        // MIDI 2.0 Note On (2 words): skipped
        0x21903C64u,                     // group 1: skipped because device has 1 cable
    };
    PacketCapture out; UMPToUSBMIDI conv;
    conv.ProcessWords(words, sizeof words / sizeof words[0], 1, out);
    const std::vector<uint8_t> expect = {
        0x09, 0x91, 0x3C, 0x64,
        0x0D, 0xD1, 0x30, 0x00,
        0x03, 0xF2, 0x01, 0x02,
        0x0F, 0xF8, 0x00, 0x00,
    };
    CHECK(out.bytes == expect);

    std::printf("ump->usb: fixed cable ignores the UMP group\n");
    const uint32_t onGroup5[] = { 0x25903C64u };
    PacketCapture fixed; UMPToUSBMIDI conv2;
    conv2.ProcessWordsOnCable(onGroup5, 1, 2, fixed);
    const std::vector<uint8_t> expectCable2 = { 0x29, 0x90, 0x3C, 0x64 };
    CHECK(fixed.bytes == expectCable2);
}

int main()
{
    TestDescriptorDGX205();
    TestDescriptorRejectsNonMIDI();
    TestCapturedIdleTraffic();
    TestChannelVoice();
    for (size_t n : { 0, 1, 3, 5, 6, 7, 12, 13, 100 }) TestSysExRoundTrip(n);
    TestUMPToUSB();
    if (gFailures) { std::printf("\n%d check(s) FAILED\n", gFailures); return 1; }
    std::printf("\nall tests passed\n");
    return 0;
}
