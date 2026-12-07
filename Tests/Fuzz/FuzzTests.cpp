// Fuzz tests: large amounts of random and corrupted input for every function that handles data
// from outside the driver (the USB device, or apps via MIDIServer). They run under
// AddressSanitizer and UndefinedBehaviorSanitizer, so any out-of-bounds access or undefined
// behaviour fails the run, and they check that every output is well formed.
//
// The random generator is seeded, so every run is identical and a failure is reproducible.
// Set FUZZ_ITERATIONS to run longer (default 20000 per test).
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/LegacyMIDIProtocol.h"
#include "../../Shared/YamahaModels.h"
#include "../Unit/TestKit.h"

#include <cstdlib>
#include <cstring>
#include <vector>

using namespace legacymidi;

namespace {

struct Random {
    uint64_t state;
    explicit Random(uint64_t seed) : state(seed) {}
    uint64_t Next() { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state; }
    uint32_t Below(uint32_t n) { return (uint32_t)(Next() % n); }
    uint8_t Byte() { return (uint8_t)Next(); }
};

int Iterations()
{
    const char* env = std::getenv("FUZZ_ITERATIONS");
    return env ? std::atoi(env) : 20000;
}

const std::vector<uint8_t> kDGX205 = {
    0x09,0x02,0x36,0x00,0x01,0x01,0x00,0xc0,0x00, 0x09,0x04,0x00,0x00,0x02,0xff,0x00,0xff,0x00,
    0x07,0x24,0x01,0x00,0x01,0x24,0x00, 0x06,0x24,0x02,0x02,0x01,0x00, 0x09,0x24,0x03,0x02,0x01,0x01,0x01,0x01,0x00,
    0x07,0x05,0x01,0x02,0x40,0x00,0x01, 0x07,0x05,0x82,0x02,0x40,0x00,0x01,
};

// A UMP word is well formed for MIDIServer if it is a type this driver produces, with valid fields.
bool ValidOutputUMP(const uint32_t* w, size_t n)
{
    const uint32_t type = w[0] >> 28;
    if (type == 0x1) return n == 1 && ((w[0] >> 16) & 0xFF) >= 0xF1 && (w[0] & 0x8080) == 0;
    if (type == 0x2) return n == 1 && ((w[0] >> 20) & 0xF) >= 0x8 && ((w[0] >> 20) & 0xF) <= 0xE && (w[0] & 0x8080) == 0;
    if (type == 0x3) {
        const uint32_t status = (w[0] >> 20) & 0xF, count = (w[0] >> 16) & 0xF;
        return n == 2 && status <= 3 && count <= 6 && (w[0] & 0x8080) == 0 && (w[1] & 0x80808080) == 0;
    }
    return false;
}

// A USB-MIDI packet is well formed if its code matches its first byte.
bool ValidOutputPacket(const uint8_t p[4], uint8_t cables)
{
    const uint8_t cable = p[0] >> 4, cin = p[0] & 0xF;
    if (cable >= cables) return false;
    switch (cin) {
        case 0x2: return (p[1] == 0xF1 || p[1] == 0xF3) && p[2] < 0x80;
        case 0x3: return p[1] == 0xF2 && p[2] < 0x80 && p[3] < 0x80;
        case 0x4: return (p[1] == 0xF0 || p[1] < 0x80) && p[2] < 0x80 && p[3] < 0x80;
        case 0x5: return p[1] == 0xF7 || p[1] == 0xF6;
        case 0x6: return (p[1] == 0xF0 || p[1] < 0x80) && p[2] == 0xF7;
        case 0x7: return (p[1] == 0xF0 || p[1] < 0x80) && p[2] < 0x80 && p[3] == 0xF7;
        case 0xF: return p[1] >= 0xF8;
        default:  return cin >= 0x8 && cin <= 0xE && (p[1] >> 4) == cin && p[2] < 0x80 && p[3] < 0x80;
    }
}

}  // namespace

