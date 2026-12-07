// Unit tests for UMPWordCount() and UMPToUSBMIDI (Mac -> keyboard).
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/LegacyMIDIProtocol.h"
#include "TestKit.h"

#include <vector>

using namespace legacymidi;

namespace {

using Bytes = std::vector<uint8_t>;

Bytes Convert(std::initializer_list<uint32_t> words, uint8_t cables = 1, UMPToUSBMIDI* converter = nullptr)
{
    UMPToUSBMIDI local;
    UMPToUSBMIDI& conv = converter ? *converter : local;
    const std::vector<uint32_t> w(words);
    Bytes out;
    conv.ProcessWords(w.data(), w.size(), cables, [&](const uint8_t p[4]) { out.insert(out.end(), p, p + 4); });
    return out;
}

Bytes ConvertOnCable(std::initializer_list<uint32_t> words, uint8_t cable)
{
    UMPToUSBMIDI conv;
    const std::vector<uint32_t> w(words);
    Bytes out;
    conv.ProcessWordsOnCable(w.data(), w.size(), cable, [&](const uint8_t p[4]) { out.insert(out.end(), p, p + 4); });
    return out;
}

}  // namespace

// MARK: Helpers

TEST(UMPWordCount, MatchesTheUMPSpecification)
{
    const uint8_t expected[16] = { 1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4 };
    for (uint32_t type = 0; type < 16; ++type) CHECK_EQ(UMPWordCount(type << 28), expected[type]);
}

// MARK: Valid input

TEST(UMPToUSBMIDI, ConvertsEveryChannelVoiceMessage)
{
    CHECK_EQ(Convert({ 0x20803C40, 0x20903C64, 0x20A03C10, 0x20B0407F, 0x20C00500, 0x20D03000, 0x20E00040 }),
             (Bytes{ 0x08,0x80,0x3C,0x40, 0x09,0x90,0x3C,0x64, 0x0A,0xA0,0x3C,0x10, 0x0B,0xB0,0x40,0x7F,
                     0x0C,0xC0,0x05,0x00, 0x0D,0xD0,0x30,0x00, 0x0E,0xE0,0x00,0x40 }));
}

TEST(UMPToUSBMIDI, ConvertsSystemMessages)
{
    CHECK_EQ(Convert({ 0x10F12300, 0x10F20102, 0x10F30700, 0x10F60000, 0x10F80000, 0x10FE0000 }),
             (Bytes{ 0x02,0xF1,0x23,0x00, 0x03,0xF2,0x01,0x02, 0x02,0xF3,0x07,0x00,
                     0x05,0xF6,0x00,0x00, 0x0F,0xF8,0x00,0x00, 0x0F,0xFE,0x00,0x00 }));
}

TEST(UMPToUSBMIDI, MapsGroupsToCables)
{
    CHECK_EQ(Convert({ 0x22903C64 }, 4), (Bytes{ 0x29, 0x90, 0x3C, 0x64 }));
}

TEST(UMPToUSBMIDI, FixedCableIgnoresTheGroup)
{
    CHECK_EQ(ConvertOnCable({ 0x25903C64 }, 2), (Bytes{ 0x29, 0x90, 0x3C, 0x64 }));
}

TEST(UMPToUSBMIDI, SysExCompleteInOnePacket)
{
    CHECK_EQ(Convert({ 0x30027E7F, 0x00000000 }), (Bytes{ 0x04, 0xF0, 0x7E, 0x7F, 0x05, 0xF7, 0x00, 0x00 }));
}

TEST(UMPToUSBMIDI, SysExEmptyMessage)
{
    CHECK_EQ(Convert({ 0x30000000, 0x00000000 }), (Bytes{ 0x06, 0xF0, 0xF7, 0x00 }));
}

TEST(UMPToUSBMIDI, SysExStartContinueEnd)
{
    CHECK_EQ(Convert({ 0x30160102, 0x03040506, 0x30260708, 0x090A0B0C, 0x30310D00, 0x00000000 }),
             (Bytes{ 0x04,0xF0,0x01,0x02, 0x04,0x03,0x04,0x05, 0x04,0x06,0x07,0x08,
                     0x04,0x09,0x0A,0x0B, 0x07,0x0C,0x0D,0xF7 }));
}

