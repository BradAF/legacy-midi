// Unit tests for MIDIByteCountForCIN(), MakeUMPSystem(), MakeUMPChannelVoice1() and
// USBMIDIToUMP (keyboard -> Mac).
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/LegacyMIDIProtocol.h"
#include "TestKit.h"

#include <vector>

using namespace legacymidi;

namespace {

using Words = std::vector<uint32_t>;

struct Output {
    Words words;
    std::vector<uint8_t> groups;
};

Output Convert(std::initializer_list<uint8_t> bytes, USBMIDIToUMP* converter = nullptr)
{
    USBMIDIToUMP local;
    USBMIDIToUMP& conv = converter ? *converter : local;
    const std::vector<uint8_t> data(bytes);
    Output out;
    conv.ProcessBuffer(data.data(), data.size(), [&](uint8_t group, const uint32_t* w, size_t n) {
        out.words.insert(out.words.end(), w, w + n);
        for (size_t i = 0; i < n; ++i) out.groups.push_back(group);
    });
    return out;
}

}  // namespace

// MARK: Helpers

TEST(MIDIByteCountForCIN, MatchesTheUSBMIDISpecification)
{
    const uint8_t expected[16] = { 0, 0, 2, 3, 3, 1, 2, 3, 3, 3, 3, 3, 2, 2, 3, 1 };
    for (uint8_t cin = 0; cin < 16; ++cin) CHECK_EQ(MIDIByteCountForCIN(cin), expected[cin]);
}

TEST(MIDIByteCountForCIN, IgnoresTheCableNibble)
{
    CHECK_EQ(MIDIByteCountForCIN(0x39), (uint8_t)3);  // cable 3, CIN 9
}

TEST(MakeUMP, BuildsSystemAndChannelVoiceWords)
{
    CHECK_EQ(MakeUMPSystem(0, 0xF2, 0x01, 0x02), 0x10F20102u);
    CHECK_EQ(MakeUMPChannelVoice1(3, 0x90, 0x3C, 0x64), 0x23903C64u);
}

TEST(MakeUMP, MasksOutOfRangeFields)
{
    CHECK_EQ(MakeUMPSystem(0x1F, 0xF8, 0xFF, 0xFF), 0x1FF87F7Fu);       // group 4 bits, data 7 bits
    CHECK_EQ(MakeUMPChannelVoice1(0x12, 0x90, 0x80, 0x80), 0x22900000u);
}

// MARK: Valid input

TEST(USBMIDIToUMP, ConvertsEveryChannelVoiceMessage)
{
    const Output out = Convert({
        0x08, 0x80, 0x3C, 0x40,   // Note Off
        0x09, 0x90, 0x3C, 0x64,   // Note On
        0x0A, 0xA0, 0x3C, 0x10,   // Poly Pressure
        0x0B, 0xB0, 0x40, 0x7F,   // Control Change
        0x0C, 0xC0, 0x05, 0x00,   // Program Change (2 bytes)
        0x0D, 0xD0, 0x30, 0x00,   // Channel Pressure (2 bytes)
        0x0E, 0xE0, 0x00, 0x40,   // Pitch Bend
    });
    CHECK_EQ(out.words, (Words{ 0x20803C40, 0x20903C64, 0x20A03C10, 0x20B0407F, 0x20C00500, 0x20D03000, 0x20E00040 }));
}

TEST(USBMIDIToUMP, ConvertsSystemMessages)
{
    const Output out = Convert({
        0x0F, 0xF8, 0x00, 0x00,   // Timing Clock (CIN F, single byte)
        0x05, 0xFE, 0x00, 0x00,   // Active Sensing sent as CIN 5
        0x02, 0xF1, 0x23, 0x00,   // MTC Quarter Frame
        0x03, 0xF2, 0x01, 0x02,   // Song Position
        0x02, 0xF3, 0x07, 0x00,   // Song Select
        0x05, 0xF6, 0x00, 0x00,   // Tune Request
    });
    CHECK_EQ(out.words, (Words{ 0x10F80000, 0x10FE0000, 0x10F12300, 0x10F20102, 0x10F30700, 0x10F60000 }));
}

TEST(USBMIDIToUMP, UsesTheCableAsTheGroup)
{
    const Output out = Convert({ 0x29, 0x90, 0x3C, 0x64, 0xF9, 0x91, 0x3D, 0x64 });
    CHECK_EQ(out.words, (Words{ 0x22903C64, 0x2F913D64 }));
    CHECK_EQ(out.groups, (std::vector<uint8_t>{ 2, 15 }));
}

TEST(USBMIDIToUMP, SysExShortMessageIsComplete)
{
    const Output out = Convert({ 0x07, 0xF0, 0x7E, 0xF7 });  // F0 7E F7
    CHECK_EQ(out.words, (Words{ 0x30017E00, 0x00000000 }));
}

TEST(USBMIDIToUMP, SysExOfExactlySixBytesIsOneCompletePacket)
{
    const Output out = Convert({ 0x04, 0xF0, 1, 2, 0x04, 3, 4, 5, 0x06, 6, 0xF7, 0 });
    CHECK_EQ(out.words, (Words{ 0x30060102, 0x03040506 }));
}

