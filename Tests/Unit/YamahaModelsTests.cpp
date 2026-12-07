// Unit tests for Shared/YamahaModels.h.
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include "../../Shared/YamahaModels.h"
#include "TestKit.h"

#include <cstring>
#include <string>

using namespace legacymidi;

namespace {
std::string Name(uint16_t pid, const char* usbName, size_t size = 64)
{
    char buffer[64];
    std::memset(buffer, 'X', sizeof buffer);
    DisplayNameFor(pid, usbName, buffer, size);
    return std::string(buffer, strnlen(buffer, size));
}
}  // namespace

// MARK: Valid input

TEST(TestedModelName, KnownModel) { CHECK_EQ(std::string(TestedModelName(0x1031)), std::string("DGX-205")); }
TEST(TestedModelName, UnknownModel) { CHECK(TestedModelName(0x7FFF) == nullptr); }

TEST(IsNeverClaim, NormalProductsAreAllowed) { CHECK(!IsNeverClaim(0x1031)); }
TEST(QuirksFor, NormalProductsHaveNoQuirks) { CHECK_EQ(QuirksFor(0x1031), 0u); }

TEST(DisplayNameFor, TestedNameWins) { CHECK_EQ(Name(0x1031, "YAMAHA DGX205_3"), std::string("DGX-205")); }
TEST(DisplayNameFor, RemovesTheVendorPrefix) { CHECK_EQ(Name(0x7FFF, "YAMAHA PSR-1000"), std::string("PSR-1000")); }
TEST(DisplayNameFor, KeepsNamesWithoutThePrefix) { CHECK_EQ(Name(0x7FFF, "Digital Piano"), std::string("Digital Piano")); }
TEST(DisplayNameFor, PrefixMustMatchExactly) { CHECK_EQ(Name(0x7FFF, "YAMAHAX 1"), std::string("YAMAHAX 1")); }

// MARK: Invalid input

TEST(IsNeverClaim, ThePlaceholderZeroNeverMatches) { CHECK(!IsNeverClaim(0x0000)); }
TEST(QuirksFor, ThePlaceholderZeroHasNoQuirks) { CHECK_EQ(QuirksFor(0x0000), 0u); }

TEST(DisplayNameFor, NullOrEmptyNamesGetAGenericName)
{
    CHECK_EQ(Name(0x7FFF, nullptr), std::string("Yamaha USB-MIDI"));
    CHECK_EQ(Name(0x7FFF, ""), std::string("Yamaha USB-MIDI"));
    CHECK_EQ(Name(0x7FFF, "YAMAHA "), std::string("Yamaha USB-MIDI"));
}

TEST(DisplayNameFor, TruncatesAndAlwaysTerminates)
{
    char tiny[4];
    DisplayNameFor(0x7FFF, "YAMAHA LONGNAME", tiny, sizeof tiny);
    CHECK_EQ(std::string(tiny), std::string("LON"));
    char one[1] = { 'X' };
    DisplayNameFor(0x7FFF, "YAMAHA LONGNAME", one, sizeof one);
    CHECK_EQ(one[0], '\0');
}

TEST(DisplayNameFor, WritesNothingIntoAZeroSizeBuffer)
{
    char guard[2] = { 'A', 'B' };
    DisplayNameFor(0x7FFF, "YAMAHA X", guard, 0);
    CHECK(guard[0] == 'A' && guard[1] == 'B');
    DisplayNameFor(0x7FFF, "YAMAHA X", nullptr, 10);  // must not crash
}