TEST(UMPToUSBMIDI, SysExStateSurvivesAcrossCalls)
{
    UMPToUSBMIDI conv;
    Bytes out = Convert({ 0x30160102, 0x03040506 }, 1, &conv);
    const Bytes rest = Convert({ 0x30310700, 0x00000000 }, 1, &conv);
    out.insert(out.end(), rest.begin(), rest.end());
    CHECK_EQ(out, (Bytes{ 0x04,0xF0,0x01,0x02, 0x04,0x03,0x04,0x05, 0x07,0x06,0x07,0xF7 }));
}

// MARK: Invalid input: must be dropped, never sent to the keyboard as stray bytes

TEST(UMPToUSBMIDI, SkipsTypesWithoutAMIDI1Equivalent)
{
    CHECK(Convert({ 0x00000000, 0x40903C00, 0xFFFF0000, 0x50000000, 0, 0, 0, 0xD0000000, 0, 0, 0 }).empty());
}

TEST(UMPToUSBMIDI, SkipsGroupsTheDeviceDoesNotHave)
{
    CHECK(Convert({ 0x21903C64 }, 1).empty());
    CHECK(Convert({ 0x20903C64 }, 0).empty());
}

TEST(UMPToUSBMIDI, RejectsAnInvalidFixedCable)
{
    CHECK(ConvertOnCable({ 0x20903C64 }, 16).empty());
}

TEST(UMPToUSBMIDI, SkipsChannelWordsWithoutAStatusByte)
{
    CHECK(Convert({ 0x20003C64, 0x20F83C64 }).empty());
}

TEST(UMPToUSBMIDI, SkipsSystemStatusesThatAreNotSystemMessages)
{
    CHECK(Convert({ 0x10F00000, 0x10F40000, 0x10F50000, 0x10F70000, 0x10900000 }).empty());
}

TEST(UMPToUSBMIDI, MasksDataBytesWithTheHighBitSet)
{
    CHECK_EQ(Convert({ 0x2090FFFF }), (Bytes{ 0x09, 0x90, 0x7F, 0x7F }));
}

TEST(UMPToUSBMIDI, StopsAtATruncatedMultiWordMessage)
{
    // A note, then a SysEx7 packet missing its second word.
    CHECK_EQ(Convert({ 0x20903C64, 0x30027E7F }), (Bytes{ 0x09, 0x90, 0x3C, 0x64 }));
}

TEST(UMPToUSBMIDI, DropsSysExContinueOrEndWithoutAStart)
{
    CHECK(Convert({ 0x30260708, 0x090A0B0C, 0x30310D00, 0x00000000 }).empty());
}

TEST(UMPToUSBMIDI, DropsSysExWithAnUnknownStatus)
{
    CHECK(Convert({ 0x30427E7F, 0x00000000, 0x30F27E7F, 0x00000000 }).empty());
}

TEST(UMPToUSBMIDI, ClampsAnOversizedSysExByteCount)
{
    // Count 15 claims more bytes than a packet holds: only 6 are sent.
    CHECK_EQ(Convert({ 0x300F0102, 0x03040506 }),
             (Bytes{ 0x04,0xF0,0x01,0x02, 0x04,0x03,0x04,0x05, 0x06,0x06,0xF7,0x00 }));
}

TEST(UMPToUSBMIDI, ANewSysExClosesAnUnfinishedOne)
{
    // A Start that never ends, then a Complete: the first message gets its F7 before the second begins.
    CHECK_EQ(Convert({ 0x30120102, 0x00000000, 0x30010900, 0x00000000 }),
             (Bytes{ 0x04,0xF0,0x01,0x02, 0x05,0xF7,0x00,0x00, 0x07,0xF0,0x09,0xF7 }));
}

TEST(UMPToUSBMIDI, MasksSysExDataBytes)
{
    CHECK_EQ(Convert({ 0x3002FFFF, 0x00000000 }), (Bytes{ 0x04, 0xF0, 0x7F, 0x7F, 0x05, 0xF7, 0x00, 0x00 }));
}

TEST(UMPToUSBMIDI, AcceptsAnEmptyBuffer)
{
    UMPToUSBMIDI conv;
    int calls = 0;
    conv.ProcessWords(nullptr, 0, 1, [&](const uint8_t*) { ++calls; });
    CHECK_EQ(calls, 0);
}
