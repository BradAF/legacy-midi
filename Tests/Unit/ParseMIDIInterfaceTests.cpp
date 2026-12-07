// Unit tests for ParseMIDIInterface() and MIDIInterfaceInfo::usable().
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/LegacyMIDIProtocol.h"
#include "TestKit.h"

#include <vector>

using namespace legacymidi;

namespace {

using Bytes = std::vector<uint8_t>;

// Builders for descriptor records, so each test states only what matters to it.
Bytes Config(std::initializer_list<Bytes> records)
{
    Bytes out = { 0x09, 0x02, 0x00, 0x00, 0x01, 0x01, 0x00, 0xC0, 0x00 };
    for (const Bytes& r : records) out.insert(out.end(), r.begin(), r.end());
    out[2] = (uint8_t)(out.size() & 0xFF);
    out[3] = (uint8_t)(out.size() >> 8);
    return out;
}
Bytes Interface(uint8_t number, uint8_t alt = 0, uint8_t cls = 0xFF, uint8_t sub = 0x00, uint8_t proto = 0xFF)
{
    return { 0x09, 0x04, number, alt, 0x02, cls, sub, proto, 0x00 };
}
Bytes MSHeader() { return { 0x07, 0x24, 0x01, 0x00, 0x01, 0x24, 0x00 }; }
Bytes Endpoint(uint8_t address, uint8_t transfer = 0x02, uint16_t maxPacket = 64)
{
    return { 0x07, 0x05, address, transfer, (uint8_t)(maxPacket & 0xFF), (uint8_t)(maxPacket >> 8), 0x01 };
}
Bytes CSEndpoint(uint8_t cables) { return { 0x05, 0x25, 0x01, cables, 0x01 }; }

bool Parse(const Bytes& config, uint8_t iface, MIDIInterfaceInfo* info, bool quirk = false)
{
    return ParseMIDIInterface(config.data(), config.size(), iface, info, quirk);
}

}  // namespace

// MARK: Valid input

TEST(ParseMIDIInterface, ParsesTheDGX205)
{
    const Bytes dgx = { 0x09,0x02,0x36,0x00,0x01,0x01,0x00,0xc0,0x00, 0x09,0x04,0x00,0x00,0x02,0xff,0x00,0xff,0x00,
                        0x07,0x24,0x01,0x00,0x01,0x24,0x00, 0x06,0x24,0x02,0x02,0x01,0x00,
                        0x09,0x24,0x03,0x02,0x01,0x01,0x01,0x01,0x00,
                        0x07,0x05,0x01,0x02,0x40,0x00,0x01, 0x07,0x05,0x82,0x02,0x40,0x00,0x01 };
    MIDIInterfaceInfo info;
    CHECK(Parse(dgx, 0, &info));
    CHECK(info.hasMIDIStreamingHeader);
    CHECK(!info.headerAssumed);
    CHECK_EQ(info.inEndpoint, (uint8_t)0x82);
    CHECK_EQ(info.outEndpoint, (uint8_t)0x01);
    CHECK_EQ(info.inMaxPacket, (uint16_t)64);
    CHECK_EQ(info.outMaxPacket, (uint16_t)64);
    CHECK_EQ(info.inCables, (uint8_t)1);
    CHECK_EQ(info.outCables, (uint8_t)1);
    CHECK(info.usable());
}

TEST(ParseMIDIInterface, ReadsDeclaredCableCounts)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x01), CSEndpoint(3), Endpoint(0x81), CSEndpoint(5) }), 0, &info));
    CHECK_EQ(info.outCables, (uint8_t)3);
    CHECK_EQ(info.inCables, (uint8_t)5);
}

TEST(ParseMIDIInterface, AcceptsInterruptEndpoints)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x81, 0x03, 8) }), 0, &info));
    CHECK_EQ(info.inEndpoint, (uint8_t)0x81);
    CHECK_EQ(info.inMaxPacket, (uint16_t)8);
    CHECK(info.usable());
}

TEST(ParseMIDIInterface, FindsTheRequestedInterfaceAmongSeveral)
{
    const Bytes cfg = Config({ Interface(0, 0, 0x01, 0x01, 0x00), Endpoint(0x83),
                               Interface(1), MSHeader(), Endpoint(0x02), Endpoint(0x84) });
    MIDIInterfaceInfo info;
    CHECK(Parse(cfg, 1, &info));
    CHECK_EQ(info.inEndpoint, (uint8_t)0x84);   // not 0x83, which belongs to interface 0
    CHECK_EQ(info.outEndpoint, (uint8_t)0x02);
}

TEST(ParseMIDIInterface, StopsAtTheNextInterface)
{
    const Bytes cfg = Config({ Interface(0), MSHeader(), Endpoint(0x82), Interface(1), Endpoint(0x01) });
    MIDIInterfaceInfo info;
    CHECK(Parse(cfg, 0, &info));
    CHECK_EQ(info.outEndpoint, (uint8_t)0);  // interface 1's endpoint isn't counted
}

TEST(ParseMIDIInterface, MasksHighBandwidthBitsOfMaxPacket)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82, 0x02, 0x1840) }), 0, &info));
    CHECK_EQ(info.inMaxPacket, (uint16_t)0x040);
}

