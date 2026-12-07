// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import LegacyMIDICore

@Suite("Hex formatting")
struct HexFormattingTests {
    @Test func pads() {
        #expect(hex(0x499, 4) == "0x0499")
        #expect(hex(0xF, 2) == "0x0F")
        #expect(hexByte(0x5) == "05" && hexByte(0x82, prefix: true) == "0x82")
    }

    @Test("values wider than the requested digits are not truncated")
    func wide() { #expect(hex(0x12345, 4) == "0x12345") }

    @Test("negative values (missing registry properties) don't crash")
    func negative() { #expect(!hex(-1, 2).isEmpty) }
}