TEST(Fuzz, ParseMIDIInterfaceWithRandomBytes)
{
    Random rng(1);
    for (int i = 0; i < Iterations(); ++i) {
        std::vector<uint8_t> data(rng.Below(300));
        for (auto& b : data) b = rng.Byte();
        MIDIInterfaceInfo info;
        if (ParseMIDIInterface(data.data(), data.size(), rng.Below(4), &info, rng.Below(2))) {
            CHECK(info.inCables <= kMaxCables && info.outCables <= kMaxCables);
            if (info.inEndpoint) CHECK(info.inEndpoint & 0x80);
            if (info.outEndpoint) CHECK(!(info.outEndpoint & 0x80));
        }
    }
}

TEST(Fuzz, ParseMIDIInterfaceWithCorruptedDGX205)
{
    Random rng(2);
    for (int i = 0; i < Iterations(); ++i) {
        std::vector<uint8_t> data = kDGX205;
        const uint32_t flips = 1 + rng.Below(4);
        for (uint32_t f = 0; f < flips; ++f) data[rng.Below((uint32_t)data.size())] = rng.Byte();
        data.resize(rng.Below((uint32_t)data.size() + 1));
        MIDIInterfaceInfo info;
        if (ParseMIDIInterface(data.data(), data.size(), 0, &info) && info.usable()) {
            CHECK(info.inMaxPacket >= 4 && info.inCables >= 1 && info.inCables <= kMaxCables);
        }
    }
}

TEST(Fuzz, USBMIDIToUMPOutputIsAlwaysWellFormed)
{
    Random rng(3);
    USBMIDIToUMP conv;
    for (int i = 0; i < Iterations(); ++i) {
        std::vector<uint8_t> data(rng.Below(65));  // includes lengths that aren't multiples of 4
        for (size_t k = 0; k < data.size(); ++k) {
            // Bias towards plausible packets so the converter's deeper paths are reached.
            data[k] = (k % 4 == 0) ? (uint8_t)((rng.Below(16) << 4) | rng.Below(16))
                                   : (rng.Below(4) ? rng.Byte() & 0x7F : rng.Byte());
        }
        conv.ProcessBuffer(data.data(), data.size(), [&](uint8_t group, const uint32_t* w, size_t n) {
            CHECK(group < 16);
            CHECK(ValidOutputUMP(w, n));
            CHECK_EQ((w[0] >> 24) & 0xF, (uint32_t)group);
        });
    }
}

TEST(Fuzz, UMPToUSBMIDIOutputIsAlwaysWellFormed)
{
    Random rng(4);
    UMPToUSBMIDI conv;
    for (int i = 0; i < Iterations(); ++i) {
        std::vector<uint32_t> words(rng.Below(17));
        for (auto& w : words) {
            w = (uint32_t)rng.Next();
            if (rng.Below(2)) w = (w & 0x0FFFFFFF) | ((1 + rng.Below(3)) << 28);  // favour types 1-3
        }
        const uint8_t cables = (uint8_t)(1 + rng.Below(16));
        conv.ProcessWords(words.data(), words.size(), cables, [&](const uint8_t p[4]) {
            CHECK(ValidOutputPacket(p, cables));
        });
        conv.ProcessWordsOnCable(words.data(), words.size(), (uint8_t)rng.Below(20), [&](const uint8_t p[4]) {
            CHECK(ValidOutputPacket(p, 16));
        });
    }
}

TEST(Fuzz, DisplayNameForWithRandomStringsAndSizes)
{
    Random rng(5);
    for (int i = 0; i < Iterations(); ++i) {
        char input[40];
        const uint32_t length = rng.Below(sizeof input);
        for (uint32_t k = 0; k < length; ++k) input[k] = (char)(1 + rng.Below(255));
        input[length] = '\0';
        char output[24];
        const size_t size = rng.Below(sizeof output + 1);
        DisplayNameFor((uint16_t)rng.Next(), input, output, size);
        if (size > 0) CHECK(strnlen(output, size) < size);  // always terminated within the buffer
    }
}

int main() { return testkit::RunAllTests(); }