TEST(USBMIDIToUMP, SysExSevenBytesIsStartThenEnd)
{
    const Output out = Convert({ 0x04, 0xF0, 1, 2, 0x04, 3, 4, 5, 0x04, 6, 7, 0xF7 });
    CHECK_EQ(out.words, (Words{ 0x30160102, 0x03040506, 0x30310700, 0x00000000 }));
}

TEST(USBMIDIToUMP, RealTimeDuringSysExDoesNotInterruptIt)
{
    const Output out = Convert({ 0x04, 0xF0, 1, 2, 0x0F, 0xF8, 0, 0, 0x06, 3, 0xF7, 0 });
    CHECK_EQ(out.words, (Words{ 0x10F80000, 0x30030102, 0x03000000 }));
}

TEST(USBMIDIToUMP, SysExStateIsSeparatePerCable)
{
    const Output out = Convert({ 0x04, 0xF0, 1, 2, 0x14, 0xF0, 9, 9, 0x06, 3, 0xF7, 0, 0x15, 0xF7, 0, 0 });
    CHECK_EQ(out.words, (Words{ 0x30030102, 0x03000000, 0x31020909, 0x00000000 }));
}

TEST(USBMIDIToUMP, ResetClearsSysExState)
{
    USBMIDIToUMP conv;
    Convert({ 0x04, 0xF0, 1, 2 }, &conv);
    conv.Reset();
    CHECK(Convert({ 0x05, 0xF7, 0, 0 }, &conv).words.empty());  // the old message is forgotten
}

// MARK: Invalid input: must be ignored or closed safely, never crash

TEST(USBMIDIToUMP, IgnoresPaddingAndReservedCodes)
{
    CHECK(Convert({ 0, 0, 0, 0, 0x01, 0x90, 0x3C, 0x64, 0x00, 0x90, 0x3C, 0x64 }).words.empty());
}

TEST(USBMIDIToUMP, IgnoresChannelPacketsWithoutAStatusByte)
{
    CHECK(Convert({ 0x09, 0x3C, 0x64, 0x00, 0x0B, 0xF8, 0x00, 0x00 }).words.empty());  // data byte, system byte
}

TEST(USBMIDIToUMP, IgnoresSystemCommonPacketsWithTheWrongStatus)
{
    CHECK(Convert({ 0x02, 0x90, 0x3C, 0x00, 0x03, 0xF0, 0x01, 0x02, 0x05, 0x90, 0, 0 }).words.empty());
}

TEST(USBMIDIToUMP, MasksDataBytesWithTheHighBitSet)
{
    CHECK_EQ(Convert({ 0x09, 0x90, 0xBC, 0xE4 }).words, (Words{ 0x20903C64 }));
}

TEST(USBMIDIToUMP, IgnoresStrayDataAndEndWithoutStart)
{
    CHECK(Convert({ 0x04, 1, 2, 3, 0x05, 0xF7, 0, 0, 0x06, 4, 0xF7, 0 }).words.empty());
}

TEST(USBMIDIToUMP, DropsAnInterruptedSysExThatHasNotStartedSending)
{
    // F0 1 2, then a Note On: the fragment is discarded and the note gets through.
    CHECK_EQ(Convert({ 0x04, 0xF0, 1, 2, 0x09, 0x90, 0x3C, 0x64 }).words, (Words{ 0x20903C64 }));
}

TEST(USBMIDIToUMP, ClosesAnInterruptedSysExThatHasStartedSending)
{
    // Seven data bytes send a Start; the Note On interrupts, so an End must follow.
    const Output out = Convert({ 0x04, 0xF0, 1, 2, 0x04, 3, 4, 5, 0x04, 6, 7, 8, 0x09, 0x90, 0x3C, 0x64 });
    CHECK_EQ(out.words, (Words{ 0x30160102, 0x03040506, 0x30320708, 0x00000000, 0x20903C64 }));
}

TEST(USBMIDIToUMP, ANewSysExClosesAnUnfinishedOne)
{
    const Output out = Convert({ 0x04, 0xF0, 1, 2, 0x04, 3, 4, 5, 0x04, 6, 7, 0xF0, 0x06, 9, 0xF7, 0 });
    CHECK_EQ(out.words, (Words{ 0x30160102, 0x03040506, 0x30310700, 0x00000000, 0x30010900, 0x00000000 }));
}

TEST(USBMIDIToUMP, IgnoresATrailingPartialPacket)
{
    CHECK_EQ(Convert({ 0x09, 0x90, 0x3C, 0x64, 0x09, 0x90, 0x3E }).words, (Words{ 0x20903C64 }));
}

TEST(USBMIDIToUMP, AcceptsAnEmptyBuffer)
{
    USBMIDIToUMP conv;
    int calls = 0;
    conv.ProcessBuffer(nullptr, 0, [&](uint8_t, const uint32_t*, size_t) { ++calls; });
    CHECK_EQ(calls, 0);
}
