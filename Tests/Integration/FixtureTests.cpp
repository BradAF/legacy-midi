// Runs every fixture in Tests/Fixtures/{descriptors,streams} through the driver's shared C++
// code and compares the results with the expectations written in each file.
//
// Usage: FixtureTests <path to Tests/Fixtures>
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/LegacyMIDIProtocol.h"
#include "../../Shared/YamahaModels.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <dirent.h>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <vector>

using namespace legacymidi;

namespace {

int gFailures = 0;
int gFixtures = 0;

void Fail(const std::string& file, const std::string& what)
{
    std::printf("  FAIL %s: %s\n", file.c_str(), what.c_str());
    ++gFailures;
}

std::map<std::string, std::string> ReadFixture(const std::string& path)
{
    std::map<std::string, std::string> kv;
    std::ifstream in(path);
    std::string line;
    while (std::getline(in, line)) {
        if (line.empty() || line[0] == '#') continue;
        const size_t colon = line.find(':');
        if (colon == std::string::npos) continue;
        std::string value = line.substr(colon + 1);
        value.erase(0, value.find_first_not_of(" \t"));
        value.erase(value.find_last_not_of(" \t\r") + 1);
        kv[line.substr(0, colon)] = value;
    }
    return kv;
}

std::vector<std::string> Tokens(const std::string& s)
{
    std::vector<std::string> out;
    std::istringstream in(s);
    std::string t;
    while (in >> t) out.push_back(t);
    return out;
}

std::vector<uint8_t> HexBytes(const std::string& s)
{
    std::vector<uint8_t> out;
    if (s == "none") return out;
    for (const auto& t : Tokens(s)) out.push_back((uint8_t)std::strtoul(t.c_str(), nullptr, 16));
    return out;
}

std::vector<uint32_t> HexWords(const std::string& s)
{
    std::vector<uint32_t> out;
    if (s == "none") return out;
    for (const auto& t : Tokens(s)) out.push_back((uint32_t)std::strtoul(t.c_str(), nullptr, 16));
    return out;
}

std::string FormatEndpoint(uint8_t address, uint16_t maxPacket, uint8_t cables)
{
    if (address == 0) return "none";
    char buf[32];
    std::snprintf(buf, sizeof buf, "0x%02x %u %u", address, maxPacket, cables);
    return buf;
}

std::string Lower(std::string s)
{
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return (char)std::tolower(c); });
    return s;
}

std::vector<std::string> ListFixtures(const std::string& dir)
{
    std::vector<std::string> files;
    if (DIR* d = opendir(dir.c_str())) {
        while (dirent* e = readdir(d)) {
            const std::string name = e->d_name;
            if (name.size() > 4 && name.substr(name.size() - 4) == ".txt") files.push_back(name);
        }
        closedir(d);
    }
    std::sort(files.begin(), files.end());
    return files;
}

void RunDescriptorFixture(const std::string& dir, const std::string& name)
{
    auto kv = ReadFixture(dir + "/" + name);
    ++gFixtures;
    const uint16_t product = (uint16_t)std::strtoul(kv["product"].c_str(), nullptr, 16);
    uint32_t quirks = QuirksFor(product);
    if (kv["quirks"] == "no-class-descriptors") quirks |= kQuirkNoClassDescriptors;

    const auto config = HexBytes(kv["config"]);
    MIDIInterfaceInfo info;
    const bool parsed = ParseMIDIInterface(config.data(), config.size(),
                                           (uint8_t)std::strtoul(kv["interface"].c_str(), nullptr, 10),
                                           &info, (quirks & kQuirkNoClassDescriptors) != 0);
    const bool usable = parsed && info.usable() && !IsNeverClaim(product);

    auto expectYesNo = [&](const char* key, bool actual) {
        if (kv[key] != (actual ? "yes" : "no")) Fail(name, std::string(key) + " expected " + kv[key] + ", got " + (actual ? "yes" : "no"));
    };
    expectYesNo("expect.parsed", parsed);
    expectYesNo("expect.usable", usable);
    expectYesNo("expect.header-assumed", parsed && info.headerAssumed);

    const std::string in = parsed ? FormatEndpoint(info.inEndpoint, info.inMaxPacket, info.inCables) : "none";
    const std::string out = parsed ? FormatEndpoint(info.outEndpoint, info.outMaxPacket, info.outCables) : "none";
    if (Lower(kv["expect.in"]) != in) Fail(name, "expect.in expected " + kv["expect.in"] + ", got " + in);
    if (Lower(kv["expect.out"]) != out) Fail(name, "expect.out expected " + kv["expect.out"] + ", got " + out);
}

void RunStreamFixture(const std::string& dir, const std::string& name)
{
    auto kv = ReadFixture(dir + "/" + name);
    ++gFixtures;
    if (kv["direction"] == "usb-to-ump") {
        const auto input = HexBytes(kv["input"]);
        std::vector<uint32_t> got;
        USBMIDIToUMP conv;
        conv.ProcessBuffer(input.data(), input.size(),
                           [&](uint8_t, const uint32_t* w, size_t n) { got.insert(got.end(), w, w + n); });
        if (got != HexWords(kv["expect"])) {
            std::string g;
            for (uint32_t w : got) { char b[12]; std::snprintf(b, sizeof b, "%08X ", w); g += b; }
            Fail(name, "UMP output was: " + (g.empty() ? std::string("none") : g));
        }
    } else if (kv["direction"] == "ump-to-usb") {
        const auto input = HexWords(kv["input"]);
        std::vector<uint8_t> got;
        auto emit = [&](const uint8_t p[4]) { got.insert(got.end(), p, p + 4); };
        UMPToUSBMIDI conv;
        if (!kv["fixed-cable"].empty()) {
            conv.ProcessWordsOnCable(input.data(), input.size(), (uint8_t)std::atoi(kv["fixed-cable"].c_str()), emit);
        } else {
            conv.ProcessWords(input.data(), input.size(), (uint8_t)std::atoi(kv["cables"].c_str()), emit);
        }
        if (got != HexBytes(kv["expect"])) {
            std::string g;
            for (uint8_t b : got) { char s[4]; std::snprintf(s, sizeof s, "%02x ", b); g += s; }
            Fail(name, "USB output was: " + (g.empty() ? std::string("none") : g));
        }
    } else {
        Fail(name, "unknown direction '" + kv["direction"] + "'");
    }
}

}  // namespace

int main(int argc, char** argv)
{
    if (argc < 2) { std::fprintf(stderr, "usage: %s <Tests/Fixtures>\n", argv[0]); return 2; }
    const std::string root = argv[1];

    for (const auto& f : ListFixtures(root + "/descriptors")) {
        std::printf("descriptor fixture: %s\n", f.c_str());
        RunDescriptorFixture(root + "/descriptors", f);
    }
    for (const auto& f : ListFixtures(root + "/streams")) {
        std::printf("stream fixture: %s\n", f.c_str());
        RunStreamFixture(root + "/streams", f);
    }
    if (gFixtures == 0) { std::printf("no fixtures found under %s\n", root.c_str()); return 1; }
    if (gFailures) { std::printf("\n%d failure(s) in %d fixture(s)\n", gFailures, gFixtures); return 1; }
    std::printf("\nall %d fixtures passed\n", gFixtures);
    return 0;
}