TEST(ParseMIDIInterface, QuirkSuppliesAMissingHeader)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), Endpoint(0x82) }), 0, &info, true));
    CHECK(info.hasMIDIStreamingHeader);
    CHECK(info.headerAssumed);
    CHECK(info.usable());
}

TEST(ParseMIDIInterface, QuirkNeverMarksARealHeaderAsAssumed)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82) }), 0, &info, true));
    CHECK(!info.headerAssumed);
}

// MARK: Invalid input: must return false or an unusable result, never crash or read out of bounds

TEST(ParseMIDIInterface, RejectsNullPointers)
{
    const Bytes cfg = Config({ Interface(0), MSHeader(), Endpoint(0x82) });
    MIDIInterfaceInfo info;
    CHECK(!ParseMIDIInterface(nullptr, cfg.size(), 0, &info));
    CHECK(!ParseMIDIInterface(cfg.data(), cfg.size(), 0, nullptr));
}

TEST(ParseMIDIInterface, RejectsTooShortData)
{
    const Bytes cfg = Config({ Interface(0), MSHeader(), Endpoint(0x82) });
    MIDIInterfaceInfo info;
    for (size_t length = 0; length < 9; ++length) CHECK(!ParseMIDIInterface(cfg.data(), length, 0, &info));
}

TEST(ParseMIDIInterface, RejectsEveryTruncationOfAValidDescriptor)
{
    const Bytes cfg = Config({ Interface(0), MSHeader(), Endpoint(0x01), Endpoint(0x82) });
    // Cutting anywhere inside a record must be detected (never parse past the end).
    for (size_t length = 9; length < cfg.size(); ++length) {
        MIDIInterfaceInfo info;
        const bool parsed = ParseMIDIInterface(cfg.data(), length, 0, &info);
        const bool cutBetweenRecords = length == 18 || length == 25 || length == 32;
        if (!cutBetweenRecords) CHECK(!parsed);
    }
}

TEST(ParseMIDIInterface, RejectsZeroAndOneByteRecordLengths)
{
    MIDIInterfaceInfo info;
    Bytes zero = Config({ Interface(0) });
    zero.insert(zero.end(), { 0x00, 0x05 });  // bLength 0 would loop forever if not caught
    CHECK(!Parse(zero, 0, &info));
    Bytes one = Config({ Interface(0) });
    one.insert(one.end(), { 0x01, 0x05 });
    CHECK(!Parse(one, 0, &info));
}

TEST(ParseMIDIInterface, RejectsARecordLongerThanTheData)
{
    Bytes cfg = Config({ Interface(0), MSHeader() });
    cfg.insert(cfg.end(), { 0xFF, 0x05, 0x82 });
    MIDIInterfaceInfo info;
    CHECK(!Parse(cfg, 0, &info));
}

TEST(ParseMIDIInterface, ReturnsFalseForAMissingInterface)
{
    MIDIInterfaceInfo info;
    CHECK(!Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82) }), 3, &info));
}

TEST(ParseMIDIInterface, IgnoresAlternateSettings)
{
    MIDIInterfaceInfo info;
    CHECK(!Parse(Config({ Interface(0, 1), MSHeader(), Endpoint(0x82) }), 0, &info));
}

TEST(ParseMIDIInterface, NoHeaderMeansUnusable)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), Endpoint(0x01), Endpoint(0x82) }), 0, &info));
    CHECK(!info.usable());
}

TEST(ParseMIDIInterface, NoInEndpointMeansUnusable)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x01) }), 0, &info));
    CHECK(!info.usable());
}

TEST(ParseMIDIInterface, IgnoresControlAndIsochronousEndpoints)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x81, 0x00), Endpoint(0x82, 0x01) }), 0, &info));
    CHECK_EQ(info.inEndpoint, (uint8_t)0);
    CHECK(!info.usable());
}

TEST(ParseMIDIInterface, TinyMaxPacketMeansUnusable)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82, 0x02, 3) }), 0, &info));
    CHECK(!info.usable());  // a USB-MIDI packet is 4 bytes
}

TEST(ParseMIDIInterface, ClampsCableCounts)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82), CSEndpoint(0) }), 0, &info));
    CHECK_EQ(info.inCables, (uint8_t)1);   // 0 cables is meaningless: treated as 1
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82), CSEndpoint(200) }), 0, &info));
    CHECK_EQ(info.inCables, (uint8_t)16);  // the USB-MIDI maximum
}

TEST(ParseMIDIInterface, IgnoresClassEndpointRecordWithoutAnEndpoint)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), CSEndpoint(9), Endpoint(0x82) }), 0, &info));
    CHECK_EQ(info.inCables, (uint8_t)1);
}

TEST(ParseMIDIInterface, ResetsTheOutputOnEachCall)
{
    MIDIInterfaceInfo info;
    CHECK(Parse(Config({ Interface(0), MSHeader(), Endpoint(0x82) }), 0, &info));
    CHECK(!Parse(Config({ Interface(1), MSHeader(), Endpoint(0x82) }), 0, &info));
    CHECK_EQ(info.inEndpoint, (uint8_t)0);  // no stale values from the previous call
}
